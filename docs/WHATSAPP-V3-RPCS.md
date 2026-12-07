# WhatsApp automation v3: Studio RPCs (contract for the UI, tasks X1–X5)

Backend: `supabase/migrations/20261206000002_wa_v3_rpcs.sql` (engine: `20261206000001_wa_v3_engine.sql`, plan:
`docs/WHATSAPP-AUTOMATION-V3-PLAN.md`). All functions are **admin-only**: call them with the signed-in Supabase client
(`supabase.rpc(name, args)`). A non-admin gets error code `42501`. Every other error is a plain English
sentence in `error.message`: show it as is.

Codex: don't write SQL or touch `supabase/**`. If the UI needs something not listed here, describe it in the PR.

## Read

| RPC | Args | Returns |
|---|---|---|
| `wa_v3_catalog` | none | `{events[], fields[], templates[], segments[], schools[], settings{}, timings[], frequencies[], purposes[], operators{type: op[]}}` |
| `wa_v3_rules` | `p_archived` (bool, default false: hide archived) | array of rule rows (all `automation_rules` columns) plus `sent_7d`, `queued`, `last_sent`, `sent_today`, `skipped_today` (India day, from the why-log; skipped includes cancelled) |
| `wa_v3_preview` | `p_key` | `{count, people, by_role{student,parent}, sample[5 first names], excluded[{reason, count}], message}` — `message` is `null` when nobody matches, else `{name, role, lang, template_key, text, params, ready}`: the template filled in for the first match (`[missing]` marks an empty value; event values are not known yet) |
| `wa_v3_sample` | `p_key`, `p_limit` (1–50, default 20) | `[{student_id, lead_id, name (first), phone ("+91 •••••1234"), role, lang, template_key}]` |
| `wa_v3_decisions` | `p_rule`, `p_student`, `p_lead` (all optional), `p_limit` (≤500, default 100), `p_before` (id, for "load more") | `[{id, at, rule_key, rule, outcome, reason, phone (masked), student_id, lead_id, name, queue_id}]` newest first |

- `events[]`: `{kind, label, scope (person/everyone/school), has_module, param (pct/min/max/null), available}`.
  `available: false` = show "coming soon"; the server refuses to switch such a rule on.
- `fields[]`: `{key, label, type (number/text/bool/enum/list), options, needs_module}`. `options` is an array of
  `{value,label}`, or the string `"schools"` / `"templates"` (use `catalog.schools` / `catalog.templates`).
- Preview runs on the saved rule, as if it were on. For event rules it answers "who would qualify if the event happened now".
  `excluded` reasons are the same words as the why-log (e.g. "Conditions not met", "Opted out", "Already paid",
  "No Kannada version of this template", "No WhatsApp number").
- `outcome` is one of `queued, sent, skipped, delayed, cancelled, failed`.

## Write

| RPC | Args | Returns |
|---|---|---|
| `admin_wa_v3_save` | `p` (object, below) | rule key. No `key` = create (always **Off**); with `key` = update (mode unchanged) |
| `admin_wa_v3_set_mode` | `p_key`, `p_mode` (`off`/`test`/`on`) | the mode |
| `admin_wa_v3_duplicate` | `p_key` | new key ("Copy of …", Off) |
| `admin_wa_v3_archive` | `p_key`, `p_archive` (default true; false = restore, stays Off) | nothing. Archiving cancels its queued messages |
| `wa_v3_test_send` | `p_key`, `p_student` or `p_lead` (optional: default first match) | queue id. Goes **only** to the saved test number, filled in for that person |
| `admin_wa_v3_settings` | `p` `{marketing_cap, utility_cap, weekly_cap (1–20), school_from "08:30", school_to, school_days [1..7, Mon=1], workshop_status, callback_status}` (any subset) | nothing |
| `admin_wa_school` | `p_school`, `p` `{price_inr, offer_ends_at (ISO), school_from, school_to}` (any subset; `""` clears) | nothing |
| `admin_wa_template_pair` | `p_key`, `p_group` (a–z 0–9 _, `""` = unpair), `p_parent_english_ok` (optional) | nothing |

### Rule object for `admin_wa_v3_save`
Send only what the form has. Omitted keys keep their value; `""` clears `segment_id`, `template_key`, `max_sends`,
`at_time`, `media_url`, `event_kind`.

```jsonc
{
  "key": "v3_ab12cd34ef",            // omit to create
  "title": "Module 1 nudge",          // required, 1–80
  "description": "",
  "event_kind": "video_progress",     // for timing after/before
  "event_params": {"pct": "50", "module": "1"},   // pct: 10..100 step 10; min/max kinds: {"value": "500"}; module "0"-"5" optional
  "timing": {"mode": "after", "minutes": 120},
  "segment_id": "uuid or empty",
  "cond_tree": {"all": [{"field": "paid", "op": "eq", "value": false},
                        {"any": [{"field": "video_pct", "module": "event", "op": "lt", "value": 90},
                                 {"field": "quiz_status", "module": 1, "op": "eq", "value": "not_started"}]}]},
  "stop_tree": {},
  "recipient": "student",             // student / parent / both
  "template_key": "m1_nudge_en",
  "frequency": "once_per_event",      // once_per_person / once_per_event / once_per_module / recurring
  "max_sends": 3, "min_gap_minutes": 1440,
  "at_time": "18:00", "days": [1, 3, 5],
  "priority": 0, "purpose": "learning",   // conversion messages stop when the family pays
  "expiry_hours": 24, "include_past": false,
  "send_values": {}, "media_url": ""
}
```

Timing modes: `after` / `before` (event + `minutes`; `before` only for `offer_expiry`), `once` (`{"at": ISO}`),
`daily` / `check` (at `at_time`), `weekly` (`days`), `monthly` (`{"day": 1-28}`), `inactivity`
(`{"what": "login|learning|video", "minutes": n}`).

Conditions: groups `{"all": [...]}` / `{"any": [...]}`, up to 3 levels; leaf `{field, op, value, module?, days?}`.
`between` takes `[low, high]`; `empty` / `not_empty` take no value; `needs_module` fields need `module` 0–5 or `"event"`;
`templates_sent` takes `days` to look back. Missing data never matches anything except "is empty".

## What the UI must say (no promises the server does not keep)
- New rules are Off. "Test" mode sends to the test number only.
- Every message is checked again just before sending; per number per day: 1 marketing + 2 utility (more wait for the next day);
  student numbers wait until school is over.
- Parents get Kannada, students' own numbers get English. Pair the two templates (same group) or the message is skipped.

## Calendar and payments (C3, task X6)

| RPC | Args | Returns |
|---|---|---|
| `wa_calendar_list` | `p_from`, `p_to` (default: last 7 days to next 60) | `[{id, kind, title, starts_at, ends_at, school_id, school, batch, notes, queued, sent}]` |
| `admin_wa_calendar_save` | `p` `{id?, kind (doubt_session/offer/content_release/custom), title, starts_at, ends_at?, school_id?, batch?, notes?}` | id |
| `admin_wa_calendar_delete` | `p_id` | nothing |
| `wa_payment_attempts` | `p_status` (initiated/paid/failed/abandoned, optional), `p_limit` | `[{order_id, status, via, amount_inr, coupon, reason, phone (masked), student_id, name, created_at, updated_at}]` |

- Each calendar entry is an event rules can use: doubt session → `doubt_session`, content release → `content_released`,
  custom → `calendar_event` ("before" or "after" timing). An entry with a school reaches only that school.
- An **offer** needs a school; saving it sets that school's offer end, which fires `offer_expiry`.
- Moving or deleting an entry cancels messages still queued for the old date (the UI should say so before saving).
- A "before" reminder whose moment has already passed is not sent.
- Payment events: `payment_initiated`, `payment_failed`, `payment_abandoned` (still unpaid after
  `abandon_minutes`, default 60, and the family has not paid another way). Paying cancels pending `conversion` messages.

## Funnel map (task X7: "Funnel" tab)

| RPC | Args | Returns |
|---|---|---|
| `wa_v3_funnel` | none | `{stages: [{key, label, people, rules[]}], other: rules[]}` |

- `stages` is always 6, in order: `lead` (Leads and students), `account`, `learning`, `payment`, `paid`, `completed`.
  `people` = how many real people reached that stage (totals only; no names or numbers).
- Each rule: `{key, title, mode (off/test/on), event_kind, event_label, timing, recipient, purpose, template_key, sent_7d}`,
  sorted by delay after the event. A rule's stage comes from its event (e.g. quiz failed → learning, payment failed → payment).
- `other` = rules not tied to a journey step (schedules, inactivity, calendar, content released, opt-out).
- Drawing = an **automation flow map** (how messages move a person through the journey), not just a bar chart.
  Data: `wa_v3_funnel()` for stages, people counts and rule order; `wa_v3_rules()` for each rule's full detail
  (`cond_tree`, `stop_tree`, `frequency`, `max_sends`, `at_time`, `days`, `segment_id`); `wa_v3_catalog()` for labels
  (event, field, template titles, segments). No new backend needed.

  Layout: the 6 stages top to bottom, joined by a down arrow labelled with the people count and "% of previous stage".
  Inside each stage, rules are **grouped by trigger event**. Each group is one flow, drawn left to right (top to bottom under 640px):

  ```
  [⚡ Payment abandoned] → ⏱ after 1 h  → ✓ Not paid · Grade 9 → ✉ "Pay now" → Parent  · Stops when: paid
                         → ⏱ after 24 h → ✓ Not paid           → ✉ "Last chance" → Both · Stops when: paid
  ```
  - ⚡ Trigger node: `event_label` (+ module / % from `event_params`). Clock rules (daily/weekly/monthly/check/once) and
    inactivity rules have no event: their trigger node reads "Every day 18:00", "Mon, Wed 18:00", "No login for 3 days", etc.
  - ⏱ Wait node: from `timing` ("right away", "after 2 h", "1 day before").
  - ✓ Check node: conditions in plain words from `cond_tree` + audience name (`segment_id`); "Everyone" if none.
    Nested `any` groups read "A or B". Keep it to one line, full text on tap.
  - ✉ Send node: template title → Student / Parent / Both; frequency ("once", "up to 3 times, 1 day apart").
  - Stop: from `stop_tree`; conversion rules also show "Stops when paid".
  - Rules of the same trigger are branches sorted by delay, so a sequence (1 h → 24 h → 3 days) reads as steps 1, 2, 3.
  - Each flow shows mode (On green, Test amber, Off grey; Off flows faded) and `sent_7d`. Tapping opens the rule editor.
  - Stage with no rules: dashed box "No messages here yet" with a "+ Add rule" button (opens editor with that stage's
    first event preselected). `other` rules: a "Not tied to a step" section at the bottom, same flow drawing.
  - Plain divs + CSS arrows, no chart/diagram library. Mobile first (375px).

## Hardening (20261213000001)
- `wa_v3_module_preview(p_group text, p_limit int = 200)` (admin, read-only) → `{group, total, by_outcome: {label: n}, rows: [{student, school, batch, module, module_title, video_pct, category, rule_key, template, campaign, values[], send_at, eligible, reason}]}`.
- `wa_report(p_days int = 7)` (admin) → `{since, rates, delivery_note, live: {waiting, delayed, scheduled, sent_marketing, sent_utility, failed, skipped, expired, cost_inr}, test: {...}, by_rule[], by_school[], by_student[] (masked), skip_reasons[], missing_values, multiple_offers}`.
- `admin_wa_v3_save` also takes `dedupe_group` (`[a-z0-9_]{1,40}` or "") and `module_source` (`event` / `current` / ""); `current` needs a daily/weekly/monthly/check timing and forces `once_per_module`. `media_url = "module:thumbnail"` uses the module picture.
- `wa_v3_catalog` adds `module_sources`, `dedupe_groups`, operators `gte`/`lte`, and `templates[].warnings`.
- Conditions: `"module": "current"` = the stored module of a dynamic rule, else the student's current module now.
- `checkout_price_inr(p_course, p_student)` (authenticated): price checkout charges (no coupon).
