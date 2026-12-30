import { sb } from "./supabase";

// Follow-up playbooks (migration 0027), the phone side of web/lib/playbooks.ts.
export type OutcomeCode = {
  code: string; label: string; kind: "call" | "visit"; connected: boolean; closes: boolean; lost_reason: string | null;
  needs: "date" | "datetime" | null; needs_required: boolean;
};
export type QueueItem = {
  task_id: string; lead_id: string | null; lead_label: string | null; title: string; action: string | null;
  talking_points: string | null; due_at: string | null; priority: number;
};
export type PendingOutcome = { call_id: string; lead_id: string; lead_label: string; started_at: string; duration_seconds: number; suggested_code: string | null };
export type OutcomeResult = { next_task: { title: string; due_at: string | null } | null; suggest_lost: string | null };

export async function playbooksEnabled() {
  const c = await sb();
  const { data } = await c.from("app_settings").select("value").eq("key", "playbooks").maybeSingle();
  return !!(data?.value as { enabled?: boolean } | undefined)?.enabled;
}
export async function outcomeCodes(kind: "call" | "visit") {
  const c = await sb();
  const { data, error } = await c.from("outcome_codes").select("code,label,kind,connected,closes,lost_reason,needs,needs_required").eq("active", true).eq("kind", kind).order("position");
  if (error) throw error;
  return (data ?? []) as OutcomeCode[];
}
export async function playbookDay() {
  const c = await sb();
  const [p, q] = await Promise.all([c.rpc("pending_outcomes"), c.rpc("my_queue", { p_user: null })]);
  if (p.error) throw p.error;
  if (q.error) throw q.error;
  return { pending: (p.data ?? []) as PendingOutcome[], queue: (q.data ?? []) as QueueItem[] };
}
export async function taskMessage(taskId: string) {
  const c = await sb();
  const { data } = await c.rpc("task_message", { p_task: taskId });
  return (data ?? null) as { text: string; phone: string } | null;
}
