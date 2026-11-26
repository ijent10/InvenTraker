import { NextResponse, type NextRequest } from "next/server"
import { ASSISTANT_ENABLED, isAssistantRequest } from "@/lib/features"

export function middleware(request: NextRequest) {
  if (!ASSISTANT_ENABLED && isAssistantRequest(request.nextUrl.pathname)) {
    if (request.nextUrl.pathname.startsWith("/api/")) {
      return NextResponse.json({ error: "Assistant is unavailable.", code: "assistant_unavailable" }, { status: 503, headers: { "Cache-Control": "no-store" } })
    }
    return NextResponse.redirect(new URL("/dashboard", request.url))
  }
  return NextResponse.next()
}

export const config = { matcher: ["/ai/:path*", "/api/ai/ask", "/api/mobile/v1/assistant/:path*"] }
