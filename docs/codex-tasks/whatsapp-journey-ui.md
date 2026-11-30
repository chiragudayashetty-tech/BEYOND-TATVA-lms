# Codex tasks: WhatsApp journey rules UI (phase 2 + 3)

Backend is merged (migration `20261130000001_wa_journey_rules.sql`, helpers in `src/lib/custom-rules.js`).
Build UI only. Don't touch `supabase/**`, `src/app/api/**`, `src/lib/supabase/*` (AGENTS.md). One task = one PR,
branch `codex/<task>` from the latest `main`. Run `npm run lint`, `npm test`, `npm run build`; test at 375px.
End each PR with "Ready for Claude's review."

All saving goes through the existing RPC `admin_save_custom_rule(p jsonb)`. New keys it accepts:

| key | type | notes |
|---|---|---|
| `trigger` | text | new values `module_done`, `module_weekday` (labels in `TRIGGERS`) |
| `aud_module` | 0–5 or "" | now allowed for `module_open`, `module_done`, `module_weekday`; 0 = Module 0 |
| `at_time` | "HH:MM" or "" | send at this India time on/after the due day |
| `days` | int[] 1–7 (Mon=1) | required for `module_weekday` (use `WEEKDAYS`) |
| `conditions` | object | keys only from `CONDITIONS`: `video_below` 1–100, `pending` true/false, `inactive_days` 1–60, `modules_done_min` 1–6 |
| `per_event` | bool | false = once per person ever |
| `max_sends` | 1–50 or "" | total per person for this rule |
| `send_values` | object | values for `input:<Name>` blanks of the chosen template, e.g. `{"Offer price":"499"}` |

## Task 1: `codex/rule-form-journey` (rule form)
File: `src/app/admin/automations/CustomRules.js`.
- Trigger select uses `TRIGGERS` (two new options).
- Module select (Any, 0–5) for the three module triggers.
- Weekday chips (`WEEKDAYS`, multi-select, 44px tap targets) only for `module_weekday`; delay field hidden for it.
- "Send at" time input (optional).
- Conditions: one row per `CONDITIONS` entry with an on/off switch and a number (or nothing for `pending`).
- "Once per person" switch (sends `per_event: false`) and "Max messages per person" number.
- For each `input:<Name>` in the chosen template's `params`, a text field saved into `send_values`.
- Show `describeRule(rule)` under the form as a live summary.
- Show the RPC's error message as is (it is already plain English).

## Task 2: `codex/journey-list` (rule list)
- Group rules with keys starting `v3_` under a heading "Course journey (v3)" ordered by `position`; others stay under "Your rules".
- Each row: title, `describeRule`, template name, On/Off, and `description` in small text (it holds setup notes such as "Attach the Module 1 thumbnail").
- Switching On a rule whose template has `header_type` ≠ none and no media: show "Attach the header first" and don't switch (the sender would skip it anyway).

## Task 3: `codex/templates-v3` (Templates tab)
- List templates whose key starts `bt_` with: category, language, header type, blanks (`params` shown in plain words:
  `{student_first}` → "Student first name", `field:watched` → "% of module watched", `field:modules_done` → "Modules done",
  `field:points` → "AI points", `field:pending` → "What is waiting", `field:login` → "Login email/phone",
  `field:receipt` → "Receipt no.", `field:invite` → "Invite code", `field:m0` → "Module 0 status", `field:module_label` → "This week's module",
  `input:X` → "X (you type it)").
- A "Paste approved text" box per template that saves `body` with the existing `admin_save_template` (keep all other fields as they are).
  The database refuses text whose numbered blanks don't match the blanks list; show that message.

## Task 4: `codex/person-tags` (tags and language on a person)
- On the student page and the lead page (`/admin/pipeline/lead/<id>`), a small "WhatsApp" card: tags (chips, up to 10) and language (English / Kannada / Not set).
- Save with `admin_set_wa_person(p_student uuid, p_lead uuid, p_tags text[], p_language text)`: pass exactly one of student or lead.

## Not in scope (needs Chirag or AiSensy)
- Reply-triggered messages (`bt_callback*`, `bt_optout*`): AiSensy Basic has no webhooks, so the LMS can't see button taps.
- Per-student certificate as the `bt_cert` header: headers are one file per rule. Needs a backend change first (ask Claude).
