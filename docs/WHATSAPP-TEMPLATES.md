# Beyond Tatva WhatsApp automation: build spec for the LMS (v2, 29 Nov 2026)

Paste this whole file into Claude Code. **Build a flexible engine, not hardcoded messages.** Templates, audiences and rules are DATA that Chirag edits in Studio without code changes. The templates and rules listed later are only the starting set (seed data), not fixed logic. Live database changes still need Chirag's "apply".

## 0. Principles
1. **Nothing rigid.** No template key, variable order, audience or timing is written in code. Everything comes from 3 tables that Studio edits: `wa_templates`, `wa_segments`, `wa_rules`. A new or changed AiSensy template needs no deploy.
2. **Automatic.** A scheduler (cron every 1 minute) evaluates every rule that's On and every scheduled broadcast, queues what's due and sends it. Chirag sets things up once and doesn't press Send each time.
3. **Simple to use.** Plain words, few fields, sensible defaults and a live preview everywhere. Mobile-friendly.
4. **Safety is NOT customizable** (always on, in code): Do not contact, AiSensy opt-out, test/duplicate accounts never messaged, parent DNC silences the student too (minors), dedupe (one send per person per rule per event), and the send window default 09:00–20:59 IST (editable per rule, but it can never go outside 08:00–21:00). Also a max of N marketing messages per number per day (default 2, editable in Settings), and the send button stays disabled until the param count matches the template.
5. The message text lives in AiSensy (Meta-approved). The LMS stores a read-only copy of the body for preview, plus the variable mapping.

## 1. Data model
**wa_templates** (one row per AiSensy template; add, edit or archive in Studio)
- key (= AiSensy template name), campaign (AiSensy API campaign name, default = key), language (en/kn), category (marketing/utility/authentication), audience_role (student/parent/any), header_type (none/image/video/document), header_media_url (upload or URL; can be overridden per send), body_preview (pasted text), buttons_preview, active.
- variables: an ordered list of up to 10 (Meta allows more; current templates use ≤3). Each item = { field: one of the Field Library keys below, or "custom text", or "set when sending", fallback_en, fallback_kn, max_len }.
- Validation: the number of variables must equal the count of {{n}} in body_preview, otherwise saving is refused.

**Field Library** (a fixed list of LMS fields the picker offers; new ones added in code once, reused everywhere):
student first name, parent name, school, grade, section, batch name, batch start date, next module no, next module title, next module date, current module no/title/blurb, module video %, what's left (quiz/assignment), Module 0 status line, AI points, rank in batch, quizzes passed, assignments submitted, classmates finished, payment amount, receipt id, invite code, course link, days since sign-up, custom text, set when sending (asked in the send form, e.g. offer price).

**wa_segments** (saved audiences; filters combined with AND, each filter can hold several values = OR)
- Filters: person (student / parent / both); school; batch (school batch or weekly batch); source (workshop lead, website lead, LMS sign-up, school key, referral); stage (lead, signed up, Module 0 started, Module 0 done, paid, course active, course done); language; grade; signed up between dates; last active more/less than N days; module progress (module X done / not done); tags (free tags Chirag adds on leads or students).
- Always excluded (can't be turned off): DNC, opted out, test, duplicate, no WhatsApp number.
- The UI shows the live count "N people (X students, Y parents)" and a sample list of 5 names.
- Pre-built segments to seed: "Workshop leads – <school>", "Signed up, not paid", "Paid – Batch <x>", "Module 0 done, not paid", "Parents of active students", "Course finished".

**wa_rules** (automations; create, edit, duplicate, toggle)
- name, template, segment, recipient (student / parent / both, using the paired _s/_p templates), status On/Off/Test.
- trigger, one of:
  - **event:** signed up, first login, Module 0 started/finished, quiz passed, assignment submitted, payment captured, access granted, module released, module completed, course completed, lead created, lead stage changed, newsletter uploaded
  - **time after event:** e.g. sign-up + 1 day at 18:00
  - **schedule:** a date and time once, or repeating weekly (days + time) or monthly
  - **daily check:** at a time, everyone in the segment who matches the condition
- delay (minutes/hours/days), at time of day (optional), send window (default 09:00–20:59).
- condition (optional, same filter builder as segments, checked at send time), e.g. "still not paid", "module video < 90%".
- stop when (optional): the person leaves the segment, a condition becomes true (e.g. paid), or after N sends.
- limits: once per person (default), or once per event (e.g. per module), or max N times.
- priority (when two rules hit the same person within an hour, send only the higher one).

**Broadcasts** = a one-off rule with a schedule trigger. "Send now" = schedule for now. They can be scheduled for a date and time and cancelled before then.

## 2. How sending works
1. The scheduler (every 1 min) runs each On rule: finds people due (trigger + delay + condition + segment), builds params from the template variable mapping (field → value → fallback → clean: trim, max_len, no newlines/tabs/4+ spaces, never empty) and inserts into message_queue with dedupe key = rule + person + event id.
2. Safety checks run at queue time and again at send time.
3. The sender claims up to 40 rows a minute, inside the send window only, and calls AiSensy (§5). Late rows (more than 24 h past due, editable per rule) are dropped as "Expired".
4. Every row keeps: rule, template, person, phone, params, media, status, AiSensy reply, timestamps.

## 3. Admin UI (Studio → WhatsApp). 4 tabs, keep it simple
1. **Automations:** a list of rules as sentences, "When <trigger> + <delay> → send <template> to <segment> (stop when <x>)", with an On/Off/Test toggle, sends in the last 7 days and an Edit button. "New automation" is a single form with the same sentence built from dropdowns and a live preview with a real person's values. Duplicate and delete included.
2. **Broadcast:** pick template → pick segment (or build a quick one: school + stage) → fill "set when sending" fields and media → preview + "N will get it (X skipped and why)" → Send test to me → Send now / Schedule (date + time). A list of scheduled broadcasts with Cancel.
3. **Audiences:** saved segments with live counts, a New segment builder, and a "view people" list (first name, school, batch, stage).
4. **Templates & History:**
   - Templates: add or edit a template (paste the AiSensy name + body, pick the field and fallback for each {{n}}, upload the header), with a "Check with AiSensy" button that sends a test to me.
   - History: table and filters (rule, template, school, status), today's counts on top, and Retry for failed rows.
- **Settings card:** AiSensy key set (yes/no), test mode + my test number, default send window, marketing cap per day.
- Don't overload it: no charts beyond counts, no free-text messaging outside templates (WhatsApp policy).

## 5. AiSensy connection
- Endpoint: POST https://backend.aisensy.com/campaign/t1/api/v2. Body: { apiKey, campaignName, destination: "91XXXXXXXXXX", userName: first name, templateParams: [..exactly N strings..], media: {url, filename} for template headers, tags: [school, stage], attributes: {student, school, grade} }.
- One API campaign per template, named like the template key by default (editable in wa_templates.campaign) and Live in AiSensy.
- Media headers: store the file URL per template (overridable per rule or broadcast) (Supabase storage, public https) and always send `media` for header templates (j_welcome_s PDF, j_enrolled_s PDF, j_module_open_s thumbnail, j_course_done_s certificate, broadcasts).
- Secrets: AISENSY_API_KEY in Vercel env only. Never in the repo, the logs or the UI.
- Sender: a cron every 1 minute (/api/automations/run). Claims up to 40 queued rows, sends them, marks each sent or failed with the AiSensy reply (first 200 chars). It retries failures 3 times (after 5 min, 30 min, then next morning), then gives up as Failed.
- Opt-out: when AiSensy replies that the user opted out or unsubscribed, mark the number Do not contact in the LMS and the Leads Tracker and stop all queued rows for that number. A parent replying STOP is handled the same way once a webhook exists (AiSensy Basic has no webhook, so sync manually from AiSensy weekly).
- Errors to handle: wrong param count (log the template key and fix the mapping; don't retry), campaign not live (show a red banner in Auto-send), invalid number (mark it, don't retry), rate limit 429 (back off and retry next tick).
- **Test mode** (Settings switch): every send goes only to "my test number" with the real params, and the history row is tagged TEST. Use it before switching any rule On.
- Login OTP is separate: Supabase Send-SMS hook → AiSensy campaign on the approved `otp` Authentication template (env AISENSY_OTP_CAMPAIGN). Keep its own rate limit (1/min, 5/hour).

## 6. Done means
- Unit tests: param building from the mapping (count matches the template, fallbacks, cleaning); segment filters and the always-excluded rule; trigger timing incl. the send window and expiry; dedupe; marketing cap; priority; test mode routes only to the test number.
- A test-mode end-to-end run: create a rule in the UI (no code), send to the test number, then switch it On.
- Migration seeds the templates (§A), segments (§1) and starter rules (§B) below, all OFF.
- docs/WHATSAPP-TEMPLATES.md matches this file. Use "AI points" everywhere (never XP).

---
# SEED DATA (starting set, all editable in Studio)

## A. Starting templates and their variable mapping
### A1. Field fallbacks used by the seed templates
| Token | LMS source | Fallback if empty |
|---|---|---|
| first name | first word of profiles.full_name, title-cased, max 20 chars | "friend" (EN) / "ನಿಮ್ಮ ಮಗು" (KN) |
| module no | chapters.position (paid modules 1–5) | "next" |
| module title | chapters.title | "the new module" |
| what they learn | chapters.blurb, max 60 chars | the module title |
| date | the student's next module release, "Sun 6 Dec" format (EN) | "this Sunday" |
| status line | from the Module 0 state (see §2) | the "none" line |
| what's left | "the quiz", "the assignment" or "the quiz and the assignment" | "the quiz and the assignment" |
| amount | payment amount in ₹, no decimals | omit message if missing |
| receipt | Razorpay payment id | omit message if missing |
| AI points | student_xp total | "0" |
| quizzes passed | count of distinct passed quizzes | "0" |
| classmates | count of same-school students who finished that module | skip the Thu nudge if < 3 |
| school | schools.name (broadcasts only) | "ನಿಮ್ಮ ಶಾಲೆ" |
| price | offer / value set by Chirag in the broadcast form (numbers only, no ₹) | required field |

Clean every value: trim it, cut it to 60 chars, remove newlines, tabs and 4+ spaces in a row (Meta rejects them), and never send an empty string.

### A2. Template → variables (keys = AiSensy template name = API campaign name)
Category: M = Marketing, U = Utility. Header: what the API campaign must carry.

| Key | Cat | Header | {{1}} | {{2}} | {{3}} |
|---|---|---|---|---|---|
| bt_workshop_thanks | M | IMAGE (workshop photo, chosen when sending) | first name | school | – |
| bt_courseprice (approved name, no 2nd underscore) | M | VIDEO | first name | offer price | full value |
| bt_offer_ends | M | – | first name | offer price | full value |
| bt_newsletter_s / _p | U | – | first name | newsletter title | – (ON HOLD: Chirag rewrites) |
| j_welcome_s | M (Meta set it) | DOCUMENT: Module 0 PDF | first name | – | – |
| j_welcome_p | M | – | first name | – | – |
| j_follow1_s / _p | M | – | first name | status line (EN / KN) | – |
| j_follow2_s | M | – | first name | status line | – |
| j_follow2_p, j_follow3_s, j_follow3_p | M | – | first name | – | – |
| j_enrolled_s | M (approved as Marketing) | DOCUMENT: course guide PDF | first name | date Module 1 opens | – |
| j_enrolled_p | U | – | first name | amount | receipt |
| j_quest_s | U | – | first name | next step (status line) | date Module 1 opens |
| j_module_open_s | U | IMAGE: module thumbnail | first name | module no | module title |
| j_module_open_p | U | – | first name | module no | what they learn |
| j_module_done_s | U | – | first name | finished module no | next module title |
| j_module_done_p | U | – | first name | finished module no | next module no |
| j_nudge_tue_s, j_nudge_sat_s | U | – | first name | module no | – |
| j_nudge_thu_s | U | – | first name | module no | classmates |
| j_pending_tue_s, j_pending_thu_s | U | – | first name | module no | what's left |
| j_parent_digest_p | U | – | first name | module no | one line: "ವೀಡಿಯೊ ✅ \| ಕ್ವಿಜ್ ⏳ \| ಅಸೈನ್‌ಮೆಂಟ್ ⏳" (✅ done, ⏳ pending) |
| j_course_done_s | U | IMAGE: certificate | first name | quizzes passed | AI points |
| j_course_done_p | U | – | first name | quizzes passed | assignments handed in |
| j_review_s / _p | U | – | first name | – | – |
| j_referral_s | M | – | first name | invite code | – (keep OFF) |

Status lines (j_follow1/2, j_quest), chosen by Module 0 state:
- none: EN "Module 0 takes just 30 minutes. Start today." / KN "Module 0 ಕೇವಲ 30 ನಿಮಿಷ. ಇಂದೇ ಶುರು ಮಾಡಲಿ."
- part: EN "You're {{pct}}% into Module 0. Finish it today." / KN "Module 0 ಅರ್ಧ ಮುಗಿದಿದೆ. ಇಂದು ಪೂರ್ಣಗೊಳಿಸಲಿ."
- watched (quiz left): EN "Module 0 watched. Take the quiz." / KN "Module 0 ನೋಡಿದ್ದಾರೆ. ಕ್ವಿಜ್ ಬಾಕಿ ಇದೆ."
- done: EN "Module 0 done. You're ready for the full course." / KN "Module 0 ಪೂರ್ಣ. ಪೂರ್ಣ ಕೋರ್ಸ್‌ಗೆ ಸಿದ್ಧ."

## B. Starter automations (IST; each becomes one wa_rules row, all OFF until Chirag turns it on)
| Rule | Trigger and time | Only if | Stop when |
|---|---|---|---|
| j_welcome_s + _p | 1 min after the first login / sign-up | no course access | – |
| j_follow1_s + _p | sign-up day +1, 18:00 | still no access | paid, or DNC |
| j_follow2_s + _p | sign-up day +3, 18:00 | still no access | same |
| j_follow3_s + _p | sign-up day +6, 18:00 | still no access | then nothing more, ever |
| j_enrolled_s | 1 min after course access is granted | – | – |
| j_enrolled_p | 1 min after a captured payment | access came from a payment | – |
| j_quest_s | access day +1, 18:00 | before Module 1 opens | – |
| j_module_open_s + _p | the student's module release (Sunday 10:00, per school batch) | previous module not fully done | – |
| j_module_done_s + _p | same time, instead of module_open | previous module video ≥90% + quiz passed + assignment submitted | – |
| j_nudge_tue_s / thu_s / sat_s | release +2d / +4d / +6d at 18:00 | that module's video < 90% | video ≥ 90% |
| j_pending_tue_s / thu_s | Tue / Thu 18:00 | video ≥ 90%, quiz or assignment left | all done |
| j_parent_digest_p | 19:00 daily | the student finished something today | max 1 per day |
| j_course_done_s + _p | as soon as every paid lesson is complete | – | – |
| j_review_s + _p | course done +1 day, 18:00 | – | – |
| j_referral_s | course done +3 days, 18:00 | rule ON (keep OFF) | – |
If a nudge and a pending message would both fire for the same module on the same day, send only one. Due messages missed during quiet hours go out at 09:00, but drop any that are more than 24 h late.

Starter broadcasts (scheduled per school from the Broadcast tab, e.g. set all three right after a workshop):
- T1 bt_workshop_thanks: workshop evening. T2 bt_courseprice: next day 08:00. T3 bt_offer_ends: day 2, 18:00.
- Audience = leads of the chosen school with a parent phone, excluding paid, Do not contact and opted out.


## C. Exact approved template text
```
===== bt_workshop_thanks =====
ಇಂದು ನಿಮ್ಮ ಮಗು ಭವಿಷ್ಯವನ್ನು ನೋಡಿತು!
{{2}} ಶಾಲೆಯಲ್ಲಿ ನಡೆದ Beyond Tatva AI ಕಾರ್ಯಾಗಾರದಲ್ಲಿ {{1}} ಭಾಗವಹಿಸಿದರು.
ಮುಂದಿನ ದಿನಗಳಲ್ಲಿ ಓದು, ಕೆಲಸ ಎಲ್ಲವೂ AI ಜೊತೆಗೇ. ಈಗ ಕಲಿಯುವವರು ಮುಂದೆ, ಕಾಯುವವರು ಹಿಂದೆ.
📚 ಸ್ಮಾರ್ಟ್ ಓದು, ಹೆಚ್ಚು ಅಂಕ
🎨 ಪೋಸ್ಟರ್, ವೀಡಿಯೊ, ವೆಬ್‌ಸೈಟ್ ತಾವೇ ಮಾಡುವುದು
💼 ಭವಿಷ್ಯದ ಉದ್ಯೋಗದ AI ಕೌಶಲ್ಯ
🏠 ಮನೆಯಿಂದಲೇ, ಯಾವ ದಿನ ಬೇಕಾದರೂ. ಮಾಹಿತಿ: beyondtatva.in
– Beyond Tatva ತಂಡ
Buttons: URL: “ಈಗಲೇ ಸೇರಿ” → https://learn.beyondtatva.in/unlock | Quick Reply: “ಆಸಕ್ತಿ ಇದೆ” | Quick Reply: “ಆಸಕ್ತಿ ಇಲ್ಲ” | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448

===== bt_course_price =====
ಶುಭೋದಯ! {{1}} ಗೆ 5 ವಾರಗಳಲ್ಲಿ ಸಿಗುವ 6 ಸೂಪರ್‌ಪವರ್‌ಗಳು:
✅ AI ಪರಿಚಯ (ಉಚಿತ)
📚 ಓದಿಗೆ AI
🎨 ಸೃಜನಶೀಲತೆ
💡 ಲೈಫ್ ಹ್ಯಾಕ್ಸ್
🛠️ ವೆಬ್‌ಸೈಟ್/ಆಪ್ ನಿರ್ಮಾಣ
💰 ಗಳಿಕೆ
📰 AI ಪ್ರತಿದಿನ ಬದಲಾಗುತ್ತಿದೆ, ಕೋರ್ಸ್ ನಂತರವೂ ಮಾಸಿಕ AI ನ್ಯೂಸ್‌ಲೆಟರ್.
ಮೌಲ್ಯ ₹{{3}} → ಕಾರ್ಯಾಗಾರದ ಬೆಲೆ ಕೇವಲ ₹{{2}} (48 ಗಂಟೆ ಮಾತ್ರ)
Buttons: URL: “ಈಗಲೇ ಸೇರಿ” → https://learn.beyondtatva.in/unlock | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448 | Quick Reply: “ಆಸಕ್ತಿ ಇಲ್ಲ”

===== bt_offer_ends =====
⏰ ಟಿಕ್ ಟಿಕ್... ಕೆಲವೇ ಗಂಟೆಗಳು ಬಾಕಿ!
{{1}} ಗೆ ಕಾರ್ಯಾಗಾರದ ವಿಶೇಷ ಬೆಲೆ ಇಂದು ರಾತ್ರಿ ಮುಗಿಯುತ್ತದೆ.
ಮೌಲ್ಯ ₹{{3}} | ಇಂದು ₹{{2}} | ನಾಳೆಯಿಂದ ಪೂರ್ಣ ಬೆಲೆ
ನಾಳೆ ಬೆಳಿಗ್ಗೆ "ಅಯ್ಯೋ, ಮರೆತುಬಿಟ್ಟೆ" ಅನ್ನಬೇಡಿ.
Buttons: URL: “ಈಗಲೇ ಸೇರಿ” → https://learn.beyondtatva.in/unlock | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448 | Quick Reply: “ಆಸಕ್ತಿ ಇಲ್ಲ”

===== bt_newsletter_s =====
📰 Fresh from the AI world, {{1}}: {{2}}
Buttons: URL: “Read now” → https://learn.beyondtatva.in/activities | Phone Number: “Call us” → +917337645448

===== bt_newsletter_p =====
📰 {{1}} ಗಾಗಿ ಈ ತಿಂಗಳ Beyond Tatva AI ನ್ಯೂಸ್‌ಲೆಟರ್: {{2}}
Buttons: URL: “Read now” → https://learn.beyondtatva.in/activities | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448

===== j_welcome_s =====
Hi {{1}}, welcome to Beyond Tatva! 🎉 Your free Module 0 is unlocked. Watch it, take the quiz, and keep the attached guide handy.

This is just the start of AI Superpowers: 5 more modules on studying smarter, creating posters and videos, life hacks, building websites and apps, and earning with AI.
Buttons: URL: “Watch Module 0” → https://learn.beyondtatva.in/course | URL: “Join now” → https://learn.beyondtatva.in/unlock | Phone Number: “Call us” → +917337645448

===== j_welcome_p =====
ನಮಸ್ಕಾರ! 🙏 {{1}} ಇಂದು Beyond Tatva ಗೆ ಲಾಗಿನ್ ಆಗಿ ಉಚಿತ Module 0 ಆರಂಭಿಸಿದ್ದಾರೆ. ಅವರ ಪ್ರಗತಿಯನ್ನು ನಾವು ನಿಮಗೆ ತಿಳಿಸುತ್ತೇವೆ.

ಪೂರ್ಣ AI Superpowers ಕೋರ್ಸ್‌ನಲ್ಲಿ ಇನ್ನೂ 5 ಮಾಡ್ಯೂಲ್: ಸ್ಮಾರ್ಟ್ ಓದು, ಸೃಜನಶೀಲತೆ, ಲೈಫ್ ಹ್ಯಾಕ್ಸ್, ವೆಬ್‌ಸೈಟ್/ಆಪ್ ನಿರ್ಮಾಣ ಮತ್ತು ಗಳಿಕೆ. – Beyond Tatva ತಂಡ
Buttons: URL: “ಈಗಲೇ ಸೇರಿ” → https://learn.beyondtatva.in/unlock | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448

===== j_follow1_s =====
Knock knock. 🚪 Who's there? Your future self, asking why you haven't levelled up yet, {{1}}.
{{2}}
Buttons: URL: “Join now” → https://learn.beyondtatva.in/unlock | Phone Number: “Call us” → +917337645448

===== j_follow1_p =====
ನಿಮ್ಮ ಮಗು AI ಪ್ರಪಂಚದ ಬಾಗಿಲಲ್ಲಿ ನಿಂತಿದೆ! 🚪 {{1}} ಸ್ಥಿತಿ: {{2}}. ಒಂದು ಹೆಜ್ಜೆ ಮುಂದೆ ಇಡಲು ಪ್ರೋತ್ಸಾಹಿಸಿ.
Buttons: URL: “ಈಗಲೇ ಸೇರಿ” → https://learn.beyondtatva.in/unlock | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448

===== j_follow2_s =====
Real talk, {{1}}. 🎯 Right now someone your age is using AI to finish a week of notes in 10 minutes. The gap starts small and grows fast.
{{2}}
Buttons: URL: “Join now” → https://learn.beyondtatva.in/unlock | Phone Number: “Call us” → +917337645448

===== j_follow2_p =====
ಒಂದು ಸತ್ಯ: ಇಂದು AI ಕಲಿಯದ ಮಕ್ಕಳು ನಾಳೆ ಸ್ಪರ್ಧೆಯಲ್ಲಿ ಹಿಂದೆ ಉಳಿಯುತ್ತಾರೆ. 📉 ಹಳೆಯ ರೀತಿಯ ಓದು ಸಮಯ ವ್ಯರ್ಥ. {{1}} ಸ್ಮಾರ್ಟ್ ಆಗಿ ಕಲಿಯಲಿ.
Buttons: URL: “ಈಗಲೇ ಸೇರಿ” → https://learn.beyondtatva.in/unlock | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448

===== j_follow3_s =====
Last ping from us, {{1}}. 👋 Your seat in AI Superpowers is still saved. Grab it before the batch fills up.
Buttons: URL: “Join now” → https://learn.beyondtatva.in/unlock | Phone Number: “Call us” → +917337645448

===== j_follow3_p =====
{{1}} ಗೆ ಸೀಟು ಇನ್ನೂ ಕಾಯ್ದಿರಿಸಲಾಗಿದೆ. 🎟️ ಏನಾದರೂ ಪ್ರಶ್ನೆ ಇದ್ದರೆ ಒಂದು ಕರೆ ಸಾಕು.
Buttons: URL: “ಈಗಲೇ ಸೇರಿ” → https://learn.beyondtatva.in/unlock | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448

===== j_enrolled_s =====
🎉 You're IN, {{1}}! Welcome to the top 1% of students your age learning AI.
📘 Your guide is attached: modules, AI points, leaderboard, how it all works.
📅 Module 1 drops {{2}}. Watch any day after.
Buttons: URL: “Open course” → https://learn.beyondtatva.in/course | Phone Number: “Call us” → +917337645448

===== j_enrolled_p =====
ನಮಸ್ಕಾರ! ✅ {{1}} ಅವರ ನೋಂದಣಿ ಯಶಸ್ವಿ. ಪಾವತಿ ₹{{2}}, ರಸೀದಿ {{3}}. ಪ್ರತಿ ವಾರ ಪ್ರಗತಿ ವರದಿ ಕಳುಹಿಸುತ್ತೇವೆ. ನಂಬಿಕೆಗೆ ಧನ್ಯವಾದಗಳು!
Buttons: None | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448

===== j_quest_s =====
Quick quest, {{1}}: {{2}} ⚡ Module 1 is coming {{3}}, be ready.
Buttons: URL: “Open course” → https://learn.beyondtatva.in/course | Phone Number: “Call us” → +917337645448

===== j_module_open_s =====
🎬 New episode alert, {{1}}! Module {{2}} "{{3}}" just dropped. Watch any day this week, then finish the quiz and assignment to earn AI points and climb the leaderboard.
Buttons: URL: “Watch now” → https://learn.beyondtatva.in/course | Phone Number: “Call us” → +917337645448

===== j_module_open_p =====
📢 ಹೊಸ Module {{2}} ಬಿಡುಗಡೆ! ಈ ವಾರ {{1}} ಕಲಿಯುವುದು: {{3}}.
Buttons: None | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448

===== j_module_done_s =====
Boss level cleared! 🏆 Module {{2}} done, {{1}}. The next module "{{3}}" is live. Keep the streak
Buttons: URL: “Watch now” → https://learn.beyondtatva.in/course | Phone Number: “Call us” → +917337645448

===== j_module_done_p =====
ಅಭಿನಂದನೆಗಳು! 🎉 {{1}} Module {{2}} ಪೂರ್ಣಗೊಳಿಸಿದ್ದಾರೆ (ವೀಡಿಯೊ, ಕ್ವಿಜ್, ಅಸೈನ್‌ಮೆಂಟ್). ಹೊಸ Module {{3}} ಇಂದು ಬಿಡುಗಡೆ.
Buttons: None | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448

===== j_nudge_tue_s =====
Psst {{1}}... 👀 Module {{2}} is still waiting for you. 40 minutes, go!
Buttons: URL: “Continue” → https://learn.beyondtatva.in/course | Phone Number: “Call us” → +917337645448

===== j_nudge_thu_s =====
📊 {{3}} classmates have already finished Module {{2}}. You're one video away from catching up, {{1}}.
Buttons: URL: “Continue” → https://learn.beyondtatva.in/course | Phone Number: “Call us” → +917337645448

===== j_nudge_sat_s =====
⏰ Final whistle this week, {{1}}! Finish Module {{2}} today, a new module drops tomorrow.
Buttons: URL: “Continue” → https://learn.beyondtatva.in/course | Phone Number: “Call us” → +917337645448

===== j_pending_tue_s =====
Video ✅ Nice, {{1}}! Now the fun part of Module {{2}}: finish {{3}} to earn more AI points.
Buttons: URL: “Continue” → https://learn.beyondtatva.in/course | Phone Number: “Call us” → +917337645448

===== j_pending_thu_s =====
So close, {{1}}! 🔥 Just {{3}} left on Module {{2}}. Finish it and climb the leaderboard.
Buttons: URL: “Continue” → https://learn.beyondtatva.in/course | Phone Number: “Call us” → +917337645448

===== j_parent_digest_p =====
📊 ಇಂದು {{1}} ಅವರ ಪ್ರಗತಿ (Module {{2}}): {{3}}
Buttons: None | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448

===== j_course_done_s =====
🏅 ACHIEVEMENT UNLOCKED: AI Superheroes Graduate
{{1}}, you passed {{2}} quizzes and finished with {{3}} AI points.
You now use AI for studies, creativity, life and building. Your certificate is ready. Be proud.
Buttons: URL: “Get certificate” → https://learn.beyondtatva.in/certificates | Phone Number: “Call us” → +917337645448

===== j_course_done_p =====
🏅 ಹೆಮ್ಮೆಯ ಕ್ಷಣ!
{{1}} AI Superpowers ಕೋರ್ಸ್ ಯಶಸ್ವಿಯಾಗಿ ಪೂರ್ಣಗೊಳಿಸಿದ್ದಾರೆ: 5 ಮಾಡ್ಯೂಲ್, {{2}} ಕ್ವಿಜ್, {{3}} ಅಸೈನ್‌ಮೆಂಟ್.
ಓದು, ಸೃಜನಶೀಲತೆ ಮತ್ತು ಭವಿಷ್ಯಕ್ಕೆ ಬೇಕಾದ AI ಕೌಶಲ್ಯ ಈಗ ಅವರ ಕೈಯಲ್ಲಿದೆ.
Buttons: URL: “Certificate” → https://learn.beyondtatva.in/certificates | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448

===== j_review_s =====
One last quest, {{1}}: rate the course in 2 minutes ⭐
Buttons: URL: “Give feedback” → Paste your Google Form link | Phone Number: “Call us” → +917337645448

===== j_review_p =====
{{1}} ಅವರ ಕೋರ್ಸ್ ಬಗ್ಗೆ ನಿಮ್ಮ ಅಭಿಪ್ರಾಯ ನಮಗೆ ಮುಖ್ಯ 🙏
Buttons: URL: “Give feedback” → Paste your Google Form link | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448

===== j_referral_s =====
Final boss, {{1}}: bring your squad. 🤝 Share your invite code {{2}} with friends and climb to #1 on the leaderboard together.
Buttons: None | Phone Number: “Call us” → +917337645448

```
