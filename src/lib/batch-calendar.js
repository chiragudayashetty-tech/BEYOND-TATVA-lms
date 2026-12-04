// Studio: one row per running batch (Batch 1 + every school with a batch start), each module's opening
// date in that batch, and a warning when a module with no lessons opens within the next 7 days.
const DAY = 864e5;

export function batchCalendar(modules, batch1Start, schoolBatches, now = Date.now()) {
  const paid = modules.filter((m) => m.week).sort((a, b) => a.week - b.week);
  const row = (name, start, students, weekOf) => {
    const opens = paid
      .map((m) => {
        const at = Math.max(new Date(m.release ?? 0).getTime(), new Date(start).getTime() + (weekOf(m) - 1) * 7 * DAY);
        const empty = m.lessons.length === 0;
        return { id: m.id, title: m.title, at: new Date(at).toISOString(), empty, open: at <= now, soon: at > now && at - now <= 7 * DAY };
      })
      .sort((a, b) => a.at.localeCompare(b.at));
    return { name, start, students, modules: opens, next: opens.find((o) => !o.open) ?? null, alert: opens.some((o) => o.empty && (o.soon || o.open)) };
  };
  const rows = [];
  if (batch1Start) rows.push(row("Batch 1 + weekly batches", batch1Start, null, (m) => m.week1 ?? m.week));
  for (const s of schoolBatches ?? []) if (s.batch_start) rows.push(row(s.name, s.batch_start, Number(s.students), (m) => s.module_weeks?.[m.id] ?? m.week));
  return rows;
}
