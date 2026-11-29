# WhatsApp Studio implementation status

Updated 30 November 2026. This is a development build, not a completed rollout of every requirement in WHATSAPP-TEMPLATES.md. No live database migration or real WhatsApp send was performed.

## Implemented in this branch

- Four Studio tabs for automations, broadcasts, saved audiences, and templates with history.
- Create, edit and copy saved audiences, inspect eligible recipient counts and sample names, and use saved audiences in custom rules. Existing rules follow edits to their saved audience.
- One-time broadcasts, daily/weekly/monthly schedules, additional course events, cancellation, rule duplication, test-only delivery, priority and expiry controls.
- Approved message copies, ordered variable mappings, language fallbacks, character limits, header uploads, and separate headers for a rule or broadcast.
- Broadcast preview using a real audience member, through the same variable resolver as the queue. An unresolved event-specific value blocks the broadcast preview until a suitable field mapping is chosen.
- Test sends to the configured test number. Queued test messages remain marked TEST even if global test mode later changes.
- Send-time audience checks, parent do-not-contact checks, test/duplicate exclusions, daily marketing limit, a shared 40-dispatch-per-minute limit, quiet hours, and delayed retries. Custom messages preserve their original due time for expiry.
- Provider response storage, history filters for automation/template/school/status, and bounded response display.

The implementation extends the existing `automation_rules` table and sender. It does not create a second competing rules table.

## Remaining implementation work

- Convert the existing built-in course journey into fully editable rules. Those starter timings and conditions still use the existing journey engine. Several existing template mappings still use its event positions.
- Complete the condition/stop-condition builder, once-per-person versus per-event limits, maximum send counts, optional time-of-day after an event, and multi-day weekly scheduling.
- Complete the full audience filter library, both-recipient paired templates, tag/language editing on people, detailed people lists, and excluded-recipient reason counts.
- Add the remaining event sources, including first login, lead stage changes and generic module-completion events.
- Complete all starter segments and data-driven starter rules, rule-level real-person previews, today's counts and editable global default hours.
- Verify per-student certificate/header selection. Current headers are configured at template/rule/broadcast level; do not use one student's certificate as a shared header.
- Verify the one-minute scheduler configuration and separately review the OTP integration requested by the specification.

These gaps mean the branch should not yet be described as the full specification being finished or ready for live use.

## Checks and limits

- Node unit tests pass, including redirected test sends, fail-closed dispatch checks and provider-response redaction.
- ESLint has no errors. Three existing warnings remain in onboarding and payment components.
- A webpack production build passes using temporary local font responses because Google font downloads failed in this environment. This does not verify the production font download.
- All migrations apply to a temporary PGlite database. The SQL suite is exercised with a temporary noon-IST test clock. The existing W25 incremental-sync assertion fails on both the original branch and this branch. This is not a fully green PostgreSQL integration run.
- `npm run test:db` cannot run here because `psql` is missing. The PGlite check supplements, rather than replaces, the required native PostgreSQL check before release.
- Browser checks use a local fake Supabase service. All four tabs render at 375px without horizontal overflow or JavaScript page errors. Audience editing and the broadcast preview/test-button flow were exercised. This does not prove delivery through AiSensy or production authentication.

## Rollout prerequisites

Finish the remaining implementation and native database tests first. Review the migration and deploy it together with the new sender code, which requires its new RPCs. Applying the migration to the live database requires the owner's explicit approval under AGENTS.md.

Keep test mode enabled initially. Confirm the test number, approved live AiSensy campaigns, correct header files and actual scheduler. A real end-to-end test must be checked before any family-facing rule is enabled. The migration does not create or approve campaigns in AiSensy and does not change hosting settings.
