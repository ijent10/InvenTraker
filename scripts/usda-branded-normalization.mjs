import { createHash } from 'node:crypto'
export function normalizeGtin(value) {
  if (typeof value !== 'string' || !/^(?:\d{8}|\d{12}|\d{13}|\d{14})$/.test(value) || /^0+$/.test(value)) return null
  const digits = [...value.slice(0,-1)].reverse()
  const sum = digits.reduce((total,c,i)=>total+Number(c)*(i%2===0?3:1),0)
  return (10-sum%10)%10===Number(value.at(-1)) ? value.padStart(14,'0') : null
}
export function normalizedName(value) { return value.normalize('NFKD').replace(/[\u0300-\u036f]/g,'').toLowerCase().replace(/[^a-z0-9]+/g,' ').trim() }
function number(value) { if(value===undefined || value===null || String(value).trim()==='')return undefined; const n=Number(value);return Number.isFinite(n)&&n>=0?n:undefined }
const mapping = {1008:['caloriesKcal','KCAL'],1062:['energyKj','KJ'],1003:['proteinG','G'],1004:['fatG','G'],1005:['carbohydratesG','G'],1079:['fiberG','G'],2000:['sugarsG','G'],1235:['addedSugarsG','G'],1258:['saturatedFatG','G'],1257:['transFatG','G'],1253:['cholesterolMg','MG'],1093:['sodiumMg','MG'],1092:['potassiumMg','MG'],1087:['calciumMg','MG'],1089:['ironMg','MG'],1090:['magnesiumMg','MG'],1095:['zincMg','MG'],1162:['vitaminCMg','MG'],1114:['vitaminDMcg','UG'],1106:['vitaminARaeMcg','UG']}
export function normalizeUsdaProduct(row, definitions, context) {
 const source=JSON.parse(row.branded), raw=JSON.parse(row.nutrients || '{}')
 const gtin=normalizeGtin(source.gtin_upc)
 if(!gtin)return {rejection:'invalid_or_missing_gtin',fdcId:row.id}
 if(!row.name?.trim() || !normalizedName(row.name))return {rejection:'missing_searchable_product_name',fdcId:row.id}
 const per100={}
 for(const [id,[field,unit]] of Object.entries(mapping)) {
  const value=number(raw[id]?.amount)
  if(value!==undefined && definitions[id]?.unit_name.toUpperCase()===unit)per100[field]=value
 }
 const unit=source.serving_size_unit?.trim().toLowerCase(),size=number(source.serving_size)
 const sourceUnit=unit==='g'?'g':unit==='ml'?'ml':null
 const perServing=sourceUnit && size>0 ? Object.fromEntries(Object.entries(per100).map(([k,v])=>[k,Number((v*size/100).toPrecision(12))])) : {}
 const sourceId=String(row.id),sourceUrl=`https://fdc.nal.usda.gov/food-details/${sourceId}/nutrients`
 const servingSize=source.household_serving_fulltext?.trim() || (size!==undefined && unit ? `${size} ${unit}` : null)
 const brand=source.brand_name?.trim(), subbrand=source.subbrand_name?.trim()
 const record={
  id:`gtin-${gtin}`,schemaVersion:2,importSchemaVersion:1,source:'usda_fooddata_central',sourceId,sourceUrl,
  sourceBarcode:source.gtin_upc,barcode:source.gtin_upc,sku:source.gtin_upc,normalizedGtin:gtin,identifierStatus:'valid_gtin_check_digit',
  productName:row.name.trim(),name:row.name.trim(),normalizedName:normalizedName(row.name),displayName:row.name.trim(),
  ...(brand?{brand,brands:[brand]}:{}),...(subbrand?{subbrand}:{}),
  ...(source.brand_owner?{brandOwner:source.brand_owner}:{}),
  ...(source.branded_food_category?{category:source.branded_food_category,categories:[source.branded_food_category]}:{}),
  ...(source.ingredients?{ingredients:source.ingredients}:{}),...(source.short_description?{description:source.short_description}:{}),
  ...(source.package_weight?{netWeight:source.package_weight,quantity:source.package_weight}:{}),
  countries:source.market_country?[source.market_country]:[],imageUrls:[],
  status:source.discontinued_date?'discontinued':'active',
  nutrition:{per100gOr100ml:per100,perServing,basis:sourceUnit?`per100${sourceUnit}`:'per100gOr100ml',basisUnit:sourceUnit,servingSize,servingQuantity:size??null,servingQuantityUnit:unit||null,sourceSummary:'USDA FoodData Central branded-food label data; 100-unit basis follows the source serving unit. Missing nutrients are not zero.'},
  sourceNutrition:raw,
  usda:{fdcId:row.id,publicationDate:row.publication,...source,sourceRecordCount:row.version_count??1},
  sourceModifiedAt:source.modified_date||null,sourcePublishedAt:row.publication||null,
  importRunId:context.runId,importedAt:context.importedAt,sourceArchiveSha256:context.sha256,sourceDataset:context.filename,
  attribution:'U.S. Department of Agriculture, Agricultural Research Service. FoodData Central. Public-domain data (CC0 1.0).',license:'CC0-1.0'
 }
 record.sourceRefs=[{source:'usda_fooddata_central',fdcId:row.id,url:sourceUrl,archiveSha256:context.sha256}]
 record.sourceRecordHash=createHash('sha256').update(JSON.stringify({fdcId:row.id,source,raw,name:row.name})).digest('hex')
 return {record}
}
