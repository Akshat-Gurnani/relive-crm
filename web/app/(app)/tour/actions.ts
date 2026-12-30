"use server";

import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";
import { DEMO_PASSWORD, PIN_COOKIE, STEPS, TOUR_COOKIE, resolveHref, tourEnabled } from "@/lib/tour";

// Opens step n: signs in as the step's demo user if needed, remembers the step, and goes to its page.
async function open(n: number) {
  if (!tourEnabled()) redirect("/");
  const step = STEPS[n];
  if (!step) return endTour();
  const sb = await createClient();
  const { data: { user } } = await sb.auth.getUser();
  if (user?.email !== step.as.email) {
    const { error } = await sb.auth.signInWithPassword({ email: step.as.email, password: DEMO_PASSWORD });
    if (error) redirect(`/login?error=invalid`);
  }
  const jar = await cookies();
  let pins: Record<string, string> = {};
  try { pins = JSON.parse(jar.get(PIN_COOKIE)?.value ?? "{}"); } catch { pins = {}; }
  const r = await resolveHref(sb, step.target, pins);
  jar.set(TOUR_COOKIE, String(n), { path: "/", sameSite: "lax", httpOnly: true });
  jar.set(PIN_COOKIE, JSON.stringify(r.pins), { path: "/", sameSite: "lax", httpOnly: true });
  redirect(r.href);
}

export async function goToStep(formData: FormData) {
  await open(Number(formData.get("step") ?? 0));
}

export async function endTour() {
  (await cookies()).delete(TOUR_COOKIE);
  (await cookies()).delete(PIN_COOKIE);
  redirect("/tour");
}

// From the login page: start the tour without typing a password.
export async function startTour() {
  (await cookies()).delete(PIN_COOKIE);
  await open(0);
}
