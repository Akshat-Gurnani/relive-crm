import { useCallback, useState } from "react";
import { View } from "react-native";
import { useFocusEffect } from "expo-router";
import { Button, Card, Chip, Field, T, s } from "./ui";
import { When } from "./when";
import { sb } from "../lib/supabase";
import { outcomeCodes, playbooksEnabled, type OutcomeCode } from "../lib/playbooks";
import { dateTime } from "../lib/format";
import { C } from "../lib/theme";

type Visit = { id: string; scheduled_at: string | null };

// Planned visits on a lead, and what happened at each one.
export function VisitOutcomes({ leadId, onSaved }: { leadId: string; onSaved: () => void }) {
  const [visits, setVisits] = useState<Visit[]>([]);
  const [codes, setCodes] = useState<OutcomeCode[]>([]);
  const [open, setOpen] = useState<string | null>(null);
  const [code, setCode] = useState("");
  const [feedback, setFeedback] = useState("");
  const [chosen, setChosen] = useState<Date | null>(null);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState("");

  const load = useCallback(async () => {
    try {
      if (!(await playbooksEnabled())) return setVisits([]);
      const { data } = await (await sb()).from("site_visits").select("id,scheduled_at").eq("lead_id", leadId).eq("status", "planned").order("scheduled_at");
      setVisits((data ?? []) as Visit[]);
      setCodes(await outcomeCodes("visit"));
    } catch (e) { setErr((e as Error).message); }
  }, [leadId]);
  useFocusEffect(useCallback(() => { load(); }, [load]));

  const sel = codes.find((c) => c.code === code);
  const save = async (visitId: string) => {
    setBusy(true); setErr("");
    const { error } = await (await sb()).rpc("record_visit_outcome", { p: { visit_id: visitId, code, feedback: feedback.trim() || null, chosen_at: sel?.needs && chosen ? chosen.toISOString() : null } });
    setBusy(false);
    if (error) return setErr(error.message);
    setOpen(null); setCode(""); setFeedback(""); setChosen(null); load(); onSaved();
  };

  if (!visits.length) return null;
  return (
    <View style={{ gap: 8 }}>
      <T v="eyebrow">Planned visits</T>
      {visits.map((v) => (
        <Card key={v.id} style={{ gap: 10 }}>
          <T>{v.scheduled_at ? dateTime(v.scheduled_at) : "Time not set"}</T>
          {open !== v.id ? <Button title="Record what happened" kind="quiet" onPress={() => { setOpen(v.id); setErr(""); }} /> : <>
            <View style={[s.row, { flexWrap: "wrap", gap: 8 }]}>{codes.map((c) => <Chip key={c.code} label={c.label} active={code === c.code} onPress={() => { setCode(c.code); setChosen(null); }} />)}</View>
            {sel?.needs ? <When value={chosen} onChange={setChosen} withTime label="New date and time" /> : null}
            <Field value={feedback} onChangeText={setFeedback} multiline placeholder="What they liked and what is holding them back" />
            <Button title="Save" onPress={() => save(v.id)} loading={busy} disabled={!sel || (sel.needs_required && !chosen)} />
          </>}
        </Card>
      ))}
      {err ? <T v="small" style={{ color: C.bad }}>{err}</T> : null}
    </View>
  );
}
