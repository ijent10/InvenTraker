import { createHash, randomBytes } from "node:crypto"
import { onCall, HttpsError } from "firebase-functions/v2/https"
import { adminDb } from "./lib/firebase.js"
import { requireAuth } from "./lib/auth.js"
const hash = (value: string) => createHash("sha256").update(value).digest("hex")
const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
const privateChoices = () => ({ pantry: false, householdScore: false, taskActivity: false })
const displayName = (value: unknown) => typeof value === "string" && value.trim() ? value.trim().slice(0,80) : "Friend"

async function homeFor(uid: string, requested?: string | null) {
  if (requested === null) return { id: "personal_"+hash(uid), name: "Personal pantry" }
  if (requested != null && !/^[a-f0-9-]{36}$/i.test(requested)) throw new HttpsError("invalid-argument", "Invalid household.")
  if (requested) {
    requested = requested.toLowerCase()
    const doc = await adminDb.collection("sharedHouseholds").doc(requested).get()
    if (!doc.exists || !(doc.data()?.members ?? []).some((member: any) => member.uid === uid)) throw new HttpsError("permission-denied", "Household access required.")
    return { id: doc.id, name: doc.data()?.name ?? "Household" }
  }
  const profile = await adminDb.collection("socialProfiles").doc(uid).get()
  const current = profile.data()?.householdID
  if (typeof current === "string") {
    const doc = await adminDb.collection("sharedHouseholds").doc(current.toLowerCase()).get()
    if (doc.exists && (doc.data()?.members ?? []).some((member: any) => member.uid === uid)) return { id: doc.id, name: doc.data()?.name ?? "Household" }
  }
  return { id: "personal_"+hash(uid), name: profile.data()?.householdName ?? "Personal pantry" }
}
async function pantryFor(homeID: string) {
  return (await adminDb.collection("householdSharedPantries").doc(homeID).collection("items").limit(500).get()).docs
    .map(doc => doc.data()).map(item => ({ id: item.id, name: item.name, quantity: item.quantity, unit: item.unit, updatedAt: item.updatedAt ?? 0, expirationDate: item.expirationDate ?? null, locationKey: item.locationKey ?? null }));
}
async function readSocial(uid: string, requested?: string | null) {
  const home = await homeFor(uid, requested)
  const connections = await adminDb.collection("friendships").where("members", "array-contains", uid).limit(100).get()
  const households = new Map<string, any>()
  const ownScore = await adminDb.collection("householdScores").doc(home.id).get()
  households.set(home.id, { id: home.id, name: home.name, points: ownScore.data()?.points ?? 0, localOnly: false })
  const friends = await Promise.all(connections.docs.map(async doc => {
    const data = doc.data()
    const other = data.members.find((id: string) => id !== uid)
    const theirs = data.grants?.[other] ?? privateChoices()
    const mine = data.grants?.[uid] ?? privateChoices()
    const otherHome = await homeFor(other)
    const profile = await adminDb.collection("socialProfiles").doc(other).get()
    const result: any = { id: doc.id, name: data.names?.[other] ?? "Friend", sharedByMe: mine, sharedWithMe: theirs, householdName: null }
    if (theirs.pantry) result.pantry = (await pantryFor(otherHome.id)).filter(item=>item.quantity>0)
    if (theirs.taskActivity) result.tasks = (profile.data()?.tasks ?? []).slice(0,50)
    if (theirs.householdScore) {
      const score = await adminDb.collection("householdScores").doc(otherHome.id).get()
      result.householdName = otherHome.name
      households.set(otherHome.id, { id: otherHome.id, name: otherHome.name, points: score.data()?.points ?? 0, localOnly: false })
    }
    return result
  }))
  // Own household access is mandatory and independent of all friend-sharing switches.
  return { friends, households: [...households.values()].sort((a,b)=>b.points-a.points), householdPantry: await pantryFor(home.id), householdID: home.id }
}

export const simpliPantriFriendInvite = onCall({ enforceAppCheck: true }, async request => {
  const uid = requireAuth(request)
  const code = Array.from(randomBytes(10), byte=>alphabet[byte % alphabet.length]).join("")
  const expiresAt = Date.now()+7*86400000
  const rate = adminDb.collection("shoppingProfiles").doc(uid).collection("friendInviteLimits").doc(new Date().toISOString().slice(0,10))
  await adminDb.runTransaction(async tx => {
    const prior = await tx.get(rate)
    if ((prior.data()?.count ?? 0) >= 20) throw new HttpsError("resource-exhausted", "Try again tomorrow.")
    tx.set(rate, { count: (prior.data()?.count ?? 0)+1 })
    tx.set(adminDb.collection("friendInvites").doc(hash(code)), { createdBy: uid, name: displayName(request.data?.name), expiresAt, usedBy: null })
  })
  return { code, expiresAt }
})

export const simpliPantriFriendJoin = onCall({ enforceAppCheck: true }, async request => {
  const uid = requireAuth(request)
  const code = typeof request.data?.code === "string" ? request.data.code.toUpperCase().replace(/[ -]/g, "") : ""
  if (code.length !== 10 || [...code].some(char=>!alphabet.includes(char))) throw new HttpsError("invalid-argument", "Check the friend code.")
  const token = adminDb.collection("friendInvites").doc(hash(code))
  const rate = adminDb.collection("shoppingProfiles").doc(uid).collection("friendJoinLimits").doc(String(Math.floor(Date.now()/900000)))
  const result = await adminDb.runTransaction(async tx => {
    const [grant, attempts] = await Promise.all([tx.get(token), tx.get(rate)])
    if ((attempts.data()?.count ?? 0) >= 20) throw new HttpsError("resource-exhausted", "Try again later.")
    const data = grant.data()
    if (!data || data.expiresAt < Date.now() || (data.usedBy && data.usedBy !== uid) || data.createdBy === uid) {
      tx.set(rate, { count: (attempts.data()?.count ?? 0)+1 }); return false
    }
    const members = [data.createdBy, uid].sort()
    const ref = adminDb.collection("friendships").doc(hash(members.join("|")))
    const existing = await tx.get(ref)
    if (!existing.exists) tx.set(ref, { members, names: { [data.createdBy]: data.name, [uid]: displayName(request.data?.name) },
      grants: { [data.createdBy]: privateChoices(), [uid]: privateChoices() }, createdAt: Date.now() })
    tx.set(token, { usedBy: uid }, { merge: true })
    tx.set(rate, { count: (attempts.data()?.count ?? 0)+1 })
    return true
  })
  if (!result) throw new HttpsError("not-found", "This friend invite is invalid, expired, or already used.")
  return readSocial(uid)
})

export const simpliPantriFriendSharing = onCall({ enforceAppCheck: true }, async request => {
  const uid = requireAuth(request)
  if (typeof request.data?.friendshipID !== "string" || !/^[a-f0-9]{64}$/.test(request.data.friendshipID)) throw new HttpsError("invalid-argument", "Choose a friend.")
  const input = request.data?.choices
  if (!input || [input.pantry,input.householdScore,input.taskActivity].some(value=>typeof value !== "boolean")) throw new HttpsError("invalid-argument", "Choose what to share.")
  const choices = { pantry: input.pantry, householdScore: input.householdScore, taskActivity: input.taskActivity }
  const ref = adminDb.collection("friendships").doc(request.data.friendshipID)
  await adminDb.runTransaction(async tx => {
    const doc = await tx.get(ref)
    if (!doc.exists || !doc.data()?.members.includes(uid)) throw new HttpsError("permission-denied", "Friend access required.")
    tx.set(ref, { grants: { ...doc.data()?.grants, [uid]: choices }, updatedAt: Date.now() }, { merge: true })
  })
  return { accepted: true }
})

export const simpliPantriSocialContext = onCall({ enforceAppCheck: true }, async request => {
  const uid = requireAuth(request)
  const householdID = request.data?.householdID
  if (householdID != null && (typeof householdID !== "string" || !/^[a-f0-9-]{36}$/i.test(householdID))) throw new HttpsError("invalid-argument", "Invalid household.")
  return readSocial(uid, householdID ?? null)
})

export const simpliPantriPublishSharing = onCall({ enforceAppCheck: true }, async request => {
  const uid = requireAuth(request)
  const home = await homeFor(uid, request.data?.householdID ?? null)
  const pantry = request.data?.pantry
  const tasks = request.data?.tasks
  if (!Array.isArray(pantry) || pantry.length > 400 || !Array.isArray(tasks) || tasks.length > 50) throw new HttpsError("invalid-argument", "Invalid shared view.")
  const cleanPantry = pantry.map((item: any) => {
    if (typeof item.id !== "string" || !/^[a-f0-9-]{36}$/i.test(item.id) || typeof item.name !== "string" || item.name.length > 160
      || !Number.isFinite(item.quantity) || item.quantity < 0 || item.quantity > 100000 || typeof item.unit !== "string" || item.unit.length > 40) throw new HttpsError("invalid-argument", "Invalid pantry item.")
    if (!Number.isFinite(item.updatedAt) || item.updatedAt > Date.now()+300000) throw new HttpsError("invalid-argument", "Invalid pantry update time.")
    const expirationDate = item.expirationDate == null ? null : item.expirationDate
    if (expirationDate !== null && (!Number.isFinite(expirationDate) || expirationDate < 0 || expirationDate > Date.now()+20*366*86400000)) throw new HttpsError("invalid-argument", "Invalid package date.")
    const locationKey = typeof item.locationKey === "string" ? item.locationKey.slice(0,80) : null
    return { id: item.id, name: item.name, quantity: item.quantity, unit: item.unit, updatedAt: Math.min(item.updatedAt, Date.now()), expirationDate, locationKey }
  })
  const cleanTasks = tasks.map((task: any) => {
    if (typeof task.id !== "string" || task.id.length > 100 || typeof task.title !== "string" || task.title.length > 160 || typeof task.completed !== "boolean") throw new HttpsError("invalid-argument", "Invalid task.")
    return { id: task.id, title: task.title, completed: task.completed, dueAt: typeof task.dueAt === "number" && Number.isFinite(task.dueAt) ? task.dueAt : null }
  })
  await adminDb.runTransaction(async tx => {
    const records = await Promise.all(cleanPantry.map(async item => {
      const ref = adminDb.collection("householdSharedPantries").doc(home.id).collection("items").doc(item.id)
      return { ref, item, prior: await tx.get(ref) }
    }))
    for (const {ref,item,prior} of records) {
      if ((prior.data()?.updatedAt ?? 0) <= item.updatedAt) tx.set(ref, item)
    }
    tx.set(adminDb.collection("socialProfiles").doc(uid), { name: displayName(request.data?.name), householdID: home.id.startsWith("personal_") ? null : home.id,
      householdName: home.name, tasks: cleanTasks, updatedAt: Date.now() }, { merge: true })
  })
  return { accepted: true }
})

export const simpliPantriProgressConfirm = onCall({ enforceAppCheck: true }, async request => {
  const uid = requireAuth(request)
  const home = await homeFor(uid, request.data?.householdID ?? null)
  const pointsFor: Record<string,number> = { scan:8, pantryAdd:12, pantryUse:18, pantryWaste:2, recipeCreate:20, recipeUse:24, groceryGenerate:14, groceryTask:12, guidanceTask:8 }
  if (!Array.isArray(request.data?.events) || request.data.events.length > 50) throw new HttpsError("invalid-argument", "Invalid activity queue.")
  const ids = new Set<string>()
  const events = request.data.events.map((event: any) => {
    const id = typeof event.id === "string" ? event.id.toLowerCase() : ""
    const occurredAt = typeof event.occurredAt === "string" ? Date.parse(event.occurredAt) : NaN
    if (!/^[a-f0-9-]{36}$/.test(id) || ids.has(id) || !Number.isFinite(occurredAt) || occurredAt > Date.now()+300000
      || !Number.isSafeInteger(event.points) || event.points <= 0 || event.points > (pointsFor[event.action] ?? 0)
      || (typeof event.householdID === "string" ? event.householdID.toLowerCase() : null) !== (typeof request.data.householdID === "string" ? request.data.householdID.toLowerCase() : null)) throw new HttpsError("invalid-argument", "Invalid activity event.")
    ids.add(id)
    return { id, action:event.action, points:event.points, occurredAt, day:new Date(occurredAt).toISOString().slice(0,10) }
  })
  const scoreRef = adminDb.collection("householdScores").doc(home.id)
  const profile = adminDb.collection("shoppingProfiles").doc(uid)
  return adminDb.runTransaction(async tx => {
    const score = await tx.get(scoreRef)
    const records = await Promise.all(events.map(async (event: any) => {
      const ref = adminDb.collection("gameProgressEvents").doc(hash(uid+"|"+event.id))
      return {event,ref,prior:await tx.get(ref)}
    }))
    const days = [...new Set<string>(events.map((event:any)=>event.day))]
    const quotas = new Map<string,{ref:any,used:number}>()
    await Promise.all(days.map(async day => {
      const ref = profile.collection("dailyGamePoints").doc(day)
      const doc = await tx.get(ref)
      quotas.set(day,{ref,used:doc.data()?.points ?? 0})
    }))
    let total = 0
    for (const {event,ref,prior} of records) {
      if (prior.exists) continue
      const quota = quotas.get(event.day)!
      const awarded = Date.now()-event.occurredAt > 30*86400000 ? 0 : Math.min(event.points, Math.max(0,250-quota.used))
      quota.used += awarded; total += awarded
      tx.set(ref,{actor:uid,householdID:home.id,action:event.action,points:awarded,occurredAt:event.occurredAt})
    }
    for (const quota of quotas.values()) tx.set(quota.ref,{points:quota.used})
    tx.set(scoreRef,{name:home.name,points:(score.data()?.points ?? 0)+total,updatedAt:Date.now()},{merge:true})
    return {acceptedIDs:events.map((event:any)=>event.id)}
  })
})
