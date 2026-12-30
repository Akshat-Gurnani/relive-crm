"use client";
import { recordTap } from "@/lib/call-tap";
import { useEffect, useRef, useState } from "react";
import { useFormStatus } from "react-dom";

// Ticks or clears every row checkbox (name="ids") inside the same form.
export function SelectAll() {
  return (
    <input
      type="checkbox" aria-label="Select all on this page" className="h-4 w-4 accent-[rgb(var(--accent))]"
      onChange={(e) => {
        const form = e.currentTarget.form;
        form?.querySelectorAll<HTMLInputElement>('input[name="ids"]').forEach((c) => { c.checked = e.currentTarget.checked; });
        form?.dispatchEvent(new Event("change", { bubbles: true }));
      }}
    />
  );
}

// Shows how many rows are ticked and reveals the bulk bar only when something is selected.
export function BulkBar({ children }: { children: React.ReactNode }) {
  const ref = useRef<HTMLDivElement>(null);
  const [n, setN] = useState(0);
  useEffect(() => {
    const form = ref.current?.closest("form");
    if (!form) return;
    const update = () => setN(form.querySelectorAll('input[name="ids"]:checked').length);
    form.addEventListener("change", update);
    return () => form.removeEventListener("change", update);
  }, []);
  return (
    <div ref={ref} className={`sticky top-16 z-[5] transition-all duration-300 ${n ? "translate-y-0 opacity-100" : "pointer-events-none h-0 -translate-y-2 overflow-hidden opacity-0"}`}>
      <div className="panel flex flex-wrap items-center gap-2 px-4 py-3">
        <span className="mr-2 text-[13px] font-semibold"><span className="text-accent-2">{n}</span> selected</span>
        {children}
      </div>
    </div>
  );
}

// Asks before a destructive submit, without a browser dialog: first click arms, second click submits.
export function ConfirmButton({ children, className = "btn-quiet", name, value }: { children: React.ReactNode; className?: string; name?: string; value?: string }) {
  const [armed, setArmed] = useState(false);
  return armed
    ? <button type="submit" name={name} value={value} className={`${className} !border-bad/60 !text-bad`}>Click again to confirm</button>
    : <button type="button" className={className} onClick={() => { setArmed(true); setTimeout(() => setArmed(false), 4000); }}>{children}</button>;
}

export function CallButton({ leadId, phone, className = "btn-quiet", label = "Call" }: { leadId: string; phone: string; className?: string; label?: string }) {
  return (
    <a href={`tel:${phone}`} className={className} onClick={() => recordTap(leadId, phone)}>
      <img src="/emoji/call.svg" alt="" width={14} height={14} />{label}
    </a>
  );
}

// A submit button that shows it is working (AI answers and key tests can take up to a minute).
export function PendingButton({ children, pending, className = "btn", disabled }: { children: React.ReactNode; pending: string; className?: string; disabled?: boolean }) {
  const { pending: busy } = useFormStatus();
  return (
    <button className={className} type="submit" disabled={disabled || busy} aria-busy={busy}>
      {busy ? <span className="inline-flex items-center gap-2"><span className="h-3 w-3 animate-spin rounded-full border-2 border-white/30 border-t-white" />{pending}</span> : children}
    </button>
  );
}
