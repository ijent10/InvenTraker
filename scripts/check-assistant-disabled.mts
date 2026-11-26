import assert from "node:assert/strict"
import { ASSISTANT_ENABLED, isAssistantRequest, isWorkspaceWidgetEnabled } from "../src/lib/features.ts"
import { createWidgetRegistry } from "../src/lib/workspace-registry.ts"
import type { WidgetDefinition, DashboardLayout } from "../src/lib/workspace-contracts.ts"
assert.equal(ASSISTANT_ENABLED, false)
for (const path of ["/ai", "/ai/sources", "/api/ai/ask", "/api/mobile/v1/assistant/model", "/api/mobile/v1/assistant/context", "/api/mobile/v1/assistant/chats", "/api/mobile/v1/assistant/chats/saved-chat"]) assert.ok(isAssistantRequest(path), path)
for (const path of ["/dashboard", "/inventory", "/api/ai/autofill", "/api/mobile/v1/orders/recommend"]) assert.equal(isAssistantRequest(path), false, path)
assert.equal(isWorkspaceWidgetEnabled("assistant"), false)
assert.equal(isWorkspaceWidgetEnabled("inventory"), true)
const definition: WidgetDefinition = { id: "assistant", engineId: "assistant", title: "Assistant", description: "Saved widget", supportedSizes: ["small"], supportedShapes: ["rounded-square"], permissions: [], dataSource: "navigation:assistant", contentCapabilities: ["navigation"], availableActions: [], defaultRefreshPolicy: { strategy: "visibility", staleAfterSeconds: 60 }, fallbackRenderer: "unavailable" }
const registry = createWidgetRegistry([definition])
assert.deepEqual(registry.permitted(() => true), [], "Assistant must not appear in the widget catalog")
const saved: DashboardLayout = { id: "saved", userId: "user", organizationId: "org", deviceClass: "desktop", revision: 4, shapePreference: "rounded-square", updatedAt: "2026-11-26T15:00:00Z", widgets: [{ id: "saved-assistant", widgetDefinitionId: "assistant", engineId: "assistant", gridX: 0, gridY: 0, gridWidth: 3, gridHeight: 2, size: "small", mode: "fixed", preferences: {} }] }
assert.equal(registry.validate(saved), saved, "Old saved layouts must still validate without discarding any data")
console.log("Assistant disabled checks passed: route boundaries, hidden widget catalog, preserved saved layouts and unaffected operational routes.")
