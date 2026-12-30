import { useEffect, useState } from "react";
import { Alert, BackHandler, KeyboardAvoidingView, Platform, ScrollView, View } from "react-native";
import { router } from "expo-router";
import * as Haptics from "expo-haptics";
import { Button, Card, Chip, Field, Screen, T, s } from "./ui";
import { When } from "./when";
import { sb } from "../lib/supabase";
import { refs } from "../lib/data";
import { lastCallTo, syncCalls } from "../lib/callsync";
import { finishTap } from "../lib/pending-call";
import { outcomeCodes, type OutcomeCode, type OutcomeResult } from "../lib/playbooks";
import { dateTime, mmss } from "../lib/format";
import { C } from "../lib/theme";

const QUAL = [["budget_band", "budget", "Budget"], ["property_type", "property_type", "Property type"], ["location_pref", "location", "Location"], ["purpose", "purpose", "Purpose"], ["timeline", "timeline", "Timeline"]] as const;

export type OutcomeParams = { leadId: string; phone: string; name: string; at?: string; manual?: string; callId?: string; suggested?: string; attempt?: string };

// The after-call screen when playbooks are on: one outcome per call, no skip. Saving plans the next step.
export function OutcomeLog({ p }: { p: OutcomeParams }) {
  const [codes, setCodes] = useState<OutcomeCode[]>([]);
  const [picks, setPicks] = useState<Record<string, string[]>>({});
  const [code, setCode] = useState(p.suggested ?? "");
  const [chosen, setChosen] = useState<Date | null>(null);
  const [qual, setQual] = useState<Record<string, string>>({});
  const [secs, setSecs] = useState(p.at ? String(Math.max(0, Math.round((Date.now() - Number(p.at)) / 1000) - 5)) : "");
  const [fromPhone, setFromPhone] = useState(false);
  const [notes, setNotes] = useState("");
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState("");
  const [logged, setLogged] = useState<string | null>(p.callId ?? null);

  const load = () => {
    setErr("");
    outcomeCodes("call").then(setCodes).catch((e) => setErr(e.message));
    refs().then((r) => setPicks(r.picklists)).catch(() => {});
  };
  useEffect(() => {
    load();
    if (p.at) lastCallTo(p.phone, Number(p.at)).then((c) => {
      if (!c) return;
      setFromPhone(true); setSecs(String(c.duration));
      if (c.duration === 0) setCode((x) => x || "NP");
    }).catch(() => {});
    // the back button does not skip it either; it only leaves if the codes never loaded
    const sub = BackHandler.addEventListener("hardwareBackPress", () => true);
    return () => sub.remove();
  }, [p.at, p.phone]);

  const sel = codes.find((c) => c.code === code);
  const ready = !!sel && (!sel.needs_required || !!chosen);

  const save = async () => {
    if (!sel) return;
    setBusy(true); setErr("");
    const c = await sb();
    let callId = logged;
    if (!callId && fromPhone) await syncCalls({ recordings: false }).catch(() => {});
    else if (!callId && p.attempt) {
      try { callId = (await finishTap(p.attempt, sel.connected ? "connected" : "not_answered")).call_id; }
      catch (e) { setErr((e as Error).message); setBusy(false); return; }
      setLogged(callId);
    } else if (!callId) {
      // iPhone or by hand: there is no phone record, so log the call first
      const d = Number(secs) || 0;
      const { data, error } = await c.rpc("log_call", { p: { lead_id: p.leadId, phone: p.phone, direction: "outgoing", duration_seconds: d, provider: Platform.OS === "ios" ? "ios" : "manual", status: d > 0 && sel.connected ? "connected" : "not_connected" } });
      if (error) { setErr(error.message); setBusy(false); return; }
      callId = (data as { call_id?: string } | null)?.call_id ?? null;
      setLogged(callId); // a retry must not log the call twice
    }
    let at = chosen;
    if (at && sel.needs === "date") { at = new Date(at); at.setHours(11, 0, 0, 0); }
    const { data, error } = await c.rpc("record_outcome", { p: { lead_id: p.leadId, code: sel.code, call_id: callId, notes: notes.trim() || null, chosen_at: sel.needs && at ? at.toISOString() : null, ...(sel.connected ? qual : {}) } });
    setBusy(false);
    if (error) { setErr(error.message); return; }
    Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success);
    const r = data as OutcomeResult;
    router.back();
    if (r.suggest_lost) Alert.alert("Saved", `No more follow-ups. Open the lead and mark it Lost: ${r.suggest_lost}.`);
    else if (r.next_task) Alert.alert("Saved", `Next: ${r.next_task.title}${r.next_task.due_at ? `, ${dateTime(r.next_task.due_at)}` : ""}`);
  };

  const groups: [string, OutcomeCode[]][] = [
    ["Didn't connect", codes.filter((c) => !c.connected)],
    ["Spoke to them", codes.filter((c) => c.connected && !c.closes)],
    ["Close the lead", codes.filter((c) => c.connected && c.closes)],
  ];
  return (
    <Screen edges={["top", "bottom"]}>
      <KeyboardAvoidingView behavior={Platform.OS === "ios" ? "padding" : undefined} style={{ flex: 1 }}>
        <ScrollView contentContainerStyle={{ padding: 20, gap: 16 }} keyboardShouldPersistTaps="handled">
          <T v="eyebrow">What happened on the call?</T>
          <T v="h1">{p.name}</T>
          {fromPhone ? <T v="small" style={{ color: C.won }}>Read from your phone: {mmss(Number(secs))} talk time.</T> : null}
          {groups.map(([title, list]) => list.length ? (
            <Card key={title} style={{ gap: 10 }}>
              <T v="small">{title}</T>
              <View style={[s.row, { flexWrap: "wrap", gap: 8 }]}>{list.map((c) => <Chip key={c.code} label={c.label} active={code === c.code} onPress={() => { setCode(c.code); setChosen(null); }} />)}</View>
            </Card>
          ) : null)}
          {sel?.needs ? <Card><When value={chosen} onChange={setChosen} withTime={sel.needs === "datetime"} label={sel.needs_required ? "When? (required)" : "When? (optional)"} /></Card> : null}
          {!fromPhone && !p.callId && !p.attempt ? <Field label="Talk time (seconds)" value={secs} onChangeText={setSecs} keyboardType="number-pad" /> : null}
          <Field label="What did they say?" value={notes} onChangeText={setNotes} multiline placeholder="Budget, timing, objections…" />
          {sel?.connected ? QUAL.map(([field, list, label]) => picks[list]?.length ? (
            <Card key={field} style={{ gap: 10 }}>
              <T v="small">{label}</T>
              <View style={[s.row, { flexWrap: "wrap", gap: 8 }]}>{picks[list].map((o) => <Chip key={o} label={o} active={qual[field] === o} onPress={() => setQual((q) => ({ ...q, [field]: q[field] === o ? "" : o }))} />)}</View>
            </Card>
          ) : null) : null}
          {err ? <T v="small" style={{ color: C.bad }}>{err}</T> : null}
          {!codes.length && err ? <><Button title="Try again" kind="quiet" onPress={load} /><Button title="Close" kind="ghost" onPress={() => router.back()} /></> : null}
          <Button title="Save" onPress={save} loading={busy} disabled={!ready} />
          {p.attempt && !fromPhone ? <Button title="I didn't make this call" kind="ghost" onPress={() => finishTap(p.attempt!, "not_dialled").then(() => router.back()).catch((e) => setErr(e.message))} /> : null}
        </ScrollView>
      </KeyboardAvoidingView>
    </Screen>
  );
}
