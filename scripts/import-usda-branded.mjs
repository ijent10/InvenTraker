#!/usr/bin/env node
import fs from 'node:fs'
import path from 'node:path'
import { createRequire } from 'node:module'
import { DatabaseSync } from 'node:sqlite'
import { normalizeGtin, normalizeUsdaProduct } from './usda-branded-normalization.mjs'
const args=Object.fromEntries(process.argv.slice(2).map(a=>{const [key,...value]=a.replace(/^--/,'').split('=');return [key,value.length?value.join('='):true]}))
const directory=path.resolve(String(args.directory || 'data/imports/usda-branded-2026-10-29'))
const manifest=JSON.parse(fs.readFileSync(path.join(directory,'manifest.json'),'utf8'))
const sql=new DatabaseSync(path.join(directory,'prepared.sqlite'),{readOnly:true})
const complete=sql.prepare("SELECT value FROM meta WHERE key='rank_v2'").get()
if(!complete)throw Error('Preparation/selection has not completed')
if(JSON.parse(sql.prepare("SELECT value FROM meta WHERE key='source_sha256'").get().value)!==manifest.sourceSha256)throw Error('Prepared source hash differs from the manifest')
const runId=`usda-branded-2026-10-29-${manifest.sourceSha256.slice(0,12)}`
const checkpointPath=path.join(directory,'checkpoint.json')
const previous=fs.existsSync(checkpointPath)?JSON.parse(fs.readFileSync(checkpointPath,'utf8')):null
if(previous && previous.runId!==runId)throw Error('Checkpoint does not match this source archive')
const importedAt=previous?.importedAt||new Date().toISOString()
const context={runId,importedAt,sha256:manifest.sourceSha256,filename:manifest.source.filename}
const definitions=Object.fromEntries(manifest.nutrientDefinitions.map(n=>[n.id,n]))
const counters=previous?.counters||{created:0,existing:0,invalid:0,oversized:0,processed:0}
let lastId=previous?.lastId||0,db,runRef,writer
const existingGtins=new Set(),alreadyImportedGtins=new Set()
let stopRequested=false
process.on('SIGINT',()=>{stopRequested=true})
process.on('SIGTERM',()=>{stopRequested=true})
const require=createRequire(import.meta.url)
const adminRequire=createRequire(require.resolve('firebase-admin'))
const {Firestore}=adminRequire('@google-cloud/firestore')
if(!args['dry-run']) {
 const projectId=String(args.project||'inventracker-f1229')
 if(projectId!=='inventracker-f1229')throw Error('This importer targets the existing InvenTraker project only')
 let options={projectId}
 if(args['firebase-cli']) {
  const root=path.resolve(String(args['firebase-cli']))
  const auth=require(path.join(root,'auth.js')),api=require(path.join(root,'api.js'))
  const account=auth.getProjectDefaultAccount(process.cwd())
  if(!account)throw Error('Existing Firebase CLI sign-in is required')
  options.credentials={type:'authorized_user',client_id:api.clientId(),client_secret:api.clientSecret(),refresh_token:account.tokens.refresh_token}
 }
 db=new Firestore(options)
 for await(const doc of db.collection('centralCatalog').select('normalizedGtin','barcode','sourceBarcode','sku','importRunId').stream()) {
  const d=doc.data()
  const gtin=[d.normalizedGtin,d.barcode,d.sourceBarcode,d.sku,doc.id.replace(/^(gtin-|central-)/,'')].map(normalizeGtin).find(Boolean)
  if(gtin && d.importRunId!==runId)existingGtins.add(gtin)
  else if(gtin)alreadyImportedGtins.add(gtin)
 }
 runRef=db.collection('catalogImportRuns').doc(runId)
 await runRef.set({runId,status:'running',source:'usda_fooddata_central',sourceSha256:manifest.sourceSha256,sourceArchive:manifest.source,sourceCounts:manifest.stats,selection:manifest.selection,nutrientDefinitions:manifest.nutrientDefinitions,importedAt,updatedAt:new Date().toISOString(),schemaVersion:1,writePolicy:'create only; skip pre-existing GTINs; never modify organization inventory',counters},{merge:true})
 writer=db.bulkWriter({throttling:{initialOpsPerSecond:500,maxOpsPerSecond:1000}})
 writer.onWriteError(e=>[4,8,10,13,14].includes(e.code) && e.failedAttempts<8)
}
const statement=sql.prepare('SELECT f.*, (SELECT COUNT(*) FROM foods v WHERE v.gtin=f.gtin) AS version_count FROM selected s JOIN foods f ON f.id=s.id WHERE f.id>? ORDER BY f.id')
let lastReportedProcessed=counters.processed
let pending=[],batchLast=lastId,batchFailures=[],limit=Number(args.limit||Infinity),seen=0
function checkpoint(status) {
 const result={runId,importedAt,sourceSha256:manifest.sourceSha256,lastId,counters,status,updatedAt:new Date().toISOString()}
 fs.writeFileSync(checkpointPath+'.tmp',JSON.stringify(result,null,2)+'\n');fs.renameSync(checkpointPath+'.tmp',checkpointPath)
 return result
}
async function flush() {
 await writer.flush();await Promise.all(pending);pending=[]
 if(batchFailures.length)throw Error('Import paused after failed writes: '+JSON.stringify(batchFailures.slice(0,3)))
 lastId=batchLast
 const progress=checkpoint('running')
 if(counters.processed-lastReportedProcessed>=5000){await runRef.set({...progress,counters},{merge:true});lastReportedProcessed=counters.processed}
 console.log(JSON.stringify({stage:'importing',lastId,...counters}))
}
try {
 for(const row of statement.iterate(lastId)) {
  if(seen++>=limit)break
  const {record,rejection}=normalizeUsdaProduct(row,definitions,context)
  if(args['dry-run']) { if(seen<=3)console.log(JSON.stringify({dryRun:true,fdcId:row.id,rejection,record}));continue }
  batchLast=row.id;counters.processed++
  if(rejection){counters.invalid++;continue}
  if(alreadyImportedGtins.has(record.normalizedGtin)){counters.created++;counters.resumedExisting=(counters.resumedExisting||0)+1;continue}
  if(existingGtins.has(record.normalizedGtin)){counters.existing++;continue}
  if(Buffer.byteLength(JSON.stringify(record),'utf8')>900000){counters.oversized++;continue}
  pending.push(writer.create(db.collection('centralCatalog').doc(record.id),record).then(()=>{counters.created++}).catch(async e=>{
   if(e.code===6){const current=await db.collection('centralCatalog').doc(record.id).get();if(current.data()?.importRunId===runId && current.data()?.sourceRecordHash===record.sourceRecordHash){counters.created++;counters.resumedExisting=(counters.resumedExisting||0)+1}else counters.existing++}
   else {batchFailures.push({id:record.id,code:e.code,message:e.message});fs.appendFileSync(path.join(directory,'write-errors.jsonl'),JSON.stringify(batchFailures.at(-1))+'\n')}
  }))
  if(pending.length>=1500){await flush();if(stopRequested)break}
 }
 if(args['dry-run']) {console.log(JSON.stringify({dryRun:true,validated:Math.min(seen,limit),runId}));sql.close();process.exit(0)}
 await flush();await writer.close()
 const actual=await db.collection('centralCatalog').where('importRunId','==',runId).count().get()
 const total=await db.collection('centralCatalog').count().get()
 const report={...checkpoint(stopRequested||Number.isFinite(limit)?'partial':'complete'),databaseProductsFromRun:actual.data().count,totalCatalogProducts:total.data().count,sourceCounts:manifest.stats,existingGtinsProtected:existingGtins.size,completedAt:new Date().toISOString()}
 fs.writeFileSync(path.join(directory,'import-report.json'),JSON.stringify(report,null,2)+'\n')
 await runRef.set(report,{merge:true})
 console.log(JSON.stringify(report));await db.terminate();sql.close()
} catch(e) {
 console.error(e.message)
 if(runRef)await runRef.set({status:'failed',error:e.message,updatedAt:new Date().toISOString()},{merge:true}).catch(()=>{})
 if(writer)await writer.close().catch(()=>{})
 if(db)await db.terminate().catch(()=>{})
 sql.close();process.exitCode=1
}
