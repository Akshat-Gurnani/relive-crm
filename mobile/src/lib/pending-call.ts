import AsyncStorage from "@react-native-async-storage/async-storage";
import { Linking } from "react-native";
import { sb } from "./supabase";

// Tap-to-record: every tap on Call is saved on the server, and the app keeps asking until it knows what happened.
const KEY = "relive.pendingCall";
export type PendingCall = { id: string; leadId: string; phone: string; name: string; at: number };

const uuid = () => "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".replace(/[xy]/g, (c) => { const r = (Math.random() * 16) | 0; return (c === "x" ? r : (r & 3) | 8).toString(16); });

async function start(p: PendingCall) {
  const c = await sb();
  const { error } = await c.rpc("start_call_attempt", { p_id: p.id, p_lead: p.leadId, p_platform: "android_app", p_tapped_at: new Date(p.at).toISOString() });
  if (error) throw error;
}

export async function callLead(p: Omit<PendingCall, "at" | "id">) {
  const tap = { ...p, id: uuid(), at: Date.now() };
  await AsyncStorage.setItem(KEY, JSON.stringify(tap));
  start(tap).catch(() => {}); // sent again when the agent comes back
  await Linking.openURL(`tel:${p.phone}`);
}

// The call to ask about: the one just made, or an older one that was never answered.
export async function takePendingCall(): Promise<PendingCall | null> {
  const raw = await AsyncStorage.getItem(KEY);
  if (raw) {
    const p = JSON.parse(raw) as PendingCall;
    if (Date.now() - p.at < 4000) return null; // the dialer has not really opened yet
    try { if (p.id) await start(p); await AsyncStorage.removeItem(KEY); } catch { /* offline: keep it */ }
    return p;
  }
  const c = await sb();
  const { data: { session } } = await c.auth.getSession();
  if (!session) return null;
  const { data } = await c.from("call_attempts").select("id,lead_id,phone_e164,tapped_at,lead:leads(person:people(full_name))")
    .eq("agent_id", session.user.id).eq("platform", "android_app").is("resolved_at", null)
    .gte("tapped_at", new Date(Date.now() - 7 * 86400000).toISOString()).order("tapped_at").limit(1).maybeSingle();
  if (!data) return null;
  const lead = data.lead as unknown as { person: { full_name: string | null } | null } | null;
  return { id: data.id, leadId: data.lead_id, phone: data.phone_e164, name: lead?.person?.full_name ?? "Lead", at: Date.parse(data.tapped_at) };
}

export async function finishTap(id: string, result: "connected" | "not_answered" | "not_dialled", extra: { outcome?: string | null; notes?: string | null } = {}) {
  const c = await sb();
  const { data, error } = await c.rpc("finish_call_attempt", { p_id: id, p_result: result, p_outcome: extra.outcome ?? null, p_notes: extra.notes ?? null });
  if (error) throw error;
  return data as { call_id: string | null };
}
