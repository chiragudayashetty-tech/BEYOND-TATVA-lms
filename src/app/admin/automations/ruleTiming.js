const weekdays = ["", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
const words = value => String(value ?? "").replaceAll("_", " ");

export function duration(minutes) {
  if (minutes >= 1440 && minutes % 1440 === 0) return minutes / 1440 + " d";
  if (minutes >= 60 && minutes % 60 === 0) return minutes / 60 + " h";
  return minutes + " min";
}

export function trigger(rule, catalog) {
  const t = rule.timing || {};
  const p = rule.event_params || {};
  const time = rule.at_time ? new Date("2000-01-01T" + rule.at_time.slice(0,5) + ":00+05:30").toLocaleTimeString("en-IN", { timeZone: "Asia/Kolkata", hour: "numeric", minute: "2-digit" }) : "";
  if (t.mode === "inactivity") return "No " + (t.what || "learning") + " for " + duration(t.minutes);
  if (t.mode === "once") return "Once · " + new Date(t.at).toLocaleString("en-IN", { timeZone: "Asia/Kolkata", dateStyle: "medium", timeStyle: "short" }) + " IST";
  const schedule = { daily: "Every day", check: "Daily check", weekly: rule.days?.map(d => weekdays[d]).join(", "), monthly: "Monthly on day " + t.day };
  if (t.mode in schedule) return [schedule[t.mode], time, "IST"].filter(Boolean).join(" ");
  return [rule.event_label || catalog.events.find(e => e.kind === rule.event_kind)?.label || words(rule.event_kind),
    p.module != null && p.module !== "" && "Module " + p.module, p.pct != null && p.pct + "%", p.value].filter(v => v || v === 0).join(" · ");
}
