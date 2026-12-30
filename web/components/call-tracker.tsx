"use client";
import { useCallback, useEffect, useState } from "react";
import { usePathname, useRouter } from "next/navigation";
import { OutcomeFields } from "@/components/playbooks";
import { readTap, sendTap, writeTap } from "@/lib/call-tap";
import type { OutcomeCode } from "@/lib/playbooks";

type Pending = { id: string; lead_id: string; tapped_at: string; lead: { person: { full_name: string | null } | null } | null };
type Picks = { budget?: string[]; property_type?: string[]; location?: string[]; purpose?: string[]; timeline?: string[] };
type Props = { playbooks: boolean; codes: OutcomeCode[]; picks: Picks; action: (f: FormData) => void };

const clock = (s: number) => `${Math.floor(s / 60)}m ${s % 60}s`;

// Asks what happened after every tapped call, and keeps asking until it is answered.
export function CallTracker({ playbooks, codes, picks, action }: Props) {
  const [pending, setPending] = useState<Pending[]>([]);
  const [talking, setTalking] = useState<string | null>(null);
  const [next, setNext] = useState<{ leadId: string; callId: string; connected: boolean } | null>(null);
  const [notes, setNotes] = useState("");
  const [followup, setFollowup] = useState("");
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState("");
  const router = useRouter();
  const path = usePathname();

  const load = useCallback(async () => {
    const t = readTap();
    if (t && !t.sent) await sendTap(t);
    try {
      const res = await fetch("/api/calls", { cache: "no-store" });
      if (res.ok) setPending((await res.json()).pending);
    } catch {}
  }, []);

  useEffect(() => {
    let timer: ReturnType<typeof setTimeout>;
    const check = () => {
      const t = readTap();
      if (document.visibilityState === "hidden") {
        if (t && !t.leftAt) writeTap({ ...t, leftAt: Date.now() });
        return;
      }
      if (t?.leftAt) writeTap({ ...t, away: Math.round((Date.now() - t.leftAt) / 1000) });
      setTalking(null);
      // the dial prompt itself fires focus events, so give a fresh tap a few seconds
      clearTimeout(timer);
      timer = setTimeout(load, t ? Math.max(0, 4000 - (Date.now() - t.tappedAt)) : 0);
    };
    check();
    document.addEventListener("visibilitychange", check);
    window.addEventListener("focus", check);
    return () => { clearTimeout(timer); document.removeEventListener("visibilitychange", check); window.removeEventListener("focus", check); };
  }, [load]);

  // the outcome form redirects after saving
  useEffect(() => { setNext(null); }, [path]);

  const current = pending.find((p) => p.id !== talking);
  const tap = current ? readTap() : null;
  const away = current && tap?.id === current.id ? tap.away : undefined;

  const answer = async (result: "connected" | "not_answered" | "not_dialled") => {
    if (!current) return;
    setBusy(true); setErr("");
    try {
      const res = await fetch("/api/calls", { method: "POST", headers: { "content-type": "application/json" },
        body: JSON.stringify({ action: "finish", id: current.id, result, away: away ?? null, notes, followup }) });
      const body = await res.json();
      if (!res.ok) throw new Error(body.error);
      if (readTap()?.id === current.id) writeTap(null);
      setPending((p) => p.filter((x) => x.id !== current.id));
      setNotes(""); setFollowup("");
      if (playbooks && result !== "not_dialled" && body.call_id) setNext({ leadId: current.lead_id, callId: body.call_id, connected: result === "connected" });
      else router.refresh();
    } catch (e) {
      setErr(e instanceof Error ? e.message : "Could not save. Try again.");
    }
    setBusy(false);
  };

  if (!next && !current) return null;
  return (
    <div className="fixed inset-0 z-50 grid place-items-end bg-black/60 p-4 backdrop-blur-sm sm:place-items-center" role="dialog" aria-label="What happened on the call">
      {next ? (
        <form action={(f) => { setNext(null); action(f); }} className="panel page-in max-h-[90vh] w-full max-w-xl space-y-3 overflow-y-auto p-5">
          <h2 className="display text-[17px]">What happens next?</h2>
          <input type="hidden" name="lead_id" value={next.leadId} /><input type="hidden" name="call_id" value={next.callId} />
          <input type="hidden" name="return" value={`/leads/${next.leadId}?tab=activity`} />
          <OutcomeFields codes={codes.filter((c) => c.connected === next.connected)} picks={picks} />
          <div className="flex justify-end"><button className="btn w-full sm:w-auto" type="submit">Save</button></div>
        </form>
      ) : current && (
        <div className="panel page-in max-h-[90vh] w-full max-w-md space-y-3 overflow-y-auto p-5">
          <h2 className="display text-[17px]">Did the call connect?</h2>
          <p className="text-[13px] text-mute">{current.lead?.person?.full_name ?? "Lead"}{away != null ? `. Away about ${clock(away)} (estimate)` : ""}{pending.length > 1 ? `. ${pending.length} calls waiting` : ""}</p>
          {!playbooks && (
            <>
              <textarea rows={2} className="input" placeholder="Notes (optional)" aria-label="Notes" value={notes} onChange={(e) => setNotes(e.target.value)} />
              <div><label className="label" htmlFor="ct_fu">Next follow-up (optional)</label><input id="ct_fu" type="datetime-local" className="input" value={followup} onChange={(e) => setFollowup(e.target.value)} /></div>
            </>
          )}
          {err && <p className="text-[12.5px] text-bad">{err}</p>}
          <div className="grid grid-cols-2 gap-2">
            <button type="button" className="btn" disabled={busy} onClick={() => answer("connected")}>Connected</button>
            <button type="button" className="btn-quiet" disabled={busy} onClick={() => answer("not_answered")}>Not answered</button>
            <button type="button" className="btn-ghost" disabled={busy} onClick={() => answer("not_dialled")}>I didn&apos;t call</button>
            <button type="button" className="btn-ghost" disabled={busy} onClick={() => setTalking(current.id)}>Still talking</button>
          </div>
        </div>
      )}
    </div>
  );
}
