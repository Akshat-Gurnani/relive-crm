import Link from "next/link";
import { redirect } from "next/navigation";
import { getStaff } from "@/lib/session";
import { getRefs } from "@/lib/refs";
import { dateOnly } from "@/lib/format";
import { Empty, Notice, Page, PageHeader } from "@/components/ui";

export const dynamic = "force-dynamic";

type Funnel = { stage: string; stage_position: number; reached: number };
type Health = { owner: string | null; open_leads: number; on_track: number; overdue: number; waiting_outcome: number; no_next_step: number; hot: number; warm: number; cold: number; avg_fit: number | null };

// Report for leads on the new status rules (created after switch-on): how far they got, how healthy each
// person's pipeline is, and what is holding leads up.
export default async function StatusReport() {
  const { sb, profile } = await getStaff();
  if (profile.role === "agent") redirect("/reports");
  const refs = await getRefs();
  const [setRes, funnelRes, healthRes, sitRes] = await Promise.all([
    sb.from("app_settings").select("value").eq("key", "status_model").maybeSingle(),
    sb.rpc("status_funnel", {}),
    sb.rpc("status_health"),
    sb.rpc("status_situations"),
  ]);
  const settings = (setRes.data?.value ?? {}) as { enabled?: boolean; since?: string | null };
  const funnel = ((funnelRes.data ?? []) as Funnel[]).filter((f) => f.stage !== "Lost");
  const health = ((healthRes.data ?? []) as Health[]).sort((a, b) => b.open_leads - a.open_leads);
  const situations = (sitRes.data ?? []) as { situation: string; leads: number }[];
  const top = funnel[0]?.reached || 0;
  const totals = health.reduce((t, h) => ({ open: t.open + h.open_leads, overdue: t.overdue + h.overdue, waiting: t.waiting + h.waiting_outcome, none: t.none + h.no_next_step }), { open: 0, overdue: 0, waiting: 0, none: 0 });
  const maxSit = Math.max(1, ...situations.map((s) => s.leads));

  return (
    <>
      <PageHeader crumbs={[{ label: "Reports", href: "/reports" }, { label: "Lead status" }]}>
        <span className="text-[12.5px] text-mute">Leads created {settings.since ? `since ${dateOnly(settings.since)}` : "after switch-on"}</span>
      </PageHeader>
      <Page>
        {!settings.enabled && <Notice tone="warn">The new lead status is switched off, so no new leads are joining it. {profile.role === "admin" && <Link href="/admin/playbooks" className="underline">Switch it on</Link>}</Notice>}
        <div className="grid gap-3 sm:grid-cols-4">
          {[["Open leads", totals.open, ""], ["Overdue", totals.overdue, "text-bad"], ["Waiting for an outcome", totals.waiting, "text-warn"], ["No next step", totals.none, "text-warn"]].map(([l, n, c]) => (
            <div key={l as string} className="panel p-4"><div className="label">{l}</div><div className={`figure text-[26px] ${c}`}>{n as number}</div></div>
          ))}
        </div>

        <section className="panel">
          <div className="panel-head"><h2 className="panel-title">How far leads got</h2><span className="text-[12px] text-mute">leads that reached each stage or beyond</span></div>
          {top === 0 ? <Empty emoji="compass">No leads on the new status yet.</Empty> : (
            <ol className="space-y-2 p-4">
              {funnel.map((f, i) => {
                const prev = i > 0 ? funnel[i - 1].reached : f.reached;
                const step = prev ? Math.round((f.reached / prev) * 100) : 0;
                return (
                  <li key={f.stage} className="grid grid-cols-[10rem_1fr_7rem] items-center gap-3 text-[13px]">
                    <span>{f.stage}</span>
                    <span className="h-6 rounded bg-white/[.04]"><span className="block h-6 rounded bg-accent/60" style={{ width: `${Math.max(2, (f.reached / top) * 100)}%` }} /></span>
                    <span className="figure text-right">{f.reached}{i > 0 && <span className="ml-1.5 text-[11.5px] text-mute">{step}%</span>}</span>
                  </li>
                );
              })}
            </ol>
          )}
        </section>

        <div className="grid gap-4 lg:grid-cols-[1.6fr_1fr]">
          <section className="panel">
            <div className="panel-head"><h2 className="panel-title">Pipeline health by person</h2><span className="text-[12px] text-mute">open leads only</span></div>
            {health.length === 0 ? <Empty emoji="compass">Nothing yet.</Empty> : (
              <div className="overflow-x-auto"><table className="w-full">
                <thead><tr><th className="th">Owner</th><th className="th text-right">Open</th><th className="th text-right">On track</th><th className="th text-right">Overdue</th><th className="th text-right">No outcome</th><th className="th text-right">No next step</th><th className="th text-right">Hot / warm / cold</th><th className="th text-right">Avg fit</th></tr></thead>
                <tbody>{health.map((h) => (
                  <tr key={h.owner ?? "none"} className="row">
                    <td className="td">{h.owner ? refs.staffName.get(h.owner) ?? "?" : <span className="text-mute">Unassigned</span>}</td>
                    <td className="td text-right figure">{h.open_leads}</td>
                    <td className="td text-right figure text-won">{h.on_track}</td>
                    <td className={`td text-right figure ${h.overdue ? "text-bad" : ""}`}>{h.overdue}</td>
                    <td className={`td text-right figure ${h.waiting_outcome ? "text-warn" : ""}`}>{h.waiting_outcome}</td>
                    <td className={`td text-right figure ${h.no_next_step ? "text-warn" : ""}`}>{h.no_next_step}</td>
                    <td className="td text-right figure">{h.hot} / {h.warm} / {h.cold}</td>
                    <td className="td text-right figure">{h.avg_fit ?? "–"}/5</td>
                  </tr>
                ))}</tbody>
              </table></div>
            )}
          </section>
          <section className="panel">
            <div className="panel-head"><h2 className="panel-title">What is holding leads up</h2><span className="text-[12px] text-mute">open leads by next-step plan</span></div>
            {situations.length === 0 ? <Empty emoji="compass">Nothing yet.</Empty> : (
              <ul className="space-y-2 p-4">{situations.map((s) => (
                <li key={s.situation} className="grid grid-cols-[1fr_auto] gap-2 text-[13px]">
                  <span>{s.situation}<span className="mt-1 block h-1.5 rounded bg-white/[.04]"><span className="block h-1.5 rounded bg-warn/60" style={{ width: `${(s.leads / maxSit) * 100}%` }} /></span></span>
                  <span className="figure">{s.leads}</span>
                </li>
              ))}</ul>
            )}
          </section>
        </div>
        <p className="text-[12px] text-faint">Older leads keep their old stages and are not counted here.</p>
      </Page>
    </>
  );
}
