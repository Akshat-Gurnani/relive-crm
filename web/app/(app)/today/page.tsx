import Link from "next/link";
import { redirect } from "next/navigation";
import { canLead, canWorkLeads, getStaff } from "@/lib/session";
import { ago, dateTime, one } from "@/lib/format";
import { getRefs } from "@/lib/refs";
import { ACTION_LABEL, QUEUE_REASON, getOutcomeCodes, messagesFor, playbooksEnabled, type PendingCall, type QueueItem } from "@/lib/playbooks";
import { Emoji, Empty, Notice, Page, PageHeader } from "@/components/ui";
import { CallButton } from "@/components/client";
import { QuickOutcome, WhatsAppMessage } from "@/components/playbooks";
import { completeTask, recordOutcome } from "../playbooks/actions";

type SP = Record<string, string | string[] | undefined>;

// The agent's day: calls that still need an outcome, then every task due today in working order.
export default async function TodayPage({ searchParams }: { searchParams: Promise<SP> }) {
  const sp = await searchParams;
  const { sb, profile, reports } = await getStaff();
  if (!canWorkLeads(profile.role)) redirect("/");
  const refs = await getRefs();
  const lead = canLead(profile.role, reports);
  const viewing = one(sp.as) && lead ? one(sp.as)! : profile.id;
  const mine = viewing === profile.id;

  const [enabled, codes, queueRes, pendingRes] = await Promise.all([
    playbooksEnabled(sb),
    getOutcomeCodes(sb),
    sb.rpc("my_queue", { p_user: viewing }),
    mine ? sb.rpc("pending_outcomes") : Promise.resolve({ data: [] as PendingCall[], error: null }),
  ]);
  const queue = (queueRes.data ?? []) as QueueItem[];
  const pending = (pendingRes.data ?? []) as PendingCall[];
  const msgs = await messagesFor(sb, queue.filter((q) => q.auto).map((q) => q.task_id));
  const phones = new Map<string, string>();
  const leadIds = [...new Set(queue.map((q) => q.lead_id).filter(Boolean))] as string[];
  if (leadIds.length) {
    const { data } = await sb.from("leads").select("id, person:people(phone_e164)").in("id", leadIds);
    for (const l of (data ?? []) as unknown as { id: string; person: { phone_e164: string } | null }[]) if (l.person) phones.set(l.id, l.person.phone_e164);
  }
  const now = Date.now();
  const overdue = queue.filter((q) => q.due_at && +new Date(q.due_at) < now).length;
  const ret = viewing === profile.id ? "/today" : `/today?as=${viewing}`;
  const callCodes = codes.filter((c) => c.kind === "call");
  const viewingName = refs.staffName.get(viewing) ?? "them";

  return (
    <>
      <PageHeader crumbs={[{ label: "Today" }]}>
        <span className="text-[12.5px] text-mute"><span className="figure text-[15px] text-ink">{queue.length}</span> to do · <span className={overdue ? "text-bad" : ""}>{overdue} overdue</span></span>
        {lead && (
          <form method="get" className="flex items-center gap-1.5">
            <select name="as" defaultValue={viewing} className="input h-8 w-48" aria-label="Whose day">
              <option value={profile.id}>My day</option>
              {refs.assignable.filter((s) => s.id !== profile.id && (profile.role === "admin" || reports.includes(s.id))).map((s) => <option key={s.id} value={s.id}>{s.full_name}</option>)}
            </select>
            <button className="btn-quiet h-8" type="submit">Show</button>
          </form>
        )}
      </PageHeader>
      <Page>
        {!enabled && <Notice tone="warn">Follow-up playbooks are switched off, so no new steps are being planned. {profile.role === "admin" ? <Link href="/admin/playbooks" className="underline">Switch them on</Link> : "An admin can switch them on."}</Notice>}
        {one(sp.error) && <Notice>{one(sp.error)}</Notice>}
        {one(sp.next) && <Notice tone="ok">{one(sp.next)}</Notice>}
        {one(sp.notice) && <Notice tone="ok">{one(sp.notice)}</Notice>}

        {mine && pending.length > 0 && (
          <section className="panel border-warn/40">
            <div className="panel-head"><h2 className="panel-title text-warn">Calls waiting for an outcome</h2><span className="text-[12px] text-mute">{pending.length} · every call needs one</span></div>
            <ul>{pending.map((p) => (
              <li key={p.call_id} className="row flex flex-wrap items-center gap-x-3 gap-y-1 px-4 py-3">
                <Emoji name="call" />
                <Link href={`/leads/${p.lead_id}`} className="font-medium hover:underline">{p.lead_label}</Link>
                <span className="text-[12.5px] text-mute">{p.direction === "incoming" ? "Incoming" : "Outgoing"} · {p.status === "connected" ? `${Math.floor(p.duration_seconds / 60)}m ${p.duration_seconds % 60}s` : "did not connect"} · {ago(p.started_at)}</span>
                <span className="ml-auto" />
                <QuickOutcome action={recordOutcome} leadId={p.lead_id} callId={p.call_id} codes={callCodes} ret={ret} defaultCode={p.suggested_code} />
              </li>
            ))}</ul>
          </section>
        )}

        <section className="panel">
          <div className="panel-head"><h2 className="panel-title">{mine ? "Your queue" : `${viewingName}'s queue`}</h2><span className="text-[12px] text-mute">due today and overdue, in the order to work them</span></div>
          {queue.length === 0 ? <Empty emoji="party">Nothing due today.</Empty> : (
            <ol>{queue.map((q, i) => {
              const late = q.due_at && +new Date(q.due_at) < now;
              const msg = msgs.get(q.task_id);
              return (
                <li key={q.task_id} className="row grid gap-2 px-4 py-4 md:grid-cols-[2rem_1fr]">
                  <span className="figure text-[15px] text-mute">{i + 1}</span>
                  <div className="min-w-0 space-y-2">
                    <div className="flex flex-wrap items-center gap-x-2.5 gap-y-1">
                      {q.action && <span className="rounded-md bg-accent/15 px-1.5 py-0.5 text-[11px] font-semibold uppercase tracking-wide text-accent-2">{ACTION_LABEL[q.action] ?? q.action}</span>}
                      <span className="font-medium">{q.title}</span>
                      {q.lead_id && <Link href={`/leads/${q.lead_id}`} className="text-accent-2 hover:underline">{q.lead_label}</Link>}
                      {q.stage && <span className="text-[12px] text-mute">· {q.stage}</span>}
                    </div>
                    <div className="flex flex-wrap gap-x-2 text-[12.5px] text-mute">
                      <span className={late ? "font-medium text-bad" : "text-ink"}>Due {dateTime(q.due_at)}{late ? ` · ${ago(q.due_at).replace(" ago", "")} overdue` : ""}</span>
                      <span>· {QUEUE_REASON[q.priority]}</span>
                      {!q.auto && <span>· added by hand</span>}
                    </div>
                    {q.talking_points && <p className="border-l-2 border-line/20 pl-3 text-[13px] text-ink/80">{q.talking_points}</p>}
                    {msg && <WhatsAppMessage text={msg.text} phone={msg.phone} template={msg.template} />}
                    <div className="flex flex-wrap gap-2 pt-1">
                      {q.lead_id && phones.get(q.lead_id) && (q.action === "call" || q.action == null) && <CallButton leadId={q.lead_id} phone={phones.get(q.lead_id)!} className="btn h-8 px-3 text-[12.5px]" />}
                      {q.lead_id && <Link href={`/leads/${q.lead_id}`} className="btn-quiet h-8 px-3 text-[12.5px]">{q.action === "log_visit" ? "Log the visit" : "Open lead"}</Link>}
                      {mine && q.action !== "call" && q.action !== "log_visit" && (
                        <form action={completeTask}><input type="hidden" name="task_id" value={q.task_id} /><input type="hidden" name="return" value={ret} /><button className="btn-quiet h-8 px-3 text-[12.5px]" type="submit">Mark done</button></form>
                      )}
                    </div>
                    {q.action === "call" && <p className="text-[11.5px] text-faint">Call, then record what happened. The outcome moves the lead to its next step.</p>}
                  </div>
                </li>
              );
            })}</ol>
          )}
        </section>
      </Page>
    </>
  );
}
