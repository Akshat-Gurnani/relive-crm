import type { SupabaseClient } from "@supabase/supabase-js";

// Follow-up playbooks (migration 0027): outcome codes, each lead's plan, and the next step's task and message.
export type OutcomeCode = {
  code: string; label: string; kind: "call" | "visit"; connected: boolean; miss: boolean; situation: string | null;
  closes: boolean; lost_reason: string | null; stage_on: string | null; needs: "date" | "datetime" | null; needs_required: boolean;
};
export type PlanState = {
  situation: string | null; label: string | null; step: number; status: "active" | "done" | "closed"; misses: number;
  last_code: string | null; last_outcome_at: string | null;
};
export type NextTask = {
  id: string; title: string; due_at: string | null; action: string | null; talking_points: string | null; assigned_to: string;
  plan_situation: string | null; plan_step: number | null; message: { template: string; text: string; phone: string } | null;
};
export type QueueItem = {
  task_id: string; lead_id: string | null; lead_label: string | null; title: string; action: string | null; talking_points: string | null;
  due_at: string | null; priority: number; situation: string | null; stage: string | null; auto: boolean;
};
export type PendingCall = {
  call_id: string; lead_id: string; lead_label: string; started_at: string; direction: string; status: string; duration_seconds: number; suggested_code: string | null;
};

export const ACTION_LABEL: Record<string, string> = { call: "Call", whatsapp: "WhatsApp", send_kit: "Send kit", log_visit: "Log visit" };
export const QUEUE_REASON: Record<number, string> = {
  1: "Customer chose this time", 2: "New lead", 3: "Visited lead", 4: "Family, away or visit plan", 5: "Follow-up",
};

export async function getOutcomeCodes(sb: SupabaseClient) {
  const { data } = await sb.from("outcome_codes").select("code,label,kind,connected,miss,situation,closes,lost_reason,stage_on,needs,needs_required").eq("active", true).order("position");
  return (data ?? []) as OutcomeCode[];
}

export async function playbooksEnabled(sb: SupabaseClient) {
  const { data } = await sb.from("app_settings").select("value").eq("key", "playbooks").maybeSingle();
  return !!(data?.value as { enabled?: boolean } | undefined)?.enabled;
}

export async function getPlan(sb: SupabaseClient, leadId: string): Promise<{ plan: PlanState | null; task: NextTask | null }> {
  const [planRes, taskRes] = await Promise.all([
    sb.from("lead_plans").select("situation,step,status,misses,last_code,last_outcome_at,playbook:playbooks(label)").eq("lead_id", leadId).maybeSingle(),
    sb.from("tasks").select("id,title,due_at,action,talking_points,assigned_to,plan_situation,plan_step").eq("lead_id", leadId).eq("auto", true).eq("status", "open").order("due_at").limit(1).maybeSingle(),
  ]);
  const p = planRes.data as (Omit<PlanState, "label"> & { playbook: { label: string } | null }) | null;
  const plan = p ? { ...p, label: p.playbook?.label ?? null } : null;
  let task: NextTask | null = null;
  if (taskRes.data) {
    const t = taskRes.data as Omit<NextTask, "message">;
    const { data: msg } = await sb.rpc("task_message", { p_task: t.id });
    task = { ...t, message: (msg as NextTask["message"]) ?? null };
  }
  return { plan, task };
}

// Messages for many tasks at once (Today screen). Failures just mean no message button.
export async function messagesFor(sb: SupabaseClient, taskIds: string[]) {
  const out = new Map<string, NonNullable<NextTask["message"]>>();
  await Promise.all(taskIds.map(async (id) => {
    const { data } = await sb.rpc("task_message", { p_task: id });
    if (data) out.set(id, data as NonNullable<NextTask["message"]>);
  }));
  return out;
}
