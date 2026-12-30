import { useState } from "react";
import { View } from "react-native";
import DateTimePicker from "@react-native-community/datetimepicker";
import { Button, T, s } from "./ui";

// A date, and optionally a time, using the phone's own pickers. Empty until the agent picks one.
export function When({ value, onChange, withTime, label }: { value: Date | null; onChange: (d: Date) => void; withTime: boolean; label: string }) {
  const [picker, setPicker] = useState<null | "date" | "time">(null);
  const start = () => { const d = new Date(Date.now() + 86400000); d.setHours(11, 0, 0, 0); return d; };
  return (
    <View style={{ gap: 8 }}>
      <T v="small">{label}</T>
      <View style={[s.row, { gap: 10 }]}>
        <Button title={value ? value.toLocaleDateString("en-IN", { weekday: "short", day: "2-digit", month: "short" }) : "Pick a date"} kind="quiet" onPress={() => setPicker("date")} style={{ flex: 1 }} />
        {withTime && <Button title={value ? value.toLocaleTimeString("en-IN", { hour: "numeric", minute: "2-digit" }) : "Pick a time"} kind="quiet" onPress={() => setPicker("time")} style={{ flex: 1 }} />}
      </View>
      {picker && <DateTimePicker value={value ?? start()} mode={picker} onChange={(e, d) => { setPicker(null); if (e.type !== "dismissed" && d) onChange(d); }} />}
    </View>
  );
}
