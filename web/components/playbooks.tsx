"use client";
import { useEffect, useState } from "react";
import { useFormStatus } from "react-dom";
import type { OutcomeCode } from "@/lib/playbooks";

// What happened on a call: one tap on an outcome, a date where the outcome needs one, optional remark and qualification.
type Picks = { budget?: string[]; property_type?: string[]; location?: string[]; purpose?: string[]; timeline?: string[] };

const GROUPS: { title: string; test: (c: OutcomeCode) => boolean }[] = [
  { title: "Didn't connect", test: (c) => c.kind === "call" && !c.connected },
  { title: "Spoke to them", test: (c) => c.kind === "call" && c.connected && !c.closes },
  { title: "Close the lead", test: (c) => c.kind === "call" && c.connected && c.closes },
];
const HINT: Record<string, string> = {
  VISIT_FIXED: "When is the visit?", CALL_AT: "When should you call back?", AWAY_UNTIL: "When are they back? (optional)",
  FINANCE: "When do they expect it? (optional)", EVENT_YES: "When is the event?", V_RESCHED: "New date and time",
};

function Submit({ children }: { children: React.ReactNode }) {
  const { pending } = useFormStatus();
  return <button className="btn w-full sm:w-auto" type="submit" disabled={pending} aria-busy={pending}>{pending ? "Saving…" : children}</button>;
}

export function OutcomeFields({ codes, picks, defaultCode, compact, values }: {
  codes: OutcomeCode[]; picks?: Picks; defaultCode?: string | null; compact?: boolean;
  values?: { budget_band?: string | null; property_type?: string | null; location_pref?: string | null; purpose?: string | null; timeline?: string | null };
}) {
  const [code, setCode] = useState<string>(defaultCode ?? "");
  const sel = codes.find((c) => c.code === code);
  const missingQual = values && (!values.budget_band || !values.property_type || !values.location_pref || !values.purpose || !values.timeline);
  return (
    <div className="space-y-3">
      {GROUPS.map((g) => {
        const list = codes.filter(g.test);
        if (!list.length) return null;
        return (
          <fieldset key={g.title}>
            <legend className="label mb-1.5">{g.title}</legend>
            <div className="flex flex-wrap gap-1.5">
              {list.map((c) => (
                <label key={c.code} className={`chip cursor-pointer has-[:checked]:border-accent/70 has-[:checked]:bg-accent/20 has-[:checked]:text-ink ${c.closes ? "border-bad/25" : ""}`}>
                  <input type="radio" name="code" value={c.code} className="sr-only" required checked={code === c.code} onChange={() => setCode(c.code)} />{c.label}
                </label>
              ))}
            </div>
          </fieldset>
        );
      })}
      {sel?.needs && (
        <div className="max-w-xs">
          <label className="label" htmlFor={`chosen_${compact ? "c" : "f"}`}>{HINT[sel.code] ?? "Date"}</label>
          {sel.needs === "datetime"
            ? <input id={`chosen_${compact ? "c" : "f"}`} name="chosen_at" type="datetime-local" className="input" required={sel.needs_required} />
            : <input id={`chosen_${compact ? "c" : "f"}`} name="chosen_date" type="date" className="input" required={sel.needs_required} />}
        </div>
      )}
      {sel?.closes && <p className="text-[12.5px] text-warn">This ends the follow-ups. You will be asked to mark the lead lost with the reason &ldquo;{sel.lost_reason}&rdquo;.</p>}
      {!compact && <textarea name="notes" rows={2} className="input" placeholder="What did they say? (optional, kept as a note)" aria-label="Remark" />}
      {!compact && picks && sel?.connected && (
        <details open={!!missingQual} className="rounded-lg border border-line/10 bg-white/[.02] p-3">
          <summary className="cursor-pointer text-[12.5px] font-semibold">{missingQual ? "Qualification (fill what you learned)" : "Qualification"}</summary>
          <div className="mt-2 grid gap-2 sm:grid-cols-5">
            <Pick name="budget_band" label="Budget" options={picks.budget} value={values?.budget_band} />
            <Pick name="property_type" label="Property type" options={picks.property_type} value={values?.property_type} />
            <Pick name="location_pref" label="Location" options={picks.location} value={values?.location_pref} />
            <Pick name="purpose" label="Purpose" options={picks.purpose} value={values?.purpose} />
            <Pick name="timeline" label="Timeline" options={picks.timeline} value={values?.timeline} />
          </div>
        </details>
      )}
    </div>
  );
}
function Pick({ name, label, options, value }: { name: string; label: string; options?: string[]; value?: string | null }) {
  return (
    <div><label className="label" htmlFor={`q_${name}`}>{label}</label>
      <select id={`q_${name}`} name={name} className="input" defaultValue={value ?? ""}>
        <option value="">{value ? value : "–"}</option>{(options ?? []).filter((o) => o !== value).map((o) => <option key={o}>{o}</option>)}
      </select></div>
  );
}

export function OutcomeForm({ action, leadId, codes, picks, ret, callId, defaultCode, values, submitLabel = "Save outcome" }: {
  action: (f: FormData) => void; leadId: string; codes: OutcomeCode[]; picks?: Picks; ret: string; callId?: string | null; defaultCode?: string | null;
  values?: Parameters<typeof OutcomeFields>[0]["values"]; submitLabel?: string;
}) {
  return (
    <form action={action} className="space-y-3">
      <input type="hidden" name="lead_id" value={leadId} /><input type="hidden" name="return" value={ret} />
      {callId && <input type="hidden" name="call_id" value={callId} />}
      <OutcomeFields codes={codes} picks={picks} defaultCode={defaultCode} values={values} />
      <div className="flex justify-end"><Submit>{submitLabel}</Submit></div>
    </form>
  );
}

// Compact one-line version for the "calls waiting for an outcome" list.
export function QuickOutcome({ action, leadId, callId, codes, ret, defaultCode }: { action: (f: FormData) => void; leadId: string; callId: string; codes: OutcomeCode[]; ret: string; defaultCode?: string | null }) {
  const [open, setOpen] = useState(false);
  if (!open) return <button type="button" className="btn-quiet h-8" onClick={() => setOpen(true)}>Record outcome</button>;
  return (
    <form action={action} className="mt-2 w-full space-y-2 rounded-lg border border-line/10 bg-white/[.02] p-3">
      <input type="hidden" name="lead_id" value={leadId} /><input type="hidden" name="call_id" value={callId} /><input type="hidden" name="return" value={ret} />
      <OutcomeFields codes={codes} defaultCode={defaultCode} compact />
      <div className="flex justify-end gap-2"><button type="button" className="btn-ghost h-8" onClick={() => setOpen(false)}>Close</button><Submit>Save</Submit></div>
    </form>
  );
}

// The prepared WhatsApp message for a step: open the chat with it typed in, or copy it.
export function WhatsAppMessage({ text, phone, template }: { text: string; phone: string; template?: string }) {
  const [copied, setCopied] = useState(false);
  const parts = text.split(/(\[[^\]]+\])/);
  return (
    <div className="space-y-1.5">
      <div className="max-w-xl whitespace-pre-wrap rounded-2xl rounded-bl-md bg-[#1f4a33] px-3.5 py-2.5 text-[13.5px] leading-relaxed text-[#e6f5ea]">
        {parts.map((p, i) => /^\[.*\]$/.test(p) ? <span key={i} className="rounded bg-white/15 px-1 italic">{p}</span> : <span key={i}>{p}</span>)}
      </div>
      <div className="flex flex-wrap items-center gap-2 text-[12px] text-mute">
        <a className="btn h-8 px-3 text-[12.5px]" href={`https://wa.me/${phone.replace("+", "")}?text=${encodeURIComponent(text)}`} target="_blank" rel="noreferrer">
          <img src="/emoji/chat.svg" alt="" width={13} height={13} />Open in WhatsApp
        </a>
        <button type="button" className="btn-quiet h-8 px-3 text-[12.5px]" onClick={async () => { try { await navigator.clipboard.writeText(text); setCopied(true); setTimeout(() => setCopied(false), 1500); } catch {} }}>{copied ? "Copied" : "Copy"}</button>
        {template && <span>Template: {template}. Attach or fill in the parts in brackets before sending.</span>}
      </div>
    </div>
  );
}
