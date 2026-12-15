import { createHash } from "node:crypto"
import { onCall, HttpsError } from "firebase-functions/v2/https"
import { adminDb } from "./lib/firebase.js"
import { requireAuth } from "./lib/auth.js"
import { consensusPrice, aliasConsensus } from "./retail-learning-rules.js"

const key = (value: string) => value.normalize("NFKD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/[^a-z0-9]+/g, " ").trim()
const hash = (value: string) => createHash("sha256").update(value).digest("hex")
function storeIdentity(raw: any) {
  if (!raw || typeof raw.retailer !== "string" || typeof raw.address !== "string" || raw.retailer.length > 120 || raw.address.length > 240
      || !key(raw.retailer) || key(raw.address).length < 5 || raw.currency !== "USD") {
    throw new HttpsError("invalid-argument", "A retailer, exact store address/number and USD currency are required.")
  }
  return { retailer: raw.retailer.trim(), address: raw.address.trim(), currency: "USD", locationKey: key(raw.retailer)+"|"+key(raw.address), retailerKey: key(raw.retailer) }
}

// Anonymous/unauthenticated writes are never accepted. uid comes only from Firebase Auth.
export const simpliPantriReceiptConfirm = onCall({ enforceAppCheck: true }, async request => {
  const uid = requireAuth(request)
  const data = request.data
  const store = storeIdentity(data?.store)
  if (typeof data?.id !== "string" || !/^[a-f0-9-]{36}$/i.test(data.id) || !Array.isArray(data.observations)
      || !data.observations.length || data.observations.length > 50) throw new HttpsError("invalid-argument", "Invalid receipt batch.")
  const seen = new Set<string>()
  const observations = data.observations.map((line: any) => {
    if (!line || typeof line.barcode !== "string" || !/^(\d{8}|\d{12}|\d{13}|\d{14})$/.test(line.barcode)
        || typeof line.receiptLabel !== "string" || !key(line.receiptLabel) || line.receiptLabel.length > 160
        || !Number.isSafeInteger(line.unitPriceMinor) || line.unitPriceMinor < 1 || line.unitPriceMinor > 10000000
        || seen.has(line.barcode)) throw new HttpsError("invalid-argument", "Check barcode, receipt label, unit price, and duplicate products.")
    seen.add(line.barcode)
    return { barcode: line.barcode, receiptLabel: line.receiptLabel.trim(), unitPriceMinor: line.unitPriceMinor }
  })
  const now = Date.now()
  const receiptDate = typeof data.observedAt === "string" ? Date.parse(data.observedAt) : NaN
  if (!Number.isFinite(receiptDate) || receiptDate > now+300000) throw new HttpsError("invalid-argument", "Check the receipt purchase date.")
  if (receiptDate < now-30*86400000) return { accepted: true, duplicate: false, ignoredStale: true }
  const observedAt = Math.min(now, receiptDate)
  const reporterID = hash(uid)
  const locationRef = adminDb.collection("retailLocations").doc(hash(store.locationKey))
  const chunkIndex = data.chunkIndex ?? 0
  if (!Number.isInteger(chunkIndex) || chunkIndex < 0 || chunkIndex > 19) throw new HttpsError("invalid-argument", "Invalid receipt page.")
  const receiptRef = adminDb.collection("shoppingProfiles").doc(uid).collection("receipts").doc(`${data.id}_${chunkIndex}`)
  const rateRef = adminDb.collection("shoppingProfiles").doc(uid).collection("dailyLimits").doc(new Date(now).toISOString().slice(0,10))
  return adminDb.runTransaction(async transaction => {
    const [receipt, rate, location] = await Promise.all([transaction.get(receiptRef), transaction.get(rateRef), transaction.get(locationRef)])
    if (receipt.exists) return { accepted: true, duplicate: true }
    if ((rate.data()?.count ?? 0) >= 20) throw new HttpsError("resource-exhausted", "Daily receipt contribution limit reached.")
    // Complete every read before any transaction write.
    const bundles = await Promise.all(observations.map(async (line: any) => {
      const priceRef = locationRef.collection("prices").doc(line.barcode)
      const reports = await transaction.get(priceRef.collection("reports").where("observedAt", ">=", now-30*86400000).orderBy("observedAt", "desc").limit(500))
      const aliasRef = adminDb.collection("retailReceiptAliases").doc(hash(store.retailerKey+"|"+key(line.receiptLabel)))
      const votes = await transaction.get(aliasRef.collection("votes").limit(500))
      return { line, priceRef, aliasRef, reports, votes }
    }))
    for (const { line, priceRef, aliasRef, reports, votes } of bundles) {
      const submittedReport = { reporterID, priceMinor: line.unitPriceMinor, observedAt, receiptID: data.id }
      const existingReports = reports.docs.map(doc => doc.data())
      const prior = existingReports.find(report => report.reporterID === reporterID)
      const newReport = prior && prior.observedAt > observedAt ? prior : submittedReport
      const price = consensusPrice([...existingReports.filter(r => r.reporterID !== reporterID), newReport] as any, now)
      const vote = { reporterID, barcode: line.barcode, observedAt: now }
      const alias = aliasConsensus([...votes.docs.map(doc => doc.data()).filter(r => r.reporterID !== reporterID), vote])
      transaction.set(priceRef.collection("reports").doc(reporterID), newReport)
      transaction.set(priceRef, { ...price, barcode: line.barcode, currency: "USD", locationKey: store.locationKey }, { merge: true })
      transaction.set(aliasRef.collection("votes").doc(reporterID), vote)
      transaction.set(aliasRef, { retailerKey: store.retailerKey, label: line.receiptLabel, labelKey: key(line.receiptLabel),
        consensus: alias, updatedAt: now }, { merge: true })
      transaction.set(adminDb.collection("shoppingProfiles").doc(uid).collection("aliases").doc(hash(store.locationKey+"|"+key(line.receiptLabel))),
        { retailerKey: store.retailerKey, locationKey: store.locationKey, label: line.receiptLabel, barcode: line.barcode, updatedAt: now })
      // Store linkage is provisioned by administrators, never accepted from a consumer payload.
      // Publish a separate community signal; do not overwrite a merchant's shelf/POS price.
      const linkedPath = location.data()?.verifiedBusinessStorePath
      if (typeof linkedPath === "string" && /^organizations\/[^/]+\/(?:regions\/[^/]+\/districts\/[^/]+\/)?stores\/[^/]+$/.test(linkedPath)) {
        transaction.set(adminDb.doc(linkedPath).collection("communityPriceSignals").doc(line.barcode),
          { ...price, barcode: line.barcode, currency: "USD", source: "simplipantri_receipts", locationKey: store.locationKey }, { merge: true })
      }
    }
    transaction.set(locationRef, { ...store, updatedAt: now }, { merge: true })
    transaction.set(receiptRef, { observedAt: now, locationKey: store.locationKey, productCount: observations.length })
    transaction.set(rateRef, { count: (rate.data()?.count ?? 0)+1, updatedAt: now })
    return { accepted: true, duplicate: false }
  })
})

export const simpliPantriRetailContext = onCall({ enforceAppCheck: true }, async request => {
  const uid = requireAuth(request)
  const store = storeIdentity(request.data?.store)
  const locationRef = adminDb.collection("retailLocations").doc(hash(store.locationKey))
  const [prices, aliases, personal] = await Promise.all([
    locationRef.collection("prices").limit(500).get(),
    adminDb.collection("retailReceiptAliases").where("retailerKey", "==", store.retailerKey).limit(500).get(),
    adminDb.collection("shoppingProfiles").doc(uid).collection("aliases").where("retailerKey", "==", store.retailerKey).limit(500).get()
  ])
  const cutoff = Date.now()-30*86400000
  return { prices: prices.docs.map(doc => doc.data()).filter(p => p.updatedAt >= cutoff),
    aliases: aliases.docs.map(doc => doc.data()).filter(a => a.consensus != null),
    personalAliases: personal.docs.map(doc => doc.data()) }
})
