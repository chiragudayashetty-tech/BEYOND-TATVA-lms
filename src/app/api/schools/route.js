import { NextResponse } from "next/server";
import { createClient } from "@supabase/supabase-js";
import { SUPABASE_KEY, SUPABASE_URL } from "@/lib/supabase/config";

// GET /api/schools: school names for the website chat, in the order set in Studio → Races and batches →
// Sign-up school list (public_signup_schools, 20261204000001). Names only; they are on the sign-up screen anyway.
export const dynamic = "force-dynamic";

const CORS = { "access-control-allow-origin": "*", "access-control-allow-methods": "GET, OPTIONS" };

export async function GET() {
  const supabase = createClient(SUPABASE_URL, SUPABASE_KEY, { auth: { persistSession: false } });
  const { data, error } = await supabase.rpc("public_signup_schools");
  if (error) return NextResponse.json({ error: "Schools unavailable" }, { status: 503, headers: { ...CORS, "cache-control": "no-store" } });
  return NextResponse.json({ schools: (data ?? []).map((r) => r.name) },
    { headers: { ...CORS, "cache-control": "public, max-age=0, s-maxage=60, stale-while-revalidate=300" } });
}

export function OPTIONS() {
  return new NextResponse(null, { status: 204, headers: CORS });
}
