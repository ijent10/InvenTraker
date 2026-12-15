#!/usr/bin/env node
import fs from 'node:fs'
import path from 'node:path'
import {createHash} from 'node:crypto'
import {createRequire} from 'node:module'
import {DatabaseSync} from 'node:sqlite'
const require=createRequire(import.meta.url), adminRequire=createRequire(require.resolve('firebase-admin'))
const {Firestore}=adminRequire('@google-cloud/firestore')
const args=Object.fromEntries(process.argv.slice(2).map(a=>{const [k,...v]=a.replace(/^--/,'').split('=');return [k,v.join('=')||true]}))
const directory=path.resolve(String(args.directory||'data/imports/usda-branded-2026-10-29'))
const manifest=JSON.parse(fs.readFileSync(path.join(directory,'manifest.json'),'utf8'))
const runId=`usda-branded-2026-10-29-${manifest.sourceSha256.slice(0,12)}`
const root=path.resolve(String(args['firebase-cli']))
const auth=require(path.join(root,'auth.js')),api=require(path.join(root,'api.js'))
const account=auth.getProjectDefaultAccount(process.cwd())
if(!account)throw Error('Existing Firebase CLI sign-in is required')
const db=new Firestore({projectId:'inventracker-f1229',credentials:{type:'authorized_user',client_id:api.clientId(),client_secret:api.clientSecret(),refresh_token:account.tokens.refresh_token}})
const sql=new DatabaseSync(path.join(directory,'prepared.sqlite'),{readOnly:true})
const checkpointPath=path.join(directory,'exception-checkpoint.json')
const previous=fs.existsSync(checkpointPath)?JSON.parse(fs.readFileSync(checkpointPath,'utf8')):null
if(previous && previous.runId!==runId)throw Error('Exception checkpoint source mismatch')
const counters=previous?.counters||{created:0,existing:0,processed:0}
let lastId=previous?.lastId||0,lastBatchId=lastId,pending=[],failures=[]
const importedAt=previous?.importedAt||new Date().toISOString()
const runRef=db.collection('catalogImportRuns').doc(runId)
const writer=db.bulkWriter({throttling:{initialOpsPerSecond:100,maxOpsPerSecond:250}})
writer.onWriteError(e=>[4,8,10,13,14].includes(e.code)&&e.failedAttempts<8)
async function flush(){
 await writer.flush();await Promise.all(pending);pending=[]
 if(failures.length)throw Error(JSON.stringify(failures.slice(0,3)))
 lastId=lastBatchId
 const progress={runId,importedAt,lastId,counters,updatedAt:new Date().toISOString()}
 fs.writeFileSync(checkpointPath+'.tmp',JSON.stringify(progress,null,2)+'\n');fs.renameSync(checkpointPath+'.tmp',checkpointPath)
 console.log(JSON.stringify({stage:'exceptions',...progress}))
}
try {
 await runRef.set({exceptionStatus:'running'},{merge:true})
 const rows=sql.prepare("SELECT id,name,publication,branded,nutrients FROM foods WHERE (gtin IS NULL OR gtin='00000000000000') AND branded IS NOT NULL AND id>? ORDER BY id")
 for(const row of rows.iterate(lastId)){
  const source=JSON.parse(row.branded),sourceId=String(row.id),originalBarcode=source.gtin_upc||null
  const id=`usda-${createHash('sha256').update(sourceId).digest('hex').slice(0,12)}-${sourceId}`
  const data={schemaVersion:1,status:'needs_identifier_review',reason:originalBarcode?'invalid_gtin':'missing_gtin',source:'usda_fooddata_central',sourceId,sourceUrl:`https://fdc.nal.usda.gov/food-details/${sourceId}/nutrients`,productName:row.name||null,publicationDate:row.publication||null,originalBarcode,rawBranded:source,sourceNutrition:JSON.parse(row.nutrients||'{}'),importRunId:runId,sourceArchiveSha256:manifest.sourceSha256,importedAt}
  lastBatchId=row.id;counters.processed++
  pending.push(writer.create(db.collection('catalogImportExceptions').doc(id),data).then(()=>{counters.created++}).catch(e=>{if(e.code===6)counters.existing++;else failures.push({id,code:e.code,message:e.message})}))
  if(pending.length>=600)await flush()
 }
 await flush();await writer.close()
 const count=await db.collection('catalogImportExceptions').where('importRunId','==',runId).count().get()
 const report={runId,status:'complete',counters,databaseExceptionRecords:count.data().count,completedAt:new Date().toISOString()}
 fs.writeFileSync(path.join(directory,'exception-report.json'),JSON.stringify(report,null,2)+'\n')
 await runRef.set({exceptionStatus:'complete',exceptionCounts:report},{merge:true})
 console.log(JSON.stringify(report))
 await db.terminate();sql.close()
} catch(e){
 console.error(e.message);await runRef.set({exceptionStatus:'failed',exceptionError:e.message},{merge:true}).catch(()=>{})
 await writer.close().catch(()=>{});await db.terminate().catch(()=>{});sql.close();process.exitCode=1
}
