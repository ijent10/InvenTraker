import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import ts from "typescript"
import { firestoreCollections, userPreferencesPath } from "../src/lib/firestore-schema.ts"
import { generateTodayIssues, operationalObservability } from "../src/lib/today-issues.ts"

// Execute the actual route with an in-memory Firestore transport. No credentials,
// deployed server, model calls or production writes are used by this check.
type RecordValue = Record<string, unknown>
const reads: Array<{ name: string; store?: string }> = []
const writes: Array<{ id: string; value: RecordValue }> = []
let authorized = false
let legacyDirectory = false
let canView = true
const operational = ["inventory", "inventoryBatches", "orders", "healthChecks", "stockOperations", "operationalIssues"]
const records: Record<string, RecordValue[]> = {
  stores: [{ id: "a", name: "Store A" }, { id: "b", name: "Store B" }],
  inventory: [
    { id: "item-a", storeId: "a", name: "Apples", onHand: 0, par: 10, reorderPoint: 3 },
    { id: "item-b", storeId: "b", name: "Pears", onHand: 2, par: 10, reorderPoint: 3 }
  ],
  inventoryBatches: [],
  orders: [{ id: "order-a", storeId: "a", status: "Draft" }, { id: "order-b", storeId: "b", status: "Draft" }],
  healthChecks: [{ id: "check-a", storeId: "a" }, { id: "check-b", storeId: "b" }],
  stockOperations: [], notifications: [],
  operationalIssues: [{ id: "old-a", storeId: "a", status: "open" }, { id: "old-b", storeId: "b", status: "open" }]
}

function collection(name: string, store?: string) {
  return {
    where(field: string, operation: string, value: string) {
      if (name === "organizations") return collection(name)
      assert.equal(field, "storeId")
      assert.equal(operation, "==")
      return collection(name, value)
    },
    doc(id: string) { return { id } },
    async get() {
      if (operational.includes(name)) {
        assert.ok(authorized, `${name} was loaded before store authorization`)
        assert.ok(store, `${name} must be queried for a concrete store`)
      }
      reads.push({ name, store })
      const values = name === "stores" && legacyDirectory ? [] : records[name] ?? []
      const docs = values.filter(value => !store || value.storeId === store).map(value => ({
        id: String(value.id), data: () => value, ref: { id: String(value.id) }
      }))
      return { docs, empty: docs.length === 0 }
    }
  }
}

const db = {
  collection(name: string) {
    if (name !== "orgs") return collection(name)
    return {
      doc() {
        return {
          get: async () => ({ id: "test-org", data: () => ({ companyName: "Test" }) }),
          collection
        }
      }
    }
  },
  doc() { return { get: async () => ({ data: () => ({ mobileWorkShortcut: "spotCheck" }) }) } },
  batch() {
    return {
      set(ref: { id: string }, value: RecordValue) { writes.push({ id: ref.id, value }) },
      update(ref: { id: string }, value: RecordValue) { writes.push({ id: ref.id, value }) },
      async commit() {}
    }
  }
}
const principal = { uid: "test-user", orgId: "test-org", email: "test@example.invalid", member: { storeId: "a" }, permissions: [], db }
const dependencies = {
  "@/lib/firebase-admin": { adminFieldValue: async () => ({ serverTimestamp: () => "test-timestamp" }) },
  "@/lib/firestore-schema": { firestoreCollections, userPreferencesPath },
  "@/lib/mobile-api": {
    requireMobilePrincipal: async () => principal,
    mobileCapabilities: () => ({ canViewInventory: canView, canViewOrders: canView, canViewHealthChecks: canView }),
    canAccessMobileStore: () => true,
    mobileAssignedStores: () => [{ id: "a", name: "Assigned legacy store" }],
    requireMobileStoreId: (id: string) => { assert.ok(id); return id },
    assertStoreAccess: async (_principal: unknown, id: string) => {
      if (!["a", "b"].includes(id)) throw new Error("store_access_denied")
      authorized = true
    },
    orgCollection: (_principal: unknown, name: string) => collection(name),
    mobileRecord: (id: string, value: RecordValue) => ({ ...value, id }),
    mobileRecordMatchesStore: (value: RecordValue, store: string) => value.storeId === store,
    MOBILE_WORK_SHORTCUTS: ["spotCheck"],
    mobileEnvelope: (data: unknown) => ({ data }),
    mobileError: () => Response.json({ error: "denied" }, { status: 403 })
  },
  "@/lib/today-issues": { generateTodayIssues, operationalObservability },
  "@/lib/ai/operational-decisions": { selectTodayIssues: async (issues: unknown[]) => issues }
}
const source = readFileSync(new URL("../src/app/api/mobile/v1/bootstrap/route.ts", import.meta.url), "utf8")
const compiled = ts.transpileModule(source, { compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 } }).outputText
const isolated = compiled.replace(/import\s*\{([^}]+)\}\s*from\s*["']([^"']+)["'];?/g, (_match, names, path) => {
  assert.ok(Object.hasOwn(dependencies, path), `Unexpected route dependency ${path}`)
  return `const {${names}} = globalThis.__mobileBootstrapDependencies[${JSON.stringify(path)}];`
})
;(globalThis as unknown as Record<string, unknown>).__mobileBootstrapDependencies = dependencies
const { GET } = await import(`data:text/javascript;base64,${Buffer.from(isolated).toString("base64")}`)

async function run(query: string) {
  reads.length = 0
  writes.length = 0
  authorized = false
  return GET(new Request(`http://localhost/api/mobile/v1/bootstrap${query}`)) as Promise<Response>
}

let response = await run("?storeId=b")
assert.equal(response.status, 200)
let { data } = await response.json()
assert.equal(data.selectedStoreId, "b")
assert.deepEqual(data.inventory.map((item: RecordValue) => item.id), ["item-b"])
assert.deepEqual(data.orders.map((order: RecordValue) => order.id), ["order-b"])
assert.ok(reads.filter(read => operational.includes(read.name)).every(read => read.store === "b"))
assert.ok(writes.every(write => write.id !== "old-a" && (!write.value.storeId || write.value.storeId === "b")))

response = await run("")
assert.equal(response.status, 200)
;({ data } = await response.json())
assert.equal(data.selectedStoreId, "a")
assert.ok(data.today.issues.length > 0)
assert.ok(data.today.issues.every((issue: RecordValue) => issue.storeId === "a"))
assert.ok(writes.some(write => write.id === "old-a" && write.value.status === "resolved"))
assert.ok(writes.every(write => write.id !== "old-b"))

response = await run("?storeId=denied")
assert.equal(response.status, 403)
assert.equal(reads.length, 0)

canView = false
response = await run("?storeId=a")
assert.equal(response.status, 200)
;({ data } = await response.json())
assert.deepEqual(data.inventory, [])
assert.deepEqual(data.orders, [])
assert.deepEqual(data.healthChecks, [])
assert.ok(reads.every(read => !["inventory", "inventoryBatches", "orders", "healthChecks"].includes(read.name)))

legacyDirectory = true
canView = true
response = await run("")
assert.equal(response.status, 200)
;({ data } = await response.json())
assert.equal(data.selectedStoreId, "a")
assert.equal(data.stores[0].assignmentSource, "member")
console.log("Mobile bootstrap passed: store-scoped reads after authorization, default store, permissions, legacy member assignment, scoped Today issues and resolution writes.")
