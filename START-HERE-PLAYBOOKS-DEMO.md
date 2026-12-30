# Follow-up playbooks: run the CRM on your Mac

This folder is a copy of the Relive CRM with the follow-up playbooks added (migration 0027 and the new screens). It runs only on your computer, against a private local database with made-up demo data. Nothing here touches the live CRM, Supabase or GitHub.

## Start it

1. Open the Terminal app.
2. If you have never run the local CRM before, install the two programs it needs (once):
   ```
   brew install node postgresql@16
   ```
3. Go to this folder and start it with a fresh database:
   ```
   cd ~/Documents/"CRM Re-Design"/relive-crm-playbooks-demo
   sh local/start.sh --reset
   ```
   The first start installs packages and takes a few minutes. The browser opens http://localhost:3000 when it is ready.
4. Press Ctrl-C in the Terminal to stop it. Run `sh local/start.sh --reset` again any time to start over with fresh demo data, timed for that moment.

## Easiest: the demo tour

On the login page click **Start the demo tour**. It walks through all 15 steps on the real screens, signs you in as the right person for each step (agent, team leader, admin), and shows a guide panel at the bottom right with what to look at and what to try. Use Next and Back on the panel, or open **Demo tour** in the menu to jump to any step.

Trying things changes the demo data. To start clean again, stop the CRM and run `./local/start.sh --reset`.

## Log in (password for all: demo1234)

| Login | Who | What to look at |
|---|---|---|
| priya@relive.test | Agent | **Today** (first item in the menu): two calls waiting for an outcome, then her queue with talking points and WhatsApp messages. Open any lead: "Next step" and "What happened on the call?". |
| manager.lko@relive.test | Team leader (Mohit) | **Today**: his team-leader call. Pick an agent in "My day" to see their queue. The bell has the escalations. |
| admin@relive.test | Admin | **Admin → Follow-up playbooks**: the on/off switch, working hours, team leaders, and every playbook with its messages. |

## Things to try as Priya

- **Calls waiting for an outcome:** press "Record outcome" on one. The one that did not connect already has "Not picked" picked.
- **Open Tanvi Mehrotra** (a new lead), choose "Call back at a set time", pick a time tomorrow, fill in a qualification answer and save. The green message at the top shows the next step the CRM planned.
- **Open the lead with the site visit later today** (Today, "Send the location pin" → Open lead → Meetings & visits). Record "Liked it, family needs to see it" with a line of feedback, and see the thank-you message appear as the next step.
- **Press Call on a lead.** When you come back to the browser tab, the "What happened on the call?" window asks for the outcome and has no Skip button.
- **Mark done** on a WhatsApp or send-kit step, and the next step appears.
- **Open in WhatsApp** opens WhatsApp Web with the message typed in. The demo numbers are fake, so don't send.

## What is new in this copy

- `supabase/migrations/0027_followup_playbooks.sql`: outcome codes, playbooks, steps, WhatsApp templates and the engine.
- `web/app/(app)/today/`: the Today screen.
- On the lead page: the "Next step" card, the outcome picker, visit outcomes and the after-call window.
- `web/app/(app)/admin/playbooks/`: the admin page.
- `local/seed_playbooks_demo.sql`: demo plans and alerts.
- A fix to `local/setup-db.mjs` (the local storage stand-in was missing two columns, so the local stack had stopped working at migration 0026).

## New lead status (added 17 Nov)

Switched on in this demo. Priya's 10 demo leads use it; every other lead keeps the old stages.

- **Open any of Priya's leads** (e.g. from Today): the **Status** line under the header shows stage · next step · last outcome · fit x/5 · heat · health. Temperature and priority are hidden: heat is worked out for you.
- **Try the stage rules as Priya:** pick Negotiation without filling "Unit shortlisted" and you get an error. Try moving a Qualified lead back to Follow-up and you get "Only an admin can move a lead back".
- **Fill budget, property type or location** on a Follow-up lead and it moves to Qualified by itself.
- **As admin:** Reports → "Lead status report →" (how far leads got, health per person, what is holding leads up). Admin → Follow-up playbooks has the on/off switch for the new status.
