import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { fromLocalInput } from "@/lib/format";

export const dynamic = "force-dynamic";

async function signedIn() {
  const sb = await createClient();
  const { data: { user } } = await sb.auth.getUser();
  return user ? { sb, user } : null;
}
const no = (error: string, status: number) => NextResponse.json({ error }, { status });

// The oldest tapped call the agent has not answered for.
export async function GET() {
  const s = await signedIn();
  if (!s) return no("signed out", 401);
  const { data, error } = await s.sb.from("call_attempts")
    .select("id,lead_id,tapped_at,lead:leads(person:people(full_name))")
    .eq("agent_id", s.user.id).is("resolved_at", null)
    .gte("tapped_at", new Date(Date.now() - 7 * 86400000).toISOString())
    .order("tapped_at").limit(20);
  if (error) return no(error.message, 400);
  return NextResponse.json({ pending: data ?? [] });
}

export async function POST(req: Request) {
  const s = await signedIn();
  if (!s) return no("signed out", 401);
  const b = await req.json().catch(() => null);
  if (!b?.id) return no("bad request", 400);
  const { data, error } = b.action === "start"
    ? await s.sb.rpc("start_call_attempt", { p_id: b.id, p_lead: b.leadId, p_platform: b.platform, p_tapped_at: b.tappedAt })
    : await s.sb.rpc("finish_call_attempt", { p_id: b.id, p_result: b.result, p_away_seconds: b.away ?? null,
        p_outcome: b.outcome || null, p_notes: b.notes || null, p_followup: fromLocalInput(b.followup) });
  if (error) return no(error.message, 400);
  return NextResponse.json(data ?? { ok: true });
}
