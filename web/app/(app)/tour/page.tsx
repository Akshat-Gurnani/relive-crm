import { redirect } from "next/navigation";
import { getStaff } from "@/lib/session";
import { STEPS, tourEnabled } from "@/lib/tour";
import { Notice, Page, PageHeader } from "@/components/ui";
import { goToStep, startTour } from "./actions";

export const dynamic = "force-dynamic";

export default async function TourPage({ searchParams }: { searchParams: Promise<{ missing?: string }> }) {
  if (!tourEnabled()) redirect("/");
  await getStaff();
  const { missing } = await searchParams;
  const parts = [...new Set(STEPS.map((s) => s.part))];
  return (
    <>
      <PageHeader crumbs={[{ label: "Demo tour" }]}>
        <form action={startTour}><button className="btn">Start the tour</button></form>
      </PageHeader>
      <Page>
        {missing === "db" && <Notice tone="warn">Your local database is from before this update, so the new lead status is not in it. Stop the CRM (Ctrl+C in Terminal), run <code>./local/start.sh --reset</code>, then start the tour again from the login page.</Notice>}
        {missing && missing !== "db" && <Notice tone="warn">No demo lead in the &quot;{missing}&quot; situation was found. This happens when the demo data is older than this update or was changed while trying things. Stop the CRM, run <code>./local/start.sh --reset</code>, and start the tour again from the login page.</Notice>}
        <section className="panel p-5 text-[13.5px] leading-relaxed">
          <p>This walks you through everything built in this change, on the real screens. Each step signs you in as the right person (agent, team leader or admin) and opens the right page. A guide panel in the bottom right says what to look at and what to try. Use <b>Next</b> and <b>Back</b> on the panel, or jump to any step below.</p>
          <p className="mt-2 text-mute">This is local demo data. Trying things changes it; reload the demo to start clean. The tour only exists on this local copy.</p>
        </section>
        {parts.map((part) => (
          <section key={part} className="panel">
            <div className="panel-head"><h2 className="panel-title">{part}</h2></div>
            <ol className="divide-y divide-line/[.06]">
              {STEPS.map((s, i) => s.part !== part ? null : (
                <li key={i} className="flex items-start gap-4 px-5 py-3.5">
                  <span className="figure mt-0.5 w-6 text-right text-mute">{i + 1}</span>
                  <div className="min-w-0 flex-1">
                    <p className="font-medium">{s.title}</p>
                    <p className="mt-0.5 text-[12.5px] text-mute">As {s.as.who} · {s.try[0]}</p>
                  </div>
                  <form action={goToStep}><input type="hidden" name="step" value={i} /><button className="btn-quiet whitespace-nowrap">Open step</button></form>
                </li>
              ))}
            </ol>
          </section>
        ))}
      </Page>
    </>
  );
}
