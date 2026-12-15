import assert from 'node:assert/strict'
import { normalizeGtin, normalizeUsdaProduct } from './usda-branded-normalization.mjs'
assert.equal(normalizeGtin('036000291452'),'00036000291452')
assert.equal(normalizeGtin('00036000291452'),'00036000291452')
for(const value of ['036000291453','00000000000000','123','',null,36000291452])assert.equal(normalizeGtin(value),null)
const definitions={'1008':{unit_name:'KCAL'},'1003':{unit_name:'G'},'1093':{unit_name:'MG'}}
const context={runId:'test',importedAt:'2026-12-07T00:00:00Z',sha256:'test-sha',filename:'source.zip'}
const branded={gtin_upc:'036000291452',serving_size:'30',serving_size_unit:'g',household_serving_fulltext:'1 piece (30 g)',brand_name:'Example',ingredients:'Water, milk',market_country:'United States'}
const row={id:123,name:'EXAMPLE FOOD',publication:'2026-10-29',branded:JSON.stringify(branded),nutrients:JSON.stringify({'1008':{amount:'300',derivation_id:'70'},'1003':{amount:'0'},'1093':{amount:'500'}})}
const {record}=normalizeUsdaProduct(row,definitions,context)
assert.equal(record.nutrition.perServing.caloriesKcal,90)
assert.equal(record.nutrition.perServing.sodiumMg,150)
assert.equal(record.nutrition.per100gOr100ml.proteinG,0)
assert.equal(record.nutrition.per100gOr100ml.fatG,undefined)
assert.equal(record.nutrition.basis,'per100g')
assert.equal(record.sourceBarcode,'036000291452')
assert.equal(record.license,'CC0-1.0')
assert.equal(record.importRunId,'test')
assert.equal(record.sourceNutrition['1008'].derivation_id,'70')
const liquid=normalizeUsdaProduct({...row,branded:JSON.stringify({...branded,serving_size_unit:'ml'})},definitions,context).record
assert.equal(liquid.nutrition.basis,'per100ml')
const unknown=normalizeUsdaProduct({...row,branded:JSON.stringify({...branded,serving_size_unit:'cup'})},definitions,context).record
assert.deepEqual(unknown.nutrition.perServing,{})
assert.deepEqual(normalizeUsdaProduct({...row,branded:JSON.stringify({...branded,gtin_upc:'bad'})},definitions,context),{rejection:'invalid_or_missing_gtin',fdcId:123})
assert.equal(normalizeUsdaProduct(row,{'1008':{unit_name:'KJ'}},context).record.nutrition.per100gOr100ml.caloriesKcal,undefined)
console.log('USDA normalization passed: GTIN identity/check digits, source trace, units, grams/milliliters, serving conversion, missing versus zero and invalid identifiers.')
