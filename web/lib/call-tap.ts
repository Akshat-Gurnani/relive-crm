// The browser side of tap-to-record. The server holds the record; this only remembers when the agent left and came back.
export type Tap = { id: string; leadId: string; phone: string; tappedAt: number; leftAt?: number; away?: number; sent?: boolean };

const KEY = "rl-call";
export const readTap = (): Tap | null => { try { return JSON.parse(localStorage.getItem(KEY) ?? "null"); } catch { return null; } };
export const writeTap = (t: Tap | null) => { try { if (t) localStorage.setItem(KEY, JSON.stringify(t)); else localStorage.removeItem(KEY); } catch {} };

function platform() {
  const ua = navigator.userAgent;
  if (/iPhone|iPad|iPod/.test(ua)) return "ios";
  return /Android/.test(ua) ? "android_web" : "desktop";
}

export async function sendTap(t: Tap) {
  try {
    const res = await fetch("/api/calls", { method: "POST", keepalive: true, headers: { "content-type": "application/json" },
      body: JSON.stringify({ action: "start", id: t.id, leadId: t.leadId, platform: platform(), tappedAt: new Date(t.tappedAt).toISOString() }) });
    const now = readTap();
    if (res.ok && now?.id === t.id) writeTap({ ...now, sent: true });
  } catch { /* no signal: sent again when the agent comes back */ }
}

export function recordTap(leadId: string, phone: string) {
  const t: Tap = { id: crypto.randomUUID(), leadId, phone, tappedAt: Date.now() };
  writeTap(t);
  void sendTap(t);
}
