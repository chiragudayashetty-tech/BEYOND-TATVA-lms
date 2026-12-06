# Codex task: WhatsApp Studio UX overhaul (one PR, free hand on design)

Branch `codex/whatsapp-studio-ux` from the latest `main`. **One PR.** End it with "Ready for Claude's review."

## Goal
Chirag runs all WhatsApp automation from `/admin/automations` alone, often on a phone. Today it works but is hard to read:
he had to ask Claude why messages did not go out, every time. After this PR he should be able to answer these himself,
in under a minute, without help:

1. **Is everything working?** (engine, sender, failures, stuck messages, test mode)
2. **What will happen to a new student?** (which messages, in what order, when)
3. **Why did this person not get a message, and when will they get it?**
4. **How do I make a rule** that goes to the right people, and check it before it goes live?

You have a **free hand on layout, navigation, wording and components** inside `src/app/admin/automations/**`
(and new components there). Reorganise tabs, merge or split screens, rename things, add explainers, empty states,
inline help. Keep everything that works today working.

## Hard limits (AGENTS.md)
- UI only. Don't touch `supabase/**`, `src/app/api/**`, `src/lib/supabase/*`, `src/proxy.js`, `src/app/admin/actions.js`.
  `src/app/admin/automations/actions.js` may get new **thin** server actions that only call existing RPCs.
- No new dependencies. Reuse `src/components/ui.js` (Card, Badge, StatCard, Empty, PageTitle) and the existing classes.
- Mobile first: everything usable at **375px**, tap targets ≥ 44px.
- Plain, friendly English. Never show a control for something that does not work; say "coming soon".
- If you need data no RPC gives, **stop and describe it in the PR** (name, inputs, output). Claude builds it.

## Real problems seen on live (2026-12-06): design for these
- **Hidden delays.** A message was "Queued" but moved to tomorrow 09:00 by the *daily marketing limit*. Nothing on the
  rule card said so. Show the due time and the reason on every waiting message ("Tomorrow 9:00 · marketing limit 1/day").
  The reason is in `wa_v3_decisions` (`outcome = 'delayed'`, `reason`).
- **"Not in the audience" with no detail.** Skip reasons now say which filter, e.g.
  "Not in the audience: registered before 03 Dec 2026" or "...: no course access". Show the reason as is. Also show which audience the rule uses, its filters in words
  ("Has course access · registered after 3 Dec"), and a link to that audience. Explain that a date filter leaves out
  earlier students.
- **Template category matters.** Marketing templates count against "Marketing messages per number each day" and can
  be blocked by WhatsApp (error 131049); utility ones do not. Show the category as a badge on templates and on each rule,
  and warn when a service rule (payment, course guide) uses a marketing template.
- **Limits are invisible.** Show, near the rules, the current marketing / utility / weekly limits and the new-rule
  safety limit (from settings), with one line on what each does and a link to Settings.
- **Health is buried.** The "Needs attention" box only shows when something is wrong. Add an always-visible status
  strip: green "All good" or the issues (`wa_health`), test mode on/off, sent / failed / waiting today.
- **A new student's journey is unclear.** Add a read-only "What a new student gets" view: active rules on person events
  (signup, first login, payment, module unlocked…) in order, with delay, template, category and audience. Build it from
  `wa_v3_rules` + `wa_v3_catalog` (event labels). No new backend needed.
- **Looking up one person.** Add "Find a person" (phone or name) on the Messages screen that filters the message
  history, so Chirag can see everything sent, waiting, skipped or failed for one number.
  Use the RPC **`wa_v3_person(p_query text)`** (admins; any phone format, last 10 digits). It returns
  `{ phone, decisions: [{at, rule_key, rule, outcome, reason, queue_id}], messages: [{id, rule, template, category,
  status, due_at, sent_at, error, test, created_at}] }`, newest first. Show it as one timeline.

## What exists (use these; read the code before changing it)
- Page: `page.js` (tabs: auto/rules, funnel, audiences, broadcast, calendar, templates, settings, messages).
- v3 rules: `V3Rules.js`, `V3RuleEditor.js`, `V3ConditionBuilder.js`, `V3DecisionLog.js`, `V3TemplatePairControls.js`.
- Older rules (`Rules.js`, `CustomRules.js`, `AutomationControls.js`): keep reachable but tucked away ("Older rules").
- RPCs already used by the UI: `wa_v3_catalog`, `wa_v3_rules`, `wa_v3_decisions`, `wa_v3_preview`, `wa_v3_sample`,
  `wa_v3_test_send`, `admin_wa_v3_save`, `admin_wa_v3_set_mode`, `admin_wa_v3_settings`, `wa_health`, `wa_v3_funnel`,
  `wa_filler_catalog`, `wa_audience_count`, `wa_audience_sample`, `wa_optin_stats`, `wa_calendar_list`, `wa_rule_stats`.
  `wa_v3_rules` rows include sent/skipped/waiting counts and `test_queued` / `test_sent_7d`.
- Conditions available in the rule builder come from `wa_v3_catalog().fields` (e.g. "Current module number",
  "Days since last login", "Has paid"). Fillers come from `wa_filler_catalog()` (now incl. "Payment amount (₹)",
  "Payment ID").
- Manual: `docs/WHATSAPP-MANUAL.md`. Update it to match the new screens (that file is yours to edit).

## Done when
- The four questions in Goal can be answered from the page alone (write in the PR how, with screenshots at 375px
  and desktop).
- No behaviour change to sending (no backend files touched).
- `npm run lint`, `npm test`, `npm run build` green; results pasted in the PR.
- PR lists what was **not** tested and any RPC you need Claude to add.
