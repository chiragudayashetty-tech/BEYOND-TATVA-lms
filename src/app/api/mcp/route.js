import { NextResponse } from "next/server";
import { createAdminClient } from "@/lib/supabase/admin";
import { handleMessage, mcpTokenValid } from "@/lib/mcp";

// Claude connector: POST /api/mcp (MCP, JSON-RPC over HTTP, no sessions, no streaming).
// Sign-in: "Authorization: Bearer <LMS_MCP_TOKEN>", or ?key=<LMS_MCP_TOKEN> for clients that can't send headers
// (claude.ai custom connectors). No token set in Vercel = connector off (401 for everyone).
export const dynamic = "force-dynamic";

const deny = () => NextResponse.json({ jsonrpc: "2.0", id: null, error: { code: -32001, message: "Unauthorized" } },
  { status: 401, headers: { "www-authenticate": "Bearer" } });

function tokenOf(request) {
  const auth = request.headers.get("authorization") ?? "";
  if (auth.toLowerCase().startsWith("bearer ")) return auth.slice(7).trim();
  return new URL(request.url).searchParams.get("key");
}

export async function POST(request) {
  if (!mcpTokenValid(tokenOf(request))) return deny();
  let body;
  try {
    body = await request.json();
  } catch {
    return NextResponse.json({ jsonrpc: "2.0", id: null, error: { code: -32700, message: "Parse error" } }, { status: 400 });
  }
  const db = createAdminClient();
  const headers = { "cache-control": "no-store" };
  if (Array.isArray(body)) {
    const out = (await Promise.all(body.slice(0, 20).map((m) => handleMessage(m, db)))).filter(Boolean);
    return out.length ? NextResponse.json(out, { headers }) : new NextResponse(null, { status: 202 });
  }
  const out = await handleMessage(body, db);
  return out ? NextResponse.json(out, { headers }) : new NextResponse(null, { status: 202 });
}

// No server-to-client stream and no sessions.
export function GET() {
  return new NextResponse(null, { status: 405, headers: { allow: "POST" } });
}
export const DELETE = GET;
