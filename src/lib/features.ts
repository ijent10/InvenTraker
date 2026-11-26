// Keep Assistant data and implementation available for a future release.
export const ASSISTANT_ENABLED = false

export function isWorkspaceWidgetEnabled(id: string) {
  return id !== "assistant" || ASSISTANT_ENABLED
}

export function isAssistantRequest(pathname: string) {
  return pathname === "/ai" || pathname.startsWith("/ai/") || pathname === "/api/ai/ask" || pathname.startsWith("/api/mobile/v1/assistant/") || pathname === "/api/mobile/v1/assistant"
}
