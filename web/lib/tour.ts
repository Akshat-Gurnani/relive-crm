// Guided demo tour of the follow-up playbooks and the new lead status. LOCAL DEMO ONLY: it switches between the
// demo logins (password demo1234), so it is switched off unless the app points at the local stand-in on 127.0.0.1.

export const tourEnabled = () => {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL ?? "";
  return url.startsWith("http://127.0.0.1") || url.startsWith("http://localhost");
};

export const DEMO_PASSWORD = "demo1234";
export const TOUR_COOKIE = "demo_tour";

type Target =
  | { path: string }
  | { situation: string; tab?: string }; // one of Priya's demo leads, found by its next-step plan

export type TourStep = {
  part: "Follow-up playbooks" | "Lead status" | "Before going live";
  as: { email: string; who: string };
  title: string;
  look: string[];
  try: string[];
  target: Target;
};

const PRIYA = { email: "priya@relive.test", who: "Priya (agent)" };
const MOHIT = { email: "manager.lko@relive.test", who: "Mohit (team leader)" };
const ADMIN = { email: "admin@relive.test", who: "Akshat (admin)" };

export const STEPS: TourStep[] = [
  // ---------------------------------------------------------------- playbooks
  {
    part: "Follow-up playbooks", as: PRIYA, title: "An agent's day starts on Today",
    target: { path: "/today" },
    look: [
      "Top: calls waiting for an outcome. The CRM will not let these slide; every call needs one.",
      "Below: her queue, in order. Each item says what to do, why, and the talking points.",
      "WhatsApp items carry a ready message filled in with the customer's name, project and her name.",
    ],
    try: ["Record an outcome on one of the waiting calls and watch it leave the list."],
  },
  {
    part: "Follow-up playbooks", as: PRIYA, title: "A brand-new lead: first call",
    target: { situation: "New lead" },
    look: [
      "The \"Next step\" panel: call now. The playbook planned it the moment the lead arrived.",
      "\"What happened on the call?\": every outcome the agent can pick, grouped.",
    ],
    try: [
      "Pick \"Not picked\" and save. The next attempt is planned automatically (a few hours later, then the next day).",
      "Watch the stage move from New to Yet To Talk by itself.",
    ],
  },
  {
    part: "Follow-up playbooks", as: PRIYA, title: "Customer wants details: the WhatsApp message is ready",
    target: { situation: "Wants details" },
    look: [
      "The next step is a WhatsApp send, with the message already written.",
      "\"Open in WhatsApp\" opens the chat with the text in place; \"Copy\" is for any other app.",
    ],
    try: ["Click \"Mark done\" after sending. The playbook plans the follow-up call for the next day."],
  },
  {
    part: "Follow-up playbooks", as: PRIYA, title: "Customer chose a call-back time",
    target: { situation: "Call back at a set time" },
    look: [
      "The next call is due at the time the customer asked for, not at a default.",
      "Because the customer chose it and it is soon, the lead counts as hot.",
      "The budget and purpose given on the call are saved on the lead.",
    ],
    try: ["Open the Activity tab to see the outcome and note that set this up."],
  },
  {
    part: "Follow-up playbooks", as: PRIYA, title: "A visit is fixed",
    target: { situation: "Visit fixed", tab: "visits" },
    look: [
      "The visit is on the calendar, with a reminder and a location-pin message the day before.",
      "After the visit, the agent records how it went here; that decides the next playbook.",
    ],
    try: ["Pick \"Liked it, family needs to see it\", add a line of feedback and save. A second-visit plan starts."],
  },
  {
    part: "Follow-up playbooks", as: MOHIT, title: "The team leader sees what slipped",
    target: { path: "/today" },
    look: [
      "Mohit gets his own calls, plus escalations: steps his agents left overdue.",
      "\"My day\" lets him open any agent's queue and see exactly where they are.",
    ],
    try: ["Pick Rohan in \"My day\", then open the bell (top left) to see the escalation alerts."],
  },
  {
    part: "Follow-up playbooks", as: ADMIN, title: "Admin: the switches and the rulebook",
    target: { path: "/admin/playbooks" },
    look: [
      "On/off switch and working hours for the playbooks.",
      "Team leader and phone number per agent (both are empty on live today; escalations and message sign-offs need them).",
      "Every playbook, step by step, with its WhatsApp template.",
    ],
    try: ["Scroll through the playbooks to check the wording of the messages before anything goes live."],
  },
  // ---------------------------------------------------------------- lead status
  {
    part: "Lead status", as: PRIYA, title: "One status line per lead",
    target: { situation: "Out of town" },
    look: [
      "Under the header: stage · next step · last outcome · fit (how many of 5 details we know) · heat · health.",
      "Temperature and priority are gone for new leads. Heat is worked out, so nobody has to set it.",
      "Older leads still show the old temperature and priority; they are not touched.",
    ],
    try: ["Compare with any older lead from the Leads list: no status line there."],
  },
  {
    part: "Lead status", as: PRIYA, title: "Qualified happens by itself",
    target: { situation: "Discussing with family" },
    look: ["This lead is in Follow-up: spoken to, but we know none of budget, property type or location."],
    try: [
      "Click Edit (top right), pick a Budget, and save.",
      "Back on the lead, the stage is now Qualified and the fit count went up. No one had to move it.",
    ],
  },
  {
    part: "Lead status", as: PRIYA, title: "Moving forward needs proof",
    target: { situation: "Interested, no date" },
    look: ["In the Stage panel (right), the note lists what each stage needs."],
    try: [
      "Pick Negotiation and click Update stage. It is refused: no unit or cost sheet noted.",
      "Type a unit (for example \"Tower B, 1204\") in the box, pick Negotiation again and save. Now it goes through, and heat turns hot.",
    ],
  },
  {
    part: "Lead status", as: PRIYA, title: "Agents cannot move a lead back",
    target: { situation: "Price objection" },
    look: ["This lead is Qualified."],
    try: ["Pick Follow-up and click Update stage. It is refused: only an admin can move a lead back."],
  },
  {
    part: "Lead status", as: ADMIN, title: "An admin can correct it",
    target: { situation: "Price objection" },
    look: ["Same lead, now as admin."],
    try: ["Pick Follow-up and click Update stage. It goes through, and the CRM keeps the admin's choice."],
  },
  {
    part: "Lead status", as: ADMIN, title: "The lead status report",
    target: { path: "/reports/status" },
    look: [
      "How far leads got: each stage and the share that made it from the stage before.",
      "Health per person: open, on track, overdue, waiting for an outcome, no next step, hot/warm/cold.",
      "What is holding leads up: open leads by their current plan.",
    ],
    try: ["The changes you made in the last few steps already show here."],
  },
  {
    part: "Lead status", as: ADMIN, title: "Switching it on",
    target: { path: "/admin/playbooks" },
    look: [
      "The checkbox \"New lead status for leads created from now on\" sits with the playbook switches.",
      "Switching it on stamps the date; only leads created after that join the new status.",
    ],
    try: ["Leave it as it is for the demo."],
  },
  // ---------------------------------------------------------------- honest gaps
  {
    part: "Before going live", as: ADMIN, title: "What is not done yet",
    target: { path: "/tour" },
    look: [
      "Phone app: no outcome form or status line yet, and agents on the phone cannot record the unit, so they cannot move a lead to Negotiation from there.",
      "Live data: no agent has a team leader or a phone number, so escalations and message sign-offs would not work.",
      "Messages open WhatsApp on the agent's phone; nothing is sent automatically until the WhatsApp Business API is set up.",
      "Not built: Google Sheets columns, dashboard funnels, the calls-discipline and lost-reason reports, hiding priority on the new-lead form.",
    ],
    try: ["Tell me what felt impractical in the steps above; that is what to fix before anything goes to live."],
  },
];

export const PIN_COOKIE = "demo_tour_leads";

// Finds the page for a step. Demo leads are found once by their follow-up situation and then pinned (kept in a
// cookie), because trying a step can change a lead's situation and the tour must still find the same lead after.
export const resolveHref = async (
  sb: { from: (t: string) => any }, // eslint-disable-line @typescript-eslint/no-explicit-any
  t: Target,
  pins: Record<string, string>,
): Promise<{ href: string; pins: Record<string, string> }> => {
  if ("path" in t) return { href: t.path, pins };
  const tab = t.tab ? `?tab=${t.tab}` : "";
  if (pins[t.situation]) return { href: `/leads/${pins[t.situation]}${tab}`, pins };
  const { data, error } = await sb.from("lead_status").select("lead_id").eq("status_v2", true).eq("situation", t.situation).limit(1).maybeSingle();
  if (error) return { href: "/tour?missing=db", pins };            // no lead_status view: database from before this update
  if (!data) return { href: `/tour?missing=${encodeURIComponent(t.situation)}`, pins };
  return { href: `/leads/${data.lead_id}${tab}`, pins: { ...pins, [t.situation]: data.lead_id } };
};
