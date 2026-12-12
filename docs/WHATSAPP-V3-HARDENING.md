# WhatsApp V3: production hardening + dynamic parent reports

Migration `supabase/migrations/20261213000001_wa_v3_hardening.sql` (**applied to live on 2026-12-07**, live ledger
version `20261207133014`, name `wa_v3_hardening`; see "Live status" below). Rollback:
`docs/rollback/20261213000001_wa_v3_hardening_down.sql` (tested: restores byte-identical function sources).
Tests V901–V941 in `supabase/tests/studio_test.sql`.

Live function sources were compared with the repo before building (md5 of `wa_v3_tick`, `wa_v3_enqueue`,
`wa_dispatch`, `wa_rule_block`, `wa_student_field`, `wa_render_params`, `wa_on_purchase`: identical).

## 1. Root causes (what was wrong, where)

| # | Problem | Cause |
|---|---|---|
| P0-1 | Payment receipt can show the wrong amount | Live rule "Enrolled — Payment confirmation" maps `{{2}}` to the **literal text `499`**, and it runs on `enrolled` (course access), so a ₹299 payment, a manual unlock or a free key all get "₹499". The `field:amount` / `field:receipt` fillers (`wa_student_field_base`) read the student's *latest* claimed purchase, else the latest **payment attempt** (could be a failed order id). |
| P0-2 | Guest payment confirmations can be lost | `wa_v3_tick` passes `student = null` when the purchase isn't claimed yet; `wa_v3_enqueue` skips it ("Not in the audience") and the rule's event cursor moves on for good. |
| P0-3 | Delayed rules judged at the wrong time | `wa_v3_enqueue` called `wa_rule_block` (audience, conditions, stop rules) when the event happened, even for "2 days after" rules. A rule whose condition only becomes true later was never queued. |
| P0-4 | Weekly once-per-module reports | `wa_v3_tick` passes `p_module = null` for daily/weekly rules, so `once_per_module` deduped on `m-` = one message per person **forever**. |
| P0-5 | 89.9 % counted as "watched", 0.4 % as "not started" | `journey_module_pct` rounds to a whole number. |
| P0-6 | Live config bug | "Parent — M1 Watched" condition is `video % > 90 AND video % = 90`: can never be true, **that rule has never sent**. There was no `≥` operator. |
| P1-1 | Conversion offers overlap | No cross-rule exclusion: generic + Module 0 offers can both go to one student. |
| P1-2 | Prices | Checkout (`/api/create-order`) charges `courses.price_inr` (or a coupon) and ignores `schools.price_inr`; WhatsApp `school_price` reads `schools.price_inr` raw and ignores offer expiry. Four conversion rules map the price to the literal `499`. |
| P1-3 | Campaign name with a tab | Live template campaign is `"\tbt_enroll1_kn"` (leading tab). The validation trigger only fired on body/params changes. |
| P1-4 | Expired Module 1 unlock | Queued 07 Dec 17:49 IST with due = the unlock moment (06 Dec 10:00 IST). Expiry counts from due, so it expired before its first try. Late catch-up messages were queued already expired. |
| P1-5 | Monday report "queued for Tuesday" | (a) slot bug fixed in `20261212000008`; (b) `wa_delay` overwrote `due_at` with the retry time, so History showed the cap/school-hours retry as the scheduled time, and each delay pushed expiry later (no hard limit). |
| P1-6 | Test mode didn't show real decisions | `wa_dispatch` returned to the old sender before any v3 re-check when `test_send` (always true in test mode). |
| P2 | Monitoring | No cost, accepted-vs-delivered, per-rule/school/student view, or specific "missing value" reason ("Check template mapping"). |

## 2. What changed

- **Event payment fillers** `field:pay_amount` / `field:pay_ref`: the purchase referenced by the triggering
  `payment_success` event (`wa_event_payment`). Null (→ message blocked "Blank value for {{n}}") when the purchase is
  revoked, free/₹0 or has no reference. Never a fallback. One confirmation per purchase (event unique + `once_per_event`).
- **Parked events** `wa_event_waits`: a person event with no student or lead yet waits up to 24 h for the link, then is
  logged "No student linked within 24 hours". Cursor behaviour unchanged.
- **Deferred evaluation**: a message due more than 5 min later is queued after only the permanent checks (rule off,
  test/duplicate account, opted out). Audience, payment, progress, stop rules and template are checked at send time.
- **Dispatch** (`wa_dispatch`): re-check, then **re-fill values at send time** (price, progress, this payment) for the
  stored module, header file, and a specific reason if anything is blank or missing.
- **Dynamic module rules**: `automation_rules.module_source = 'current'` → each student's current module from the batch
  schedule (`wa_current_module`, unchanged) is resolved when queued and stored in `message_queue.module`. All fillers and
  "current module" conditions use that same module. If the batch moves on before sending → cancelled (never relabelled).
- **No-repeat groups**: `automation_rules.dedupe_group` + `message_queue.group_key` (student or lead id, `:m<module>`
  for module rules, role) with a unique index on live rows (queued/sending/sent) = at most one per group, enforced by the
  database (concurrency-safe). Failed/skipped rows don't count. Higher priority replaces a waiting lower one; once sent,
  others are skipped with a reason. If progress changes before sending, the **same row** switches to the sibling report
  whose conditions now hold.
- **Exact video %** (`wa_module_pct_exact`, null = module has no video) for the `video_pct` condition. New fillers:
  `field:module_number`, `field:module_video` (number that agrees with the category: 0.5 → 1, 89.9 → 89),
  `field:watched_pct` (with %), `field:quiz_result` (`8/10 (passed)`, `Not attempted`, `No quiz`),
  `field:assignment_result` (`Not submitted`, `Pending review`, `Evaluated: 7 marks`, `No assignment`), `field:price`.
  `field:watched` is unchanged. Rule header `module:thumbnail` = the module's picture.
- **Operators** `gte` / `lte` (`is at least` / `is at most`).
- **Pricing**: `checkout_price_inr(course, student)` = school price while its offer runs (no end date = always), else the
  course price, else null (blocked). Used by `/api/create-order`, `/unlock` and WhatsApp. **Today no school has a price,
  so checkout prices don't change.**
- **Expiry**: `intended_at` (never moved) and `expires_at` (intended + expiry hours; service messages at least 48 h).
  Delays move only `next_try`; a delay past `expires_at` skips "Expired: … after its expiry …". Late events past expiry are
  logged "Too late" instead of queued; "include people already past this point" sends catch-ups now.
- **Templates**: campaign names trimmed (tabs too) and checked for hidden characters on every save; existing names
  normalised. `wa_template_warnings` (in the catalog): typed prices, fixed-number mappings like `499`, latest-payment
  fillers, % twice/missing, unmapped blanks, missing header file. Switching a rule to Test/On refuses unmapped blanks,
  no campaign, payment fillers on non-payment rules, missing header file.
- **Studio**: rule editor gets "Module the message is about", "No-repeat group", "Use the module's picture", condition
  module "Current module (from the batch schedule)", `≥`/`≤`, and **Preview the whole group by student**
  (`wa_v3_module_preview`: student, school, batch, module + title, exact video %, report chosen, template + campaign, filled
  values, next run, eligible or skip reason; read-only). `wa_report(days)` gives the monitoring numbers (UI: Codex task).

## 3. After deploy: configuration (in Studio, each rule saved **Off**, then Test, then On)

### A. Three dynamic parent reports (Modules 2–5)
First create the three Utility templates in AiSensy (`bt_mod_notwatch`, `bt_mod_progress`, `bt_mod_watched`) with
blanks for: first name, module number, module title, video % (number; put `%` in the text), PDF, quiz, assignment.
Then Studio → WhatsApp → Templates: one template each, Kannada, Utility, map the blanks to
`{student_first}`, `field:module_number`, `field:module_title`, `field:module_video`, `field:pdf`, `field:quiz_result`,
`field:assignment_result` (only the ones the approved text uses, in its order).

Then three rules, identical except name/template/last condition:

| Setting | Value |
|---|---|
| Timing | Weekly · Mon · 09:00 |
| Audience | Enrolled Parents (saved audience) |
| Send to / Purpose / Priority | Parent / Learning / 85 |
| Module the message is about | Each student's current module (batch schedule) → frequency becomes once per module |
| No-repeat group | `parent_progress` (all three) |
| Message expiry | 48 h (so a cap delay to Tuesday still sends) |
| Conditions (all) | Enrolled is Yes · Current module is between 2 and 5 |
| Rule 1 "Module not started" | + Video watched % (Current module) is 0 |
| Rule 2 "Module in progress" | + Video watched % (Current module) is greater than 0 + is less than 90 |
| Rule 3 "Module watched" | + Video watched % (Current module) is at least 90 |

Check **Preview the whole group by student** before Test. No change is needed when a school or batch is added.

### B. Fix existing rules (needs your OK, each is a live change)
1. "Parent — M1 Watched": change the two video conditions to one: *Video watched % (Module 1) is at least 90*.
   Without this it never sends.
2. "Enrolled — Payment confirmation": event **Payment successful**, `{{2}}` → *Amount paid in THIS payment*.
   (Stops ₹499 receipts for ₹299 payments, manual unlocks and free keys.)
3. The four offers (`bt_enroll1`, `bt_m0_enroll`, `bt_enroll1_kn`, `bt_m0_enroll_kn`): price blank → *Course price now*;
   no-repeat group `student_offer` (student rules) / `parent_offer` (parent rules); give each Module 0 offer a higher
   priority than the generic offer in its group (e.g. M0 = 90, generic = 75) so a waiting generic offer is replaced.
4. Optional: `wa_settings.rate_marketing` / `rate_utility` (defaults ₹1.09 / ₹0.145).

### C. Later: Module 1 on the dynamic rules
The old M1 rules are "once per person", and the new group does not know what they sent. To retire them without
repeating a Module 1 report: on a week when **no batch is on Module 1** (check the group preview: nobody shows Module 1),
switch the three M1 rules Off and change "between 2 and 5" to "between 1 and 5". New batches then get Module 1 from the
dynamic rules. Nothing is replayed (scheduled rules never look back more than one day).

## 4. Rollout
1. Merge PR (Vercel deploys `/api/create-order` + `/unlock` + Studio; with no school prices nothing changes).
2. Chirag: "apply" → apply the migration (`wa_v3_hardening`), then verify function sources match the file.
3. Check Studio → WhatsApp still shows 12 active rules, History intact; `select public.wa_report(7)` works.
4. Do section 3B fixes (each its own save), then 3A in Test mode on a Monday, read the decisions log, then On.

Rollback: switch the three dynamic rules Off, then run the rollback file in one transaction. Columns/data stay.

## 5. Not done / risks
- **Delivered/read**: AiSensy Basic sends no delivery webhooks, so "sent" = accepted by the API (labelled as such).
- **Monitoring UI**: `wa_report` RPC only; the dashboard page is a Codex task.
- The legacy `wa_dispatch_v1` "Higher priority message" check (another higher-priority rule to the same number within
  1 h) still applies; a priority-85 report can hold back a lower-priority marketing message that hour. Left as is.
- 3 siblings on one parent number: 2 utility/day cap → the third report goes Tuesday 09:00 (needs the 48 h expiry).
- Manual purchases (`source = manual`) with a real amount are treated as real payments and confirmed.
- Not tested against the live database (only read-only checks): applying needs your "apply".

## 6. Live status (audit 2026-12-10)
Checked against the live database and AiSensy, read-only.

**Applied migrations** (live ledger version → repo file):
- `20261207133014 wa_v3_hardening` → `20261213000001_wa_v3_hardening.sql`
- `20261207140315 wa_logged_in_real` → `20261214000001_wa_logged_in_real.sql`
- `20261206163805 wa_enrolled_rules_on_access`, `20261208150307 wa_late_unlock_optout_offers`,
  `20261209072258 wa_payment_lead_fallback` were applied live without a repo file; recorded in
  `20261217000002_wa_live_only_changes.sql` (idempotent: re-running it on live changes nothing).

**Section 3B rule fixes, as found live:**
1. "Parent — M1 Watched": **done** (video % Module 1 ≥ 90; 89.9 excluded, 90 and 95 included).
2. "Enrolled — Payment confirmation": **done** (event Payment successful; `{{2}}`/`{{3}}` = amount and payment ID of
   THIS payment). The 4 receipts since then match their purchase. One receipt on 2026-12-07, sent before the fix,
   showed ₹499 with no purchase behind it (a manual unlock).
3. Offers: no-repeat groups `student_offer` / `parent_offer` set; price → *Course price now* on all four. The two student
   offers are switched off (offers go to parents only).

**Rule/template edits done 2026-12-11/12 (Chirag):**
- "Free — M0 Video Reminder": `{{2}}` filler `module_video@0` → `watched_pct@0`, so it reads "watched 65% of Module 0".
- "Conversion — M0 Watched Parent": video % > 89 → ≥ 90, like every other rule.
- Audiences "Enrolled" and "Logged In": date cutoffs removed (cover all students; event rules only act on new events).

**Still open:**
- Student offer rules `v3_d31f4a34d6` / `v3_b7d3053575` are On; a student without an own number gets them on the
  parent's number in English (parent may also get the Kannada offer). Chirag to keep or switch Off.
- AiSensy language labels disagree with the text for `bt_start` (labelled Kannada, English text) and `bt_m1_watched`.

**Fixed in code, migration `20261217000001_wa_send_what_was_decided.sql` (PR #310, applied 2026-12-11):** the sender now sends the
campaign, values and media `wa_dispatch` decided (before: what it had claimed, so a switched 0% → 95% report went out
as 0%); the audience preview uses the send-time matcher (live it missed 2 reachable students in 3 audiences); the
48-hour forecast lists every time of a rule; the queue list caps overdue and upcoming separately and says when it is cut.
