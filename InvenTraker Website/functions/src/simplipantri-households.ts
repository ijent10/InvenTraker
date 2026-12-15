import { createHash, randomBytes, randomUUID } from "node:crypto"
import { onCall, HttpsError } from "firebase-functions/v2/https"
import { adminDb } from "./lib/firebase.js"
import { requireAuth } from "./lib/auth.js"
const digest = (text: string) => createHash("sha256").update(text).digest("hex")
const uuid = (value: unknown) => typeof value === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value)
const name = (value: unknown) => typeof value === "string" ? value.trim().slice(0,80) : ""
const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"

export const simpliPantriHouseholdCreate = onCall({ enforceAppCheck: true }, async request => {
  const uid = requireAuth(request)
  if (!uuid(request.data?.id) || !name(request.data?.name)) throw new HttpsError("invalid-argument", "Enter a household name.")
  const ref = adminDb.collection("sharedHouseholds").doc(request.data.id.toLowerCase())
  const membership = adminDb.collection("shoppingProfiles").doc(uid).collection("households").doc(request.data.id.toLowerCase())
  await adminDb.runTransaction(async tx => {
    const prior = await tx.get(ref)
    if (prior.exists) {
      if (prior.data()?.ownerUID !== uid) throw new HttpsError("permission-denied", "This household belongs to another owner.")
      return
    }
    const member = { id: randomUUID(), uid, alias: name(request.data.alias) || "You", permissionRole: "owner" }
    tx.set(ref, { name: name(request.data.name), ownerUID: uid, members: [member], createdAt: Date.now() })
    tx.set(membership, { householdID: request.data.id.toLowerCase(), permissionRole: "owner" })
  })
  return { accepted: true }
})

export const simpliPantriHouseholdInvite = onCall({ enforceAppCheck: true }, async request => {
  const uid = requireAuth(request)
  if (!uuid(request.data?.householdID)) throw new HttpsError("invalid-argument", "Choose a household.")
  const code = Array.from(randomBytes(10), b => alphabet[b % alphabet.length]).join("")
  const expiresAt = Date.now()+7*86400000
  const household = adminDb.collection("sharedHouseholds").doc(request.data.householdID.toLowerCase())
  const invite = adminDb.collection("householdInvites").doc(digest(code))
  const rate = adminDb.collection("shoppingProfiles").doc(uid).collection("inviteLimits").doc(new Date().toISOString().slice(0,10))
  await adminDb.runTransaction(async tx => {
    const [home, limit] = await Promise.all([tx.get(household), tx.get(rate)])
    if (home.data()?.ownerUID !== uid) throw new HttpsError("permission-denied", "Only the owner can invite members.")
    if ((limit.data()?.count ?? 0) >= 20) throw new HttpsError("resource-exhausted", "Try again tomorrow.")
    tx.set(invite, { householdID: request.data.householdID.toLowerCase(), createdBy: uid, expiresAt, usedBy: null })
    tx.set(rate, { count: (limit.data()?.count ?? 0)+1 })
  })
  return { code, expiresAt }
})

export const simpliPantriHouseholdJoin = onCall({ enforceAppCheck: true }, async request => {
  const uid = requireAuth(request)
  const code = typeof request.data?.code === "string" ? request.data.code.toUpperCase().replace(/[ -]/g, "") : ""
  if (code.length !== 10 || [...code].some(char => !alphabet.includes(char))) throw new HttpsError("invalid-argument", "Check the invite code.")
  const invite = adminDb.collection("householdInvites").doc(digest(code))
  const limit = adminDb.collection("shoppingProfiles").doc(uid).collection("joinLimits").doc(String(Math.floor(Date.now()/900000)))
  const result = await adminDb.runTransaction(async tx => {
    const [token, rate] = await Promise.all([tx.get(invite), tx.get(limit)])
    if ((rate.data()?.count ?? 0) >= 20) throw new HttpsError("resource-exhausted", "Wait a few minutes before trying again.")
    const grant = token.data()
    if (!grant || grant.expiresAt < Date.now() || (grant.usedBy && grant.usedBy !== uid)) {
      tx.set(limit, { count: (rate.data()?.count ?? 0)+1 })
      return { joinError: true }
    }
    const homeRef = adminDb.collection("sharedHouseholds").doc(grant.householdID)
    const home = await tx.get(homeRef)
    if (!home.exists) {
      tx.set(limit, { count: (rate.data()?.count ?? 0)+1 })
      return { joinError: true }
    }
    const data = home.data()!
    const members = data.members ?? []
    let member = members.find((entry: any) => entry.uid === uid)
    if (grant.usedBy === uid && !member) return { joinError: true }
    if (!member) {
      if (members.length >= 20) throw new HttpsError("resource-exhausted", "This household is full.")
      const proposed = name(request.data.alias) || "Member"
      let alias = proposed
      let suffix = 2
      while (members.some((entry: any) => entry.alias.toLowerCase() === alias.toLowerCase())) alias = `${proposed} (${suffix++})`
      member = { id: randomUUID(), uid, alias, permissionRole: "editor" }
      members.push(member)
      tx.set(homeRef, { members }, { merge: true })
    }
    tx.set(invite, { usedBy: uid, usedAt: Date.now() }, { merge: true })
    tx.set(limit, { count: (rate.data()?.count ?? 0)+1 })
    tx.set(adminDb.collection("shoppingProfiles").doc(uid).collection("households").doc(grant.householdID),
      { householdID: grant.householdID, permissionRole: member.permissionRole })
    return { householdID: grant.householdID, name: data.name, joinedAlias: member.alias,
      members: members.map((entry: any) => ({ id: entry.id, alias: entry.alias, permissionRole: entry.permissionRole })) }
  })
  if ("joinError" in result) throw new HttpsError("not-found", "This invitation is invalid, expired, or already used.")
  return result
})
