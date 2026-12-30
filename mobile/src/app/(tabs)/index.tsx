import { useCallback, useState } from "react";
import { Alert, Linking, RefreshControl, ScrollView, View } from "react-native";
import { router, useFocusEffect } from "expo-router";
import { Button, Card, Empty, Screen, T, s } from "../../components/ui";
import { LeadItem } from "../../components/lead-row";
import { myQueue, type LeadRow } from "../../lib/data";
import { useSession, canWork } from "../../lib/session";
import { playbookDay, playbooksEnabled, taskMessage, type QueueItem } from "../../lib/playbooks";
import { sb } from "../../lib/supabase";
import { callLead } from "../../lib/pending-call";
import { dateTime, waLink } from "../../lib/format";
import { C } from "../../lib/theme";

type Q = Awaited<ReturnType<typeof myQueue>>;

export default function Today() {
  const { profile } = useSession();
  const [q, setQ] = useState<Q | null>(null);
  const [loading, setLoading] = useState(false);
  const [day, setDay] = useState<Awaited<ReturnType<typeof playbookDay>> | null>(null);
  const [err, setErr] = useState("");
  const load = useCallback(async () => {
    if (!profile || !canWork(profile)) return;
    setLoading(true);
    setErr("");
    try {
      setQ(await myQueue(profile.id));
      setDay((await playbooksEnabled()) ? await playbookDay() : null);
    } catch (e) { setErr((e as Error).message ?? "Could not load your day"); } finally { setLoading(false); }
  }, [profile]);
  useFocusEffect(useCallback(() => { load(); }, [load]));
  const first = profile?.full_name.split(" ")[0] ?? "";
  const hour = Number(new Intl.DateTimeFormat("en-IN", { timeZone: "Asia/Kolkata", hour: "numeric", hour12: false }).format(new Date()));

  if (profile && !canWork(profile)) return <Screen><View style={{ padding: 24 }}><T v="h1">Hello {first}</T><T v="mute">Reports are on the web dashboard. Use this app for attendance.</T></View></Screen>;

  const phoneOf = async (leadId: string) => {
    const { data } = await (await sb()).from("leads").select("person:people(full_name,phone_e164)").eq("id", leadId).maybeSingle();
    return (data as unknown as { person: { full_name: string | null; phone_e164: string } } | null)?.person;
  };
  const call = async (t: QueueItem) => {
    const person = t.lead_id ? await phoneOf(t.lead_id) : null;
    if (person) await callLead({ leadId: t.lead_id!, phone: person.phone_e164, name: person.full_name || person.phone_e164 });
  };
  const whatsapp = async (t: QueueItem) => {
    const msg = await taskMessage(t.task_id);
    if (msg) await Linking.openURL(waLink(msg.phone, msg.text));
    else Alert.alert("No message", "This step has no prepared message.");
  };
  const done = async (t: QueueItem) => {
    const { error } = await (await sb()).from("tasks").update({ status: "done" }).eq("id", t.task_id);
    if (error) Alert.alert("Not saved", error.message); else load();
  };

  const groups: [string, LeadRow[], "created" | "followup", string][] = q ? [
    ["Call these first", q.fresh, "created", C.bad], ["Overdue", q.overdue, "followup", C.bad], ["Due today", q.today, "followup", C.accent2], ["Coming up", q.later, "followup", C.mute],
  ] : [];
  return (
    <Screen>
      <ScrollView contentContainerStyle={{ paddingBottom: 110 }} refreshControl={<RefreshControl refreshing={loading} onRefresh={load} tintColor={C.accent} />}>
        <View style={{ padding: 20, gap: 4 }}>
          <T v="eyebrow">{hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening"}</T>
          <T v="h1">{first}, here is your day</T>
        </View>
        <View style={[s.row, { paddingHorizontal: 16, gap: 10 }]}>
          {[["New", q?.fresh.length ?? 0, C.bad], ["Overdue", q?.overdue.length ?? 0, C.bad], ["Today", q?.today.length ?? 0, C.accent2]].map(([l, n, col]) => (
            <Card key={l as string} style={{ flex: 1, paddingVertical: 14 }}>
              <T v="small">{l as string}</T>
              <T v="num" style={{ color: (n as number) ? (col as string) : C.faint }}>{String(n)}</T>
            </Card>
          ))}
        </View>
        <View style={{ padding: 16 }}><Button title="Add a lead" icon="＋" kind="quiet" onPress={() => router.push("/new-lead")} /></View>
        {err ? <T v="small" style={{ color: C.bad, paddingHorizontal: 20, paddingBottom: 10 }}>{err}</T> : null}
        {day?.pending.length ? (
          <View style={{ paddingHorizontal: 16, marginBottom: 14, gap: 8 }}>
            <T v="eyebrow" style={{ color: C.bad }}>Calls waiting for an outcome</T>
            {day.pending.map((c) => (
              <Card key={c.call_id} style={{ gap: 8 }}>
                <T>{c.lead_label}</T>
                <T v="small">{dateTime(c.started_at)}</T>
                <Button title="Record outcome" kind="quiet" onPress={async () => {
                  const person = await phoneOf(c.lead_id);
                  router.push({ pathname: "/log-call", params: { leadId: c.lead_id, phone: person?.phone_e164 ?? "", name: c.lead_label, callId: c.call_id, suggested: c.suggested_code ?? "" } });
                }} />
              </Card>
            ))}
          </View>
        ) : null}
        {day ? (
          <View style={{ paddingHorizontal: 16, marginBottom: 14, gap: 8 }}>
            <T v="eyebrow">Your next steps · {day.queue.length}</T>
            {day.queue.length === 0 ? <Card><Empty text="Nothing due today." /></Card> : day.queue.map((t) => (
              <Card key={t.task_id} style={{ gap: 8 }}>
                <T>{t.title}</T>
                <T v="small">{t.lead_label}{t.due_at ? ` · ${dateTime(t.due_at)}` : ""}</T>
                {t.talking_points ? <T v="small">{t.talking_points}</T> : null}
                {t.lead_id ? (
                  <View style={[s.row, { gap: 8 }]}>
                    <Button title="Call" onPress={() => call(t)} style={{ flex: 1, height: 38 }} />
                    <Button title="WhatsApp" kind="quiet" onPress={() => whatsapp(t)} style={{ flex: 1, height: 38 }} />
                    <Button title="Open" kind="quiet" onPress={() => router.push({ pathname: "/lead/[id]", params: { id: t.lead_id! } })} style={{ flex: 1, height: 38 }} />
                  </View>
                ) : null}
                {t.action && t.action !== "call" && t.action !== "log_visit" ? <Button title="Mark done" kind="ghost" onPress={() => done(t)} style={{ height: 34 }} /> : null}
              </Card>
            ))}
          </View>
        ) : null}
        {!day && q && groups.map(([title, rows, when, col]) => (
          <View key={title} style={{ marginBottom: 14 }}>
            <View style={[s.row, { paddingHorizontal: 20, marginBottom: 4, justifyContent: "space-between" }]}>
              <T v="eyebrow" style={{ color: rows.length ? col : C.faint }}>{title}</T>
              <T v="small">{rows.length}</T>
            </View>
            <Card style={{ marginHorizontal: 16, padding: 0, overflow: "hidden" }}>
              {rows.length === 0 ? <Empty text={title === "Call these first" ? "Nothing waiting for a first call." : "Nothing here."} /> :
                rows.map((l, i) => <View key={l.id}>{i > 0 && <View style={s.sep} />}<LeadItem l={l} when={when} /></View>)}
            </Card>
          </View>
        ))}
      </ScrollView>
    </Screen>
  );
}
