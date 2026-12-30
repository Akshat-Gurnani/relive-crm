import { cookies } from "next/headers";
import { STEPS, TOUR_COOKIE, tourEnabled } from "@/lib/tour";
import { endTour, goToStep } from "@/app/(app)/tour/actions";

// The guide panel that follows you from page to page while the demo tour is running.
export async function TourBar() {
  if (!tourEnabled()) return null;
  const raw = (await cookies()).get(TOUR_COOKIE)?.value;
  if (raw == null) return null;
  const n = Number(raw);
  const step = STEPS[n];
  if (!step) return null;
  return (
    <aside id="demo-tour" className="fixed bottom-20 right-3 z-50 w-[min(400px,calc(100vw-1.5rem))] rounded-2xl border border-accent/40 bg-[rgb(18_18_24/.96)] shadow-2xl backdrop-blur-xl md:bottom-4 md:right-4">
      <details open className="group">
        <summary className="flex cursor-pointer list-none items-center justify-between gap-2 px-4 py-3">
          <span className="min-w-0">
            <span className="block text-[11px] font-semibold uppercase tracking-wider text-accent-2">Demo tour · {step.part} · {n + 1} of {STEPS.length}</span>
            <span className="block truncate text-[14px] font-semibold">{step.title}</span>
          </span>
          <span className="text-[12px] text-mute group-open:hidden">Show</span>
          <span className="hidden text-[12px] text-mute group-open:inline">Hide</span>
        </summary>
        <div className="max-h-[55vh] space-y-3 overflow-y-auto px-4 pb-2 text-[13px] leading-snug">
          <p className="text-[12px] text-mute">Signed in as <b className="text-ink">{step.as.who}</b></p>
          <div>
            <p className="mb-1 text-[11px] font-semibold uppercase tracking-wider text-mute">Look at</p>
            <ul className="list-disc space-y-1 pl-4">{step.look.map((l) => <li key={l}>{l}</li>)}</ul>
          </div>
          <div>
            <p className="mb-1 text-[11px] font-semibold uppercase tracking-wider text-mute">Try</p>
            <ul className="list-disc space-y-1 pl-4 text-accent-2">{step.try.map((l) => <li key={l}>{l}</li>)}</ul>
          </div>
        </div>
        <div className="flex items-center gap-2 border-t border-line/[.08] px-4 py-3">
          {n > 0 && <form action={goToStep}><input type="hidden" name="step" value={n - 1} /><button className="btn-quiet">Back</button></form>}
          <form action={goToStep}><input type="hidden" name="step" value={n} /><button className="btn-quiet" title="Go back to this step's page">Reopen</button></form>
          <form action={endTour} className="ml-auto"><button className="btn-quiet">End</button></form>
          {n < STEPS.length - 1
            ? <form action={goToStep}><input type="hidden" name="step" value={n + 1} /><button className="btn">Next</button></form>
            : <form action={endTour}><button className="btn">Finish</button></form>}
        </div>
      </details>
    </aside>
  );
}
