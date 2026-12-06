# Codex task: WhatsApp Studio redesign: dashboard first, calm, chart-led (one PR)

Branch `codex/whatsapp-studio-redesign` from the latest `main`. **One PR.** End it with "Ready for Claude's review."
Read `AGENTS.md` first. This follows PR #297 (which added the right information); this PR is about **presentation**.

## Chirag's feedback on #297 (2026-12-06, with a screenshot of the Rules tab)
> "The UI is too clubbed. It needs a proper overhaul: clean, a dashboard, automations in charts, funnels.
> A million-dollar UI/UX. And show what is sending in the next 12 hours."

What is wrong in the current rule card (seen in his screenshot):
- **Everything is on one card at the same weight**: template, category, warning, audience, filter list, 5 stat
  numbers, test stats, waiting link, 4 buttons, then an empty "Why this rule…" box. No hierarchy, no white space.
- **Raw values leak through**: template keys (`bt_start`), `any` (the audience stage), ISO dates (`2026-12-05`),
  lowercase `student`, a template title with a leading tab character.
- **Long sentences inline**: "Registered on or after 2026-12-05 (earlier students are excluded) · No course access ·
  Has logged in: Yes (has an account)" reads as one wall of text.
- **Warnings repeat on every card** in loud orange ("This service message uses the daily marketing allowance…").
- **Stats are a run-on line** ("0 sent · last 7 days 0 sent today 0 skipped today 0 waiting · See times…"), and the
  test stats sit among them in orange.
- The **decision log box is shown empty** under every rule.

## Goal
Open `/admin/automations` and in **5 seconds** know: is it healthy, what went out, what goes out next, where people
drop off. Everything else is one tap away. Think Stripe / Linear dashboards: calm, roomy, few colours, numbers
first, details on demand.

## Free hand
Layout, navigation, components, wording, colours within the existing theme, all inside
`src/app/admin/automations/**` (new components welcome). Keep every feature working.

## Must have
1. **Overview (new default tab)**
   - Health strip: one line, green "All good" or the issues (`wa_health`); test mode; sender last run.
   - KPI tiles: sent today, failed today, waiting, delivered rate 7 days (sent ÷ (sent+failed)).
   - **Chart: messages per day, last 14 days**, stacked sent / failed / skipped. Read `message_queue`
     (`status`, `created_at`, `test_send = false`) like the page already does, and group by IST day in JS.
   - **Chart: funnel** from `wa_v3_funnel()` (signed up → logged in → paid → Module 1 started …) as horizontal
     bars with counts and step-to-step %.
   - **Next 12 hours**: new RPC `wa_upcoming(p_hours int default 12)` (admins). Returns
     `{hours, until, scheduled: [{rule_key, rule, at, mode, people, template, category, recipient}],
       queued: [{id, rule_key, rule, at, name, phone (masked), template, category, test, reason}]}`
     sorted by time. Show one timeline: time → what → to whom/how many → why it is waiting (reason).
     Toggle 12 h / 24 h / 48 h. Say clearly: "Event messages (payment, login…) appear here once the event happens."
   - Top rules this week (sent count, mini bar).
2. **Rules list = compact rows**, not big cards: name · status pill · trigger · template title (not key) ·
   category dot · sent 7d · waiting. Tap → **detail drawer/page** with tabs or sections: Overview (audience in
   plain words, timing, limits), Activity (decision log, loaded only when opened), Settings (edit).
   One summary banner at the top if any service rule uses a marketing template, not one warning per card.
3. **Human formatting everywhere**: dates "3 Dec 2026", times "9:00 am", recipients "Student / Parent", hide
   `any`, trim template titles, show template titles never keys.
4. **Charts without new dependencies**: plain SVG / CSS (bars, stacked bars, sparklines). If you believe a chart
   library is needed, don't add it; explain why in the PR and Chirag decides.
5. **Mobile first** at 375px: tiles 2-up, charts scroll or simplify, rows stack; tap targets ≥ 44px.
6. Keep Student journey, Messages / Find a person (`wa_v3_person`), Audiences, Templates, Broadcast, Calendar,
   Settings, Funnel. Merge or regroup tabs if it is clearer (e.g. Overview · Rules · Journey · Messages · Setup ▾).
7. Empty, loading and error states on every section.

## Hard limits (unchanged)
UI only. Don't touch `supabase/**`, `src/app/api/**`, `src/lib/supabase/*`, `src/proxy.js`, `src/app/admin/actions.js`.
No new dependencies. Need data no RPC/table gives? **Stop and describe it in the PR**; Claude builds it.
Plain, friendly English. Update `docs/WHATSAPP-MANUAL.md` to match.

## Done when
- Screenshots in the PR at 375px and 1280px of Overview, Rules list, a rule's detail, Messages.
- `npm run lint`, `npm test`, `npm run build` green, results pasted. List what was not tested.
