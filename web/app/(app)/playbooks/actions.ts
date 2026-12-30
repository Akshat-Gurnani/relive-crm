"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { getStaff } from "@/lib/session";
import { dateTime, fromLocalInput } from "@/lib/format";

// Server actions for the follow-up playbooks. Errors and the "what happens next" message come back in the query string.
const str = (f: FormData, k: string) => {
  const v = String(f.get(k) ?? "").trim();
  return v === "" ? null : v;
};
function back(ret: string, params: Record<string, string | null | undefined>): never {
  const [path, qs] = ret.split("?");
  const p = new URLSearchParams(qs ?? "");
  ["error", "notice", "next", "lost"].forEach((k) => p.delete(k));
  Object.entries(params).forEach(([k, v]) => { if (v) p.set(k, v); });
  revalidatePath(path);
  revalidatePath("/today");
  const s = p.toString();
  redirect(s ? `${path}?${s}` : path);
}
type Result = { next_task: { title: string; due_at: string | null; assigned_to: string } | null; suggest_lost: string | null; plan_status: string | null; code: string };

async function describe(r: Result, selfId: string) {
  if (r.suggest_lost) return { notice: `Saved. No more follow-ups for this lead.`, lost: r.suggest_lost };
  if (r.next_task) {
    const who = r.next_task.assigned_to === selfId ? "" : " (for the team leader)";
    return { next: `Next: ${r.next_task.title}${r.next_task.due_at ? `, ${dateTime(r.next_task.due_at)}` : ""}${who}` };
  }
  return { notice: "Saved." };
}

// After a call: optional manual call log (web), then the outcome, qualification answers and next step.
export async function recordOutcome(formData: FormData) {
  const ret = str(formData, "return") ?? "/today";
  const leadId = str(formData, "lead_id");
  const code = str(formData, "code");
  if (!leadId) back(ret, { error: "Lead missing." });
  if (!code) back(ret, { error: "Pick what happened on the call." });
  const { sb, profile } = await getStaff();

  let callId = str(formData, "call_id");
  if (!callId && str(formData, "log_call") === "1") {
    const { data, error } = await sb.rpc("log_call", { p: {
      lead_id: leadId, phone: str(formData, "phone"), direction: "outgoing", provider: "manual",
      duration_seconds: Number(str(formData, "duration_seconds") ?? 0) || 0,
      status: (Number(str(formData, "duration_seconds") ?? 0) || 0) > 0 ? "connected" : "not_connected",
    } });
    if (error) back(ret, { error: error.message });
    callId = (data as { call_id?: string } | null)?.call_id ?? null;
  }
  const p: Record<string, string | null> = {
    lead_id: leadId, code, call_id: callId, notes: str(formData, "notes"),
    chosen_at: fromLocalInput(str(formData, "chosen_at")) ?? (str(formData, "chosen_date") ? `${str(formData, "chosen_date")}T11:00:00+05:30` : null),
    followup_at: fromLocalInput(str(formData, "followup_at")),
    budget_band: str(formData, "budget_band"), property_type: str(formData, "property_type"), location_pref: str(formData, "location_pref"),
    purpose: str(formData, "purpose"), timeline: str(formData, "timeline"),
  };
  const { data, error } = await sb.rpc("record_outcome", { p });
  if (error) back(ret, { error: error.message });
  back(ret, await describe(data as Result, profile.id));
}

export async function recordVisitOutcome(formData: FormData) {
  const ret = str(formData, "return") ?? "/today";
  const { sb, profile } = await getStaff();
  const p = {
    visit_id: str(formData, "visit_id"), code: str(formData, "code"), feedback: str(formData, "feedback"),
    chosen_at: fromLocalInput(str(formData, "chosen_at")),
  };
  if (!p.code) back(ret, { error: "Pick what happened at the visit." });
  const { data, error } = await sb.rpc("record_visit_outcome", { p });
  if (error) back(ret, { error: error.message });
  back(ret, await describe(data as Result, profile.id));
}

// Ticking a playbook task done moves the lead to its next step; tell the agent what that is.
export async function completeTask(formData: FormData) {
  const ret = str(formData, "return") ?? "/today";
  const taskId = str(formData, "task_id");
  const { sb, profile } = await getStaff();
  const { data: t } = await sb.from("tasks").select("lead_id").eq("id", taskId!).maybeSingle();
  const { error } = await sb.from("tasks").update({ status: "done" }).eq("id", taskId!);
  if (error) back(ret, { error: error.message });
  if (t?.lead_id) {
    const { data: n } = await sb.from("tasks").select("title,due_at,assigned_to").eq("lead_id", t.lead_id).eq("auto", true).eq("status", "open").order("due_at").limit(1).maybeSingle();
    if (n) back(ret, { next: `Done. Next: ${n.title}${n.due_at ? `, ${dateTime(n.due_at)}` : ""}${n.assigned_to === profile.id ? "" : " (for the team leader)"}` });
  }
  back(ret, { notice: "Done." });
}

export async function savePlaybookSettings(formData: FormData) {
  const { sb, profile } = await getStaff();
  if (profile.role !== "admin") redirect("/");
  const { data } = await sb.from("app_settings").select("value").eq("key", "playbooks").maybeSingle();
  const value = {
    ...((data?.value as Record<string, unknown>) ?? {}),
    enabled: formData.get("enabled") === "on",
    outcome_nags: formData.get("outcome_nags") === "on",
    work_start: str(formData, "work_start") ?? "10:00",
    work_end: str(formData, "work_end") ?? "20:00",
  };
  // switching on for the first time sets the date from which missing outcomes are chased
  if (value.enabled && !(data?.value as { enabled?: boolean } | undefined)?.enabled) (value as Record<string, unknown>).since = new Date().toISOString();
  const { error } = await sb.from("app_settings").update({ value }).eq("key", "playbooks");
  if (error) back("/admin/playbooks", { error: error.message });
  const { data: smRow } = await sb.from("app_settings").select("value").eq("key", "status_model").maybeSingle();
  const sm = (smRow?.value as { enabled?: boolean; since?: string | null } | undefined) ?? {};
  const smOn = formData.get("status_enabled") === "on";
  const smValue = { ...sm, enabled: smOn, since: smOn && !sm.enabled ? new Date().toISOString() : sm.since ?? null };
  const r2 = await sb.from("app_settings").update({ value: smValue }).eq("key", "status_model");
  back("/admin/playbooks", r2.error ? { error: r2.error.message } : { notice: "Saved." });
}
