# WhatsApp automation v3: plan for approval

Status: **plan only, nothing built or applied.** Written 2026-12-05 after inspecting `main` and the live database (read-only).

## 1. What exists today (inspected)

| Part | Where | State |
|---|---|---|
| Rules | `automation_rules` (38 columns, `custom = true` for Studio rules) | Live: **1 rule** (`bt_start`, signup → audience "Logged in havent started module 0", On). No built-in `j_*` rules are live. |
| Targeting | 6 stacked SQL layers: `custom_targets` → `wa_people` → `wa_rule_targets_v3` → `wa_segment_targets` → `wa_event_targets` → `wa_original_targets` | Works by **re-scanning source tables each tick** (no event log). Events: signup, access, module open, lead added, quiz passed, assignment submitted, payment, course done, newsletter, M0 started/done, module done, weekday, streak, top 3, daily/weekly/monthly. |
| Audiences | `wa_segments` + `wa_filters_ok` (flat AND of fixed filters) | 5 saved. No OR, no nested groups. |
| Queue + sender | `message_queue` → `/api/automations/run` (Apps Script POST every minute, Sentry cron monitor) → `automation_tick`, `automation_custom_tick`, `automation_claim`, `wa_dispatch`, `wa_complete` | 3 attempts with retry plan, 40/min, quiet hours 8:00–21:00 IST (sender every 5 min, 100 per run since 2026-12-06), daily **marketing** cap 2, weekly cap 4, auto-pause on opt-outs/failures. |
| Settings | `wa_settings` | **test_mode ON, no test number → every message is skipped today.** |
| Templates | `wa_templates` (language en/kn, category marketing/utility, variables, header) | Language is per template; no pairing of an English and a Kannada version. |
| Opt-out | AiSensy refusal on send → lead Do not contact | **No inbound webhook (AiSensy Basic)**, so we only learn about STOP when a send is refused. |

Data sources checked: `activity_sessions` (app sessions), `learning_days`, `lesson_progress.watched_pct`, `quiz_attempts`, `assignment_submissions`, `certificates`, `course_access`, `purchases` (successful only), `coupons.valid_until`, `leads.status`, `newsletters`, `chapter_release_for` (per-school module dates).

## 2. Approach: extend, not rebuild

Keep the queue, sender, retries, caps, audiences, templates, History and the one live rule exactly as they are. Add **three things** underneath:

1. **An event log** (`wa_events`): one row per real event, written by database triggers on the tables above (and by the payment routes). Each event has a unique `ref`, so the same event can never be recorded twice. This replaces "re-scan everything each minute" for new rules and gives event-level deduplication.
2. **A condition engine** (`wa_eval(tree, person)`): nested AND/OR groups with the operators you listed, over a **field catalog** (`wa_fields`) that Studio reads. New fields = one catalog row + one resolver line, no app code.
3. **A decision log** (`wa_decisions`): every time the engine looks at a person for a rule it writes one line: *queued / sent / skipped / delayed / cancelled / failed + the reason* ("Daily utility limit (2) reached", "Stop condition: payment received", "No video data for Module 2: not sent"). Studio shows it per rule and per person.

New rules use this path (`automation_rules.engine = 'v3'`); the existing rule keeps running on today's path until you convert it with one click. Both feed the **same** `message_queue`, sender and History.

## 3. Schema changes (new migration files only)

**Migration A: `…_wa_v3_engine.sql`** (core)

- `wa_events` (id, kind, student_id, lead_id, phone, ref **unique (kind, ref)**, payload jsonb, occurred_at). Indexes on (kind, occurred_at), student_id, lead_id. RLS on, admin read only.
- Triggers that write events: `profiles` insert (account created), `activity_sessions` insert (first login / subsequent login, from the app's own session tracking, **OTP untouched**), `course_access` insert (enrolment; paid access when source is a payment), `purchases` (payment successful), `lesson_progress` (module started, video % crossed, video completed 90%), `quiz_attempts` (passed / failed), `assignment_submissions` (submitted / reviewed), `certificates` (certificate issued), `leads.status` change (callback requested, workshop done; see decisions), `newsletters` / `lessons` insert (new content), opt-out recorded.
- A **daily sweep** (first tick after 00:05 IST, guarded by `wa_settings.last_sweep`) records events that have no row to trigger on: module unlocked (from `chapter_release_for`), module completed (90% + quiz + assignment), Module 0 completed, course completed, AI points threshold, leaderboard rank threshold, streak reached, N modules completed. Thresholds fire **once per crossing** (ref = `student:threshold`).
- `automation_rules` new columns: `engine`, `event_kind`, `event_params` jsonb (e.g. video %, threshold), `timing` jsonb (`after` / `before` / `at` / `schedule` / `inactivity` + offset in minutes), `conditions` jsonb, `stop_conditions` jsonb, `frequency` (`once_per_person` / `once_per_event` / `once_per_module` / `recurring`), `min_gap_minutes`, `mode` (`off` / `on` / `test`, kept in step with today's `enabled` + `test_only`), `archived_at`, `purpose` (`conversion` / `learning` / `service`). Existing `max_sends`, `priority`, `at_time`, `delay_minutes`, `segment_id`, `recipient` are reused. **Every new rule is created with mode `off`.**
- `wa_fields` catalog (key, label, type, operators, needs_module) seeded with the fields in section 4; `wa_field_value(key, person, params)` resolver.
- `wa_decisions` (rule_key, event_id, student_id, lead_id, phone, outcome, reason, at). Index (rule_key, at), (student_id, at). Kept 90 days.
- `wa_templates.group_key` + `parent_fallback_english boolean default false`: pairs an English and a Kannada template. The flag marks templates (e.g. your login and start messages) that may go to a parent in English; you tick it in Studio, nothing is hard-coded.
- `wa_settings`: `daily_marketing_cap` (1), `daily_utility_cap` (2), `optout_confirm_template`, `last_sweep`. The old `daily_cap` stays readable for the old path.
- Functions: `wa_v3_tick()` (events → queue, inactivity and schedules), extended `wa_dispatch` (rechecks **all** conditions, stop conditions and audience right before sending), `wa_rule_preview(rule)` (live count + 5 names + reasons people are excluded), `wa_rule_sample(rule, person)` (rendered message), `wa_rule_test_send`, `wa_rule_duplicate`, `wa_rule_archive`. All `security definer set search_path = ''`, `revoke … from public, anon`, admin checks with `is_admin()`.

**Migration B: `…_wa_v3_payments_calendar.sql`**

- `payment_attempts` (order_id unique, student_id, phone, amount, status initiated / paid / failed / abandoned, created_at, updated_at). Written by `/api/create-order`, `/api/guest-order`, `/api/verify-payment`, `/api/guest-verify` and the Razorpay webhook (`payment.failed`). Abandoned = still `initiated` after a set time (sweep).
- `wa_calendar` (kind `doubt_session` / `offer` / `content_release` / `custom`, title, starts_at, ends_at, school_id, batch, course_id). Studio-managed. Powers "X before a scheduled event", doubt sessions and offer expiry.

## 4. Triggers, timing and fields covered

- **All 28 events** in your list, plus every existing trigger.
- **Timing:** once at a date and time; daily / weekly (chosen days) / monthly; X minutes / hours / days after any event; X before a `wa_calendar` event; no login for X days; no learning for X days; no video for X hours/days; daily evaluation of a condition tree.
- **Fields:** school, batch, grade, section; registration source, lead stage; registration date, first/last login; last learning, last video; payment and enrolment status; module number + unlock status; video % for a chosen module; quiz status + score; assignment status; modules completed; AI points; rank; streak; course completed, certificate; student/parent phone present; opted in/out; school price, offer expiry; templates already sent (with "within N days").
- **Operators:** equals, not equals, greater than, less than, between, contains, is empty (+ is not empty). Groups nest up to 3 levels.

## 5. Safety rules: how each is enforced

| Rule | Enforcement |
|---|---|
| 1 Marketing + 2 Utility per number per IST day, each message counted | In `wa_dispatch` under a per-phone lock, counting `sending` + `sent` since IST midnight by template category. Over the cap → **delayed to the next day's preferred time** (logged), not dropped, unless the rule's expiry passes. |
| Recheck all conditions just before sending | `wa_dispatch` re-runs audience, conditions, stop conditions, opt-out, payment check. Fail → `cancelled` with the reason. |
| Event-level dedupe | Unique `(kind, ref)` on events + unique queue `dedupe` = rule + event + recipient (+ module for once-per-module). |
| Opt-out cancels all pending, one confirmation only | Trigger on opt-out marks every queued message for that number `cancelled: opted out`; queues the confirmation template once (unique dedupe `optout-confirm:phone`). **See risk R1.** |
| Stop conversion messages after payment | Rules with purpose `conversion` are cancelled at dispatch, and pending ones are cancelled by a trigger on payment, for that student's and parent's numbers. |
| Students English, parents Kannada | Rule picks a template **group**; dispatch picks the `en` version for the student's own number and the `kn` version for the parent. |
| No student number → Kannada to parent, except login/start | If the student has no own number, the parent gets the `kn` version, unless the template is ticked "may go to parent in English". |
| School hours and send window | Existing 8:00–21:00 IST window kept; per-school blocked hours added (see decision D5). |
| Never invent data | Missing progress / payment / reward = the condition is **false** and the reason is logged; a template variable with no value blocks the send ("Missing value: AI points"). |
| IST | All schedules and "per day" counts use `Asia/Kolkata`. |
| OTP unchanged | No change to `/api/auth/*`, the Supabase SMS hook or `login_otp1`. Logins are read from the app's `activity_sessions`. |

## 6. Studio (built by Codex on top of the RPCs)

Rule editor sections: Name → Trigger + timing → Audience (saved audience) → Conditions (AND/OR builder) → Stop conditions → Message (template group, recipients) → Frequency, max sends, min gap, preferred time, priority → Mode Off / Test / On. Side panel: live count with excluded reasons, sample message for a real person, Test send. List: duplicate, archive, per-rule decision log ("why"). Mobile-first at 375px.

## 7. Tests

- SQL (`supabase/tests/studio_test.sql`, `npm run test:db`, Postgres 16 is available here): each event trigger writes exactly one event; dedupe; every operator; nested AND/OR; missing data = false; caps 1M + 2U with concurrent dispatch; delay to next day; opt-out cancels pending + one confirmation; payment cancels conversion; language routing incl. the fallback; recheck at send; mode off/test/on; new rules default off; old rule output unchanged (regression).
- Node: sender handles new outcomes; payment routes write attempts; no change to OTP routes.

## 8. Compatibility risks

- **R1 Opt-out confirmation may never arrive.** Without AiSensy webhooks we only see STOP when a send is refused, and AiSensy refuses all further sends to that contact, the confirmation included. Your options: upgrade AiSensy to a plan with webhooks, or drop the confirmation.
- **R2 Caps change.** Today it's 2 marketing a day + 4 a week; your rule is 1 marketing + 2 utility a day. With 3 a day, the weekly 4 would block most utility messages. Decision D2.
- **R3 Workshop completed.** The workshop system was removed on 2026-11-14 and AGENTS.md says not to bring it back. Plan: use the lead/outreach status "Workshop done" as the event. Decision D1.
- **R4 Payment initiated / failed / abandoned** need code in the payment routes (owner-approved area: money). Logic only records attempts; no change to price, verification or access. You must add `payment.failed` to the Razorpay webhook events.
- **R5 Load.** Points, rank and streak are computed per student and are slow; they are evaluated in the daily sweep and on related events, not every minute. Fine for thousands of students; revisit beyond ~10,000.
- **R6 Scheduler.** Everything depends on the Apps Script hitting the sender every minute. If it stops, nothing goes out (Sentry alerts). No new paid service planned.
- **R7 Nothing is live today anyway:** test mode is on with no test number. Real sends only start when you save a test number, test, then switch test mode off.

## 9. Delivery

| Step | Who | Effort |
|---|---|---|
| Migration A + tests + sender changes | Claude | 3–4 days |
| Studio rule editor, condition builder, decision log | Codex (Claude reviews) | 3–4 days |
| Migration B + payment routes + calendar UI | Claude + Codex | 2 days |
| Apply to live | **After your "apply A" / "apply B"** | — |

Order: A → its UI → B. Each migration goes live only after you approve it.

## 10. Decisions needed from Chirag

- **D1 Workshop completed:** use lead/outreach status "Workshop done" as the event? (Recommended; no workshop system comes back.)
- **D2 Weekly cap:** remove the 4-a-week cap and rely on 1 marketing + 2 utility a day? (Recommended: keep a weekly cap of 7 as a backstop.)
- **D3 Opt-out confirmation:** upgrade AiSensy for webhooks, or drop the confirmation? (Recommended: drop for now; AiSensy already replies to STOP itself.)
- **D4 School-specific price:** no such data exists (one course price + coupons). Add a price per school, or use a school-linked coupon? (Recommended: coupon linked to a school; it already has an expiry, which gives "offer expiry".)
- **D5 School hours:** block messages to **student** numbers during school hours (e.g. Mon–Sat 8:30–15:30, set per school)? Parents unaffected. (Recommended: yes.)
- **D6 Over the daily cap:** delay to the next day (recommended) or skip?

## 11. Chirag's answers (2026-12-05)

D1 yes (lead status "Workshop done"). D2 keep a higher weekly backstop: 7. D3 no AiSensy upgrade, no confirmation message;
opt-out is only known from a refused send. D4 no coupons now; add per-school price + offer end date (nullable) and an
offer-expiry trigger. D5 yes, block student numbers in school hours. D6 over the daily cap: move to the next day, no
limit on moves (the rule's own expiry still applies).

## 12. Who builds what (AGENTS.md roles)

Claude builds every SQL and backend piece first and merges it; Codex builds each UI task only after the RPCs it needs
are on `main`. Each row is one branch and one PR.

| # | Owner | Branch | Scope | Needs |
|---|---|---|---|---|
| C1 | Claude | `claude/wa-v3-engine` | Migration A: `wa_events` + triggers, daily sweep, condition engine `wa_eval`, field catalog, `wa_decisions`, v3 rule columns, `wa_v3_tick`, dispatch checks (caps 1M+2U, delay to next day, school hours, recheck, payment stops conversion, opt-out cancels pending, en/kn routing), weekly cap 7, school price/offer columns, SQL tests | — |
| C2 | Claude | `claude/wa-v3-rpcs` | Studio RPCs: `wa_v3_catalog`, `admin_wa_v3_save`, `admin_wa_v3_set_mode`, `admin_wa_v3_duplicate`, `admin_wa_v3_archive`, `wa_v3_preview`, `wa_v3_sample`, `wa_v3_test_send`, `wa_v3_decisions`; sender calls `wa_v3_tick`; Node tests; RPC contract in `docs/WHATSAPP-V3-RPCS.md` | C1 |
| X1 | Codex | `codex/wa-v3-rule-list` | New "Rules" list: name, trigger, mode Off/Test/On, sent/skipped today, Duplicate, Archive, archived filter | C2 merged |
| X2 | Codex | `codex/wa-v3-rule-editor` | Rule editor: trigger + timing, audience, template group + recipients, frequency, max sends, min gap, preferred time, priority, mode. Side panel: live preview count + excluded reasons, sample message, Test send | C2 merged |
| X3 | Codex | `codex/wa-v3-conditions` | AND/OR condition builder (3 levels), used for Conditions and Stop conditions; fields/operators come only from `wa_v3_catalog` | C2 merged |
| X4 | Codex | `codex/wa-v3-why-log` | "Why" log per rule and on the person page: sent / skipped / delayed / cancelled / failed + reason | C2 merged |
| X5 | Codex | `codex/wa-v3-template-pairs` | Templates tab: pair English + Kannada versions, tick "may go to parent in English"; Settings: daily caps, weekly backstop, school hours; School page: price + offer end | C1 + C2 |
| C3 | Claude | `claude/wa-v3-payments-calendar` | Migration B: `payment_attempts` + payment routes, abandoned sweep, `wa_calendar`, before-event timing, RPCs | C2 |
| X6 | Codex | `codex/wa-v3-calendar` | Calendar page: doubt sessions, offers, content releases, custom events | C3 merged |

Rules for Codex on these tasks: no SQL, no `src/app/api/**`, no `src/lib/automations.js`; call only the RPCs in
`docs/WHATSAPP-V3-RPCS.md`; every new rule is created Off; mobile first at 375px; plain copy; anything missing →
stop and describe it in the PR. Live changes: Claude applies A and B only after Chirag's "apply A" / "apply B".
