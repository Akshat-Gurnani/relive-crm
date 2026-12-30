import Link from "next/link";
import { redirect } from "next/navigation";
import { getStaff } from "@/lib/session";
import { getRefs } from "@/lib/refs";
import { one } from "@/lib/format";
import { ACTION_LABEL } from "@/lib/playbooks";
import { Notice, Page, PageHeader } from "@/components/ui";
import { savePlaybookSettings } from "../../playbooks/actions";

export const dynamic = "force-dynamic";

type Settings = { enabled?: boolean; outcome_nags?: boolean; work_start?: string; work_end?: string; overdue_agent_minutes?: number; overdue_manager_minutes?: number; overdue_manager_minutes_priority?: number };
type Step = { situation: string; step: number; action: string; title: string; talking_points: string | null; from_anchor: boolean; delay: string; at_time: string | null; assignee: string; template_name: string | null };
type Playbook = { situation: string; label: string; description: string | null; then_situation: string | null };
type Tpl = { name: string; body: string };

const ORDER = ["new_lead", "no_answer_new", "no_answer", "call_at", "wants_details", "visit_fixed", "visit_noshow", "visit_done", "away", "family", "finance", "price", "mismatch", "event", "thinking", "nurture"];
const ANCHOR: Record<string, string> = { visit_fixed: "the visit", event: "the event", away: "the return date", finance: "the expected date", call_at: "the chosen time" };

function mins(iv: string) {
  let m = 0; const d = iv.match(/(-?\d+) days?/); if (d) m += Number(d[1]) * 1440;
  const t = iv.match(/(-?)(\d{2}):(\d{2}):\d{2}/); if (t) m += (t[1] ? -1 : 1) * (Number(t[2]) * 60 + Number(t[3]));
  return m;
}
function span(m: number) { const a = Math.abs(m); if (a % 1440 === 0) return `${a / 1440} day${a === 1440 ? "" : "s"}`; if (a % 60 === 0) return `${a / 60} hour${a === 60 ? "" : "s"}`; return `${a} min`; }
function clock(t: string) { const [h, m] = t.split(":").map(Number); return `${h % 12 || 12}:${String(m).padStart(2, "0")} ${h >= 12 ? "pm" : "am"}`; }
function timing(s: Step) {
  const m = mins(s.delay), at = s.at_time ? clock(s.at_time) : null;
  if (s.from_anchor) {
    const a = ANCHOR[s.situation] ?? "the plan date";
    if (m === 0) return at ? `${at} on the day of ${a}` : `At ${a}`;
    return `${at ? `${at}, ` : ""}${span(m)} ${m < 0 ? "before" : "after"} ${a}`;
  }
  if (m === 0) return "Straight away (in working hours)";
  return at ? (m === 1440 ? `Next day, ${at}` : `${span(m)} later, ${at}`) : `${span(m)} later`;
}

// Admin: switch the follow-up playbooks on or off, set working hours, and see every playbook, step and message.
export default async function PlaybooksAdmin({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const sp = await searchParams;
  const { sb, profile } = await getStaff();
  if (profile.role !== "admin") redirect("/admin");
  const refs = await getRefs();
  const [smRes, setRes, pbRes, stRes, tplRes, staffRes] = await Promise.all([
    sb.from("app_settings").select("value").eq("key", "status_model").maybeSingle(),
    sb.from("app_settings").select("value").eq("key", "playbooks").maybeSingle(),
    sb.from("playbooks").select("situation,label,description,then_situation"),
    sb.from("playbook_steps").select("situation,step,action,title,talking_points,from_anchor,delay,at_time,assignee,template_name").order("step"),
    sb.from("message_templates").select("name,body").eq("channel", "whatsapp").eq("active", true),
    sb.from("profiles").select("id,full_name,role,manager_id,phone,active").in("role", ["agent", "manager"]).eq("active", true),
  ]);
  const s = (setRes.data?.value ?? {}) as Settings;
  const sm = (smRes.data?.value ?? {}) as { enabled?: boolean; since?: string | null };
  const pbs = new Map(((pbRes.data ?? []) as Playbook[]).map((p) => [p.situation, p]));
  const steps = (stRes.data ?? []) as Step[];
  const tpl = new Map(((tplRes.data ?? []) as Tpl[]).map((t) => [t.name, t.body]));
  const staff = (staffRes.data ?? []) as { id: string; full_name: string; role: string; manager_id: string | null; phone: string | null }[];
  const agents = staff.filter((p) => p.role === "agent");
  const noLeader = agents.filter((a) => !a.manager_id);
  const noPhone = staff.filter((a) => !a.phone);

  return (
    <>
      <PageHeader crumbs={[{ label: "Admin", href: "/admin" }, { label: "Follow-up playbooks" }]} />
      <Page>
        {one(sp.error) && <Notice>{one(sp.error)}</Notice>}
        {one(sp.notice) && <Notice tone="ok">{one(sp.notice)}</Notice>}
        {(noLeader.length > 0 || noPhone.length > 0) && (
          <Notice tone="warn">
            {noLeader.length > 0 && <>{noLeader.length} of {agents.length} agents have no team leader, so their escalations and team-leader steps have nobody to go to. </>}
            {noPhone.length > 0 && <>{noPhone.length} people have no phone number, so their messages show &ldquo;[your number]&rdquo;. </>}
            Set both on the <Link href="/admin?tab=staff" className="underline">Staff</Link> tab.
          </Notice>
        )}
        <section className="panel">
          <div className="panel-head"><h2 className="panel-title">Switch</h2><span className={`text-[12.5px] font-semibold ${s.enabled ? "text-won" : "text-warn"}`}>{s.enabled ? "On" : "Off"}</span></div>
          <form action={savePlaybookSettings} className="grid gap-3 p-4 md:grid-cols-4">
            <label className="flex items-center gap-2 text-[13.5px] md:col-span-2"><input type="checkbox" name="enabled" defaultChecked={!!s.enabled} className="h-4 w-4 accent-[rgb(var(--accent))]" />Plan next steps from call and visit outcomes</label>
            <label className="flex items-center gap-2 text-[13.5px] md:col-span-4"><input type="checkbox" name="status_enabled" defaultChecked={!!sm.enabled} className="h-4 w-4 accent-[rgb(var(--accent))]" />New lead status for leads created from now on (Qualified stage, stage checks, worked-out heat){sm.since && <span className="text-[12px] text-mute">· on since {new Date(sm.since).toLocaleDateString("en-IN", { timeZone: "Asia/Kolkata" })}</span>}</label>
            <label className="flex items-center gap-2 text-[13.5px] md:col-span-2"><input type="checkbox" name="outcome_nags" defaultChecked={s.outcome_nags !== false} className="h-4 w-4 accent-[rgb(var(--accent))]" />Chase calls with no outcome (agent after 30 min, team leader after a day)</label>
            <div><label className="label" htmlFor="ws">Working hours from</label><input id="ws" name="work_start" type="time" defaultValue={s.work_start ?? "10:00"} className="input" /></div>
            <div><label className="label" htmlFor="we">to</label><input id="we" name="work_end" type="time" defaultValue={s.work_end ?? "20:00"} className="input" /></div>
            <p className="text-[12px] text-mute md:col-span-2 md:self-end">Steps counted from now stay inside these hours. Times a customer chose, and times counted from a visit or event, are kept as they are. Overdue tasks alert the agent after {Math.round((s.overdue_agent_minutes ?? 120) / 60)} hours and the team leader after {Math.round((s.overdue_manager_minutes ?? 1440) / 60)} hours ({Math.round((s.overdue_manager_minutes_priority ?? 240) / 60)} hours for hot and visited leads).</p>
            <div className="flex justify-end md:col-span-4"><button className="btn" type="submit">Save</button></div>
          </form>
        </section>

        <section className="panel">
          <div className="panel-head"><h2 className="panel-title">Team leaders</h2><span className="text-[12px] text-mute">who gets escalations and team-leader steps</span></div>
          <div className="overflow-x-auto"><table className="w-full">
            <thead><tr><th className="th">Agent</th><th className="th">Team leader</th><th className="th">Phone on profile</th></tr></thead>
            <tbody>{agents.map((a) => (
              <tr key={a.id} className="row"><td className="td">{a.full_name}</td><td className="td">{a.manager_id ? refs.staffName.get(a.manager_id) : <span className="text-bad">None</span>}</td><td className="td">{a.phone ?? <span className="text-bad">None</span>}</td></tr>
            ))}</tbody>
          </table></div>
        </section>

        <div className="grid gap-4 lg:grid-cols-2">
          {ORDER.filter((k) => pbs.has(k)).map((k) => {
            const p = pbs.get(k)!;
            return (
              <section key={k} className="panel">
                <div className="border-b border-line/10 px-4 py-3"><h2 className="panel-title">{p.label}</h2><p className="mt-0.5 text-[12px] text-mute">{p.description}</p></div>
                <ol className="space-y-2.5 p-4">
                  {steps.filter((st) => st.situation === k).map((st) => (
                    <li key={st.step} className="grid grid-cols-[1.5rem_1fr] gap-2 text-[13px]">
                      <span className="figure text-mute">{st.step}</span>
                      <div className="space-y-1">
                        <div><span className="mr-1.5 rounded bg-accent/15 px-1.5 py-0.5 text-[10.5px] font-semibold uppercase text-accent-2">{ACTION_LABEL[st.action]}</span>{st.title}{st.assignee === "manager" && <span className="text-warn"> · team leader</span>}</div>
                        <div className="text-[12px] text-mute">{timing(st)}</div>
                        {st.template_name && tpl.get(st.template_name) && (
                          <details><summary className="cursor-pointer text-[12px] text-accent-2">Message: {st.template_name}</summary>
                            <p className="mt-1 whitespace-pre-wrap rounded-lg bg-[#1f4a33] px-3 py-2 text-[12.5px] text-[#e6f5ea]">{tpl.get(st.template_name)}</p></details>
                        )}
                      </div>
                    </li>
                  ))}
                </ol>
                <div className="border-t border-line/10 px-4 py-2 text-[12px] text-mute">Then: {p.then_situation ? pbs.get(p.then_situation)?.label : "the plan ends"}</div>
              </section>
            );
          })}
        </div>
      </Page>
    </>
  );
}
