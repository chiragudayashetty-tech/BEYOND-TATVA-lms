# Beyond Tatva LMS: project status

_Maintained by Claude (lead). Last updated: 2026-12-02. If this file and the code disagree, the code on `main` wins: tell Claude._

AI course for Grades 8–10 in Udupi. **Payments happen only in this LMS** (Razorpay on `/unlock`, live). The website
(beyondtatva.in, separate repo `BEYOND-TATVA-web`) markets and sends people here; it takes no money. Students sign in, watch weekly modules, take quizzes and
hand in assignments. Chirag runs everything from **Studio** (`/admin`).

## Live
- App: https://learn.beyondtatva.in (also https://beyond-tatva-lms.vercel.app; Vercel project `beyond-tatva-lms`, region **bom1** Mumbai)
- Database/auth: Supabase project `fpubcjcqpsjnafnmkkzo` (ap-south-1 Mumbai)
- Studio admins: `studio_admins` table (exact emails or `@beyondtatva.in`), edited only in the Supabase dashboard.

## Built and live
| Area | Notes |
|---|---|
| Login | (2026-11-14, branch `claude/festive-wright-wtxgmd`) Google; **email + mobile + password, no code**: sign-up asks for both (both stored on the Supabase user), sign-in with **either** + password (`signInWithPassword` with `email` or `phone`); email code as a fallback. `/api/auth/signup` creates the account (service role), refuses Studio/`@beyondtatva.in` addresses, 5 per IP per hour / 20 per day (`20261114000003`, applied 2026-11-14). Accounts are flagged `password_unverified`: the first Google / email-code / reset-link sign-in replaces that password (anti-squatting, `src/lib/password-accounts.js`). Forgot password is **automatic by email**: type the email or the mobile → `/api/auth/forgot` (mobile → account email via `email_for_phone`, 1/min 5/hour per number) emails a reset link → Profile → Password. **Needs Chirag: Resend SMTP + "Reset password" template (docs/login-setup.md step 5).** Backup: Studio → People → **New password** (temporary). Profile → Password sets/changes it. **Sign-in by mobile needs Supabase → Auth → Providers → Phone switched on** (Chirag; see docs/login-setup.md). WhatsApp codes come once Meta verification is done (DLT is SMS only). |
| Onboarding | One login per child: the student or a parent sets up the student account (parent WhatsApp required, child phone optional, consent tick). Teachers: teacher code. No parent accounts or codes. |
| Course | 1 course, Module 0 free (one fixed date) + paid modules, access via key/payment/admin. |
| Weekly batches | (2026-11-09) A student's batch = first Sunday 10:00 IST after they got course access; everyone before 15 Nov 2026 is Batch 1. Each paid module has a week (1–5) and opens on that batch Sunday. Batch 1 order: modules 1, 3, 2, 4, 5. Studio → Content shows each module's week and Batch 1 unlock date. | **School batches (2026-11-26, `20261126000002`, applied):** `schools.batch_start` set → every student of that school follows the school schedule whenever they joined (Module 1 at batch_start, then weekly by `batch_week`, no Batch 1 reorder); late joiners get what is already out. SVVN = Sun 29 Nov 2026 10:00 IST. Studio → **Races and batches** → School batches: set or clear each school's start (`admin_set_school_batch`, `20261126000003`, applied). **School required at sign-up** (same migration): a student must pick a school, give a school code or type one under Other. || Video | YouTube (tracked, with fallback), Drive/Vimeo/Bunny embeds, MP4. **Watched = 10-second parts really played** (2026-11-15, `20261115000002`, applied): the player sends played parts (`src/lib/watch.js`, a seek marks nothing), `save_progress(p_seen)` keeps them in `lesson_progress.seen`, caps new parts to real time, uses the player's real length (`video_seconds`), stores `watched_pct`; **complete at 90% of parts**. **Hardened 2026-11-15 (`20261115000008`, was `000006`, renumbered to avoid a clash; applied 2026-11-15 after "apply", live as `watch_tracking_hardening`):** a save with no parts only moves the resume position (no %, no completion); the first video length must be ≥ half of Content minutes and can't later shrink >10%; time since the last save counts max 60 s (≤15 new parts per save), so offline catch-up is credited slowly. Offline Downloads send parts too. Bunny progress is tracked for real (saved every 15 s) and lessons resume where the student stopped (2026-11-08). Full screen turns the phone to landscape; iPhone falls back to native video full screen (2026-11-09). |
| Analytics v2 | **Learning score (2026-11-15):** lessons by average % watched 50, quizzes 25, checkpoints 10, assignments 10, resources 5; parts the course lacks are left out; **active days no longer count**. Student scorecards, school roll-up (real school from linked workshop leads, Module 0 starts = Module 0 lessons only), PDF view tracking, honest scores from real progress (2026-11-08). |
| Weekly batches | The course runs 5 weeks, one module a week, Sunday 10:00 IST. A student's batch starts on the first Sunday after the day they got course access (`course_access.granted_at`); access before Sun 15 Nov 2026 = Batch 1 (`courses.batch1_start`). Each paid module has `batch_week` (1–5); `batch1_week` overrides it for Batch 1 (order 1, 3, 2, 4, 5: Module 3 on 22 Nov, Module 2 on 29 Nov). A module opens at the student's batch start + (week − 1) × 7 days, never before `chapters.release_at` ("content ready from"; 2099 = Coming soon). Module 0 keeps one date. Server-enforced: `chapter_release_for`, `can_open_chapter`, `can_watch_lesson`; the app reads `my_module_releases`; Studio → Content shows week + Batch 1 date and has the two week fields; `admin_student_batches` lists each student's batch. Locked modules show their thumbnail and the student's own Sunday date. | **Unlock all (2026-11-22, `20261122000001`, not applied yet):** `course_access.unlock_all = true` skips the batch schedule for one account (presenters, guests); Coming soon modules stay closed. Set by Claude via SQL after Chirag asks; no Studio button yet.
| Images and icons | Module thumbnails are 1280×720 JPG in `public/media/modules/` (all six, 2026-11-12). Course page banner `public/media/course-banner.jpg` (1600×1000; becomes the poster if a hero video is set). Link preview `public/media/og-image.jpg` (1200×630, OG + Twitter tags in `layout.js`). App icons and favicon are the dark Beyond Tatva icon (LMS and website). |
| Duplicate accounts | Duplicate student logins are marked so analytics count each child once; Studio duplicate review merges into a main account, with undo (2026-11-08). |
| Signup school list | Sign-up offers a list of schools (2026-11-08). |
| Studio | Content, Quizzes, Assignments (marking queue), Enrollments, Access keys, People. |
| Quizzes | One per module, server-side marking, answers never sent to the browser. |
| Assignments | Text, link, photos/PDF (private bucket); mark, feedback, send back. |
| Website → LMS | `POST /api/leads` (signed) carries website leads. `POST /api/enrollments` exists but isn't needed while all payment happens on `/unlock`. |
| CRM notes | Pipeline "Notes (n)" per person, follow-ups due filter, due card on Studio home. |
| School bulk enrollment | Studio → School keys → Upload class list (CSV, max 200): one key per child, classes by grade + section; redeeming joins the class. |
| School outreach | Studio → School outreach (`/admin/outreach`): add schools, **Workshop status** (Not contacted, Called, Meeting, Date requested, Visited, Workshop confirmed, Workshop done, On hold, Later, Referral, Dropped) + **After-workshop status** (Following up, Partner, Closed) — the same words as the sheet (2026-11-14, `20261114000004`, applied); contact, log calls/visits (dated history), next step + date, due/overdue filter. Today shows open schools (not Dropped / Closed / Partner) due within a week, or at Meeting / Date requested / Workshop confirmed / Following up. Main record for outreach; the School Outreach sheet mirrors it every 5 min. **Sheet was stuck 8–14 Nov** (no hidden Version column → every edit "stale", pull quit silently); fixed 2026-11-14: sheet imported into the LMS once, script adds missing ID/Version columns itself, one sync at a time (document lock), cell A1 shows ✅ / red ❌ with the reason. Public `/w/<slug>` workshop sign-up **removed 2026-11-09**. |
| Student dashboard | Course / XP + rank / quick-check rings; XP leaderboard (first name + initial, **shown by default**, opt-out in Profile; dashboard = everyone, `/leaderboard` has **My batch / Everyone** tabs — `20261116000004` (file renamed from `20261116000003`; live under version `20261116000003_leaderboard_visible_and_batches`, applied 2026-11-20 — do not apply again)); XP rules: see "Learning rules" below. No streaks (Chirag). |
| Studio analytics | **Rebuilt 2026-11-15:** sign-ups / bought / revenue, Student journey funnel, **Module watching** (started, average % watched, finished, drop-off bars per tenth of the video), **Needs a nudge** (no learning 7+ days or never started, % per module), Schools at a glance. Removed: Module 0 quiz health, by-grade charts, revenue by week, sign-up-to-purchase time, Lead matching, active days. Student page: plain counts ("45% watched", "1 of 2 passed · average 36%") + sheet columns; students table shows Watched %. Insights: active students, paid-but-stopped 14+ d, lesson drop-off, sources that pay, refunds, schools, workshop funnel. Daily watch log (`learning_days`) since 2026-11-02. |
| Test accounts | `profiles.is_test` (Studio → student: mark test / give test access via `admin_set_test`, `admin_set_test_paid`; students who signed up before 20 Nov were auto-marked). **2026-11-25 (`20261125000002`, not applied yet):** Analytics, Pipeline, Insights and Studio home counts skip test accounts, so free test access no longer counts as "bought". Kitty test and Chirag (22 Nov) marked test on live 2026-11-25. Real state 2026-11-25: 1 paid student (Poorvi Hegde, SRVK); SRVK = ~38 leads → 1 paid; Dinesh Fish and rithwik Poojary are real students. **2026-11-26 (`20261126000004`, applied 2026-11-26):** Pipeline has a **Test accounts** tab (Test badge, "Mark as test" / "Not a test" button on each signed-in row); test rows stay out of Open/Closed, stage cards and CSV export. No automatic test marking any more: every new login is a real student; test accounts are marked by hand only. |
| Class races | Any school, after a workshop: Studio → **Class races** (`/admin/races`) picks a school, start (default now, IST) and length (24 h / 48 h / 3 days / 1 week); starting again replaces it; **End now** keeps the final result 3 days. Students of that school see a quiet race card on Course (school name, live countdown, thin track lines; 2026-11-25 redesign): top 3 classes for Module 0 watched and for enrolments (names only, never counts), their own class marked "You", section picker. Test and duplicate accounts don't count. **By class only:** `school_races.by_section = false` ignores sections ("Class 8" vs "Class 9") and hides the section picker; SVVN set so 2026-11-26 (`20261126000001`, applied). (`20261125000003`, applied 2026-11-25; SVVN race from `20261125000001` stays.) |
| Payments (how it works now) | **One place to pay: LMS `/unlock`.** Every website Enroll button → LMS sign-in → `/unlock` (new Google sign-ins can pay before onboarding). Razorpay: `POST /api/create-order` (price from DB, coupon via `coupon_price`) → modal → `POST /api/verify-payment` (HMAC + order belongs to this student) → `record_purchase` + `claim_purchases`. Second option: **Pay via WhatsApp**: Chirag confirms the payment and sends an **access key**, which the student redeems in the key box on `/unlock`. `RAZORPAY_KEY_ID`/`SECRET` and `NEXT_PUBLIC_SUPPORT_WHATSAPP` are set in Vercel (Production + Preview, 2026-11-04). **Live keys; KYC done; real ₹ payment tested end to end by Chirag 2026-11-09** (after paying, `/unlock` now does a full page load to `/course`; before, the cached pay page stayed until a tab switch). The website's own Razorpay checkout (`/api` in BEYOND-TATVA-web) is no longer the main path. |
| Google Sheets sync | Two spreadsheets, never copies. **Workshop leads**: one tab per source: a tab per school workshop (auto-created when outreach status = "Workshop done" or a lead arrives), "Website" (website + Loki chat), "Manual"; all ↔ `leads` (`leads.tab` / `lead_tab()`). **School Outreach**: one row per school ↔ `outreach_schools`; **the LMS is the main record** (since 2026-11-08): every pull rewrites the tab from the LMS (adds, updates, removes schools deleted in Studio); sheet edits push only if the row's hidden **Version** (= `updated_at` at last pull) is still current, else skipped as `stale` and refreshed; Calls / Visits / History are LMS-only (Studio "Log call / Log visit"); a sheet row edited after its school was deleted in Studio is not re-created. `scripts/sheets-sync.gs` pushes edits (`POST /api/sheets`) and pulls every 5 min (`GET /api/sheets`, header `x-sheets-key` = `SHEETS_SYNC_SECRET`). Rows match by hidden **ID**; same phone + same/no child name is merged automatically (`sheet_merge_duplicates`), siblings kept and noted; "LMS email" links a lead to an account. LMS owns **Source / Signed up / Module 0 / Paid?**. |
| Login (WhatsApp, 2026-11-16) | **Main sign-in = WhatsApp code + Google**, live and tested by Chirag. Mobile → 6-digit code via Supabase Send SMS hook → `/api/auth/send-otp` → AiSensy API campaign `login_otp1` (Authentication template; env `AISENSY_OTP_CAMPAIGN`, `NEXT_PUBLIC_PHONE_LOGIN=1`). New numbers create an account, are asked for an email (confirmation link, skippable) then onboarding; onboarded numbers go straight in. Email/password sign-in and email sign-up stay below. Changing an env value needs a Vercel redeploy. |
| WhatsApp automations (AiSensy) | (2026-11-16, `20261116000001`, **not applied yet**) Studio → Automations. Rules: new lead welcome, "payment link" Next step, payment received, new student welcome (parent WhatsApp); each off until an AiSensy API campaign name is set. DB triggers fill `message_queue` (do-not-contact skipped, dedupe per event, >3 days never sent, archived v2 sheet never sends). Sender `/api/automations/run` (x-sheets-key) is started by the Leads Tracker script every 5 min, sends 9am–9pm IST, 3 attempts; results go to the sheet's **Automations** tab and Studio. Needs Chirag: `AISENSY_API_KEY` in Vercel, approved templates + API campaigns in AiSensy, re-paste `scripts/leads-tracker-sync.gs`. |
| Studio → WhatsApp (2026-11-16) | Rebuilt `/admin/automations` (nav: **WhatsApp**) in plain words, tabs **Messages** (link an AiSensy API campaign + what fills each blank; text lives in AiSensy) / **Auto-send** ("When … → send [message] On/Off") / **History** (Sent, Failed, Opted out, Waiting, Not sent; Retry). **Opt-in/opt-out card**: can message / do not contact / said STOP. No AiSensy webhooks on Basic, so delivered/read/replies stay in AiSensy; an AiSensy opt-out refusal marks the lead Do not contact (`20261116000003_whatsapp_optouts`, applied). |
| WhatsApp CRM (AiSensy) | (2026-11-16, `20261116000002`, **not applied yet**) Studio → Automations → **WhatsApp templates** (one per AiSensy API campaign: Kannada/English, marketing/utility, variables from placeholders {parent_name} {student_name} {student_first} {school} {grade} {stage}, optional photo/video header). Send any template from **Pipeline** ("WhatsApp these N" = current filter, max 500, do-not-contact left out) or a **lead page** (with that lead's WhatsApp history). Phones/names resolved in SQL (`admin_send_template`), one send per template per person per day. Every message carries AiSensy **tags** (school, stage, lms) + **attributes** (student, school, grade, stage), so AiSensy contacts mirror the LMS. Rules can use a template. |
| School Leads Tracker sync | (2026-11-14, `20261114000006` applied 2026-11-14) New sheet "Beyond Tatva - School Leads Tracker": one **Leads** tab for every school. `scripts/leads-tracker-sync.gs` ↔ `/api/sheets/leads` (separate from `/api/sheets`). Columns by header name; Next step = status, Short note = Studio next step; Section, Parent name, Source stored; other columns in `leads.sheet`. **Incremental:** every 5 min only leads changed since the last pull (`tracker_snapshot(since)`); full pull hourly removes Studio-deleted rows (safety net) and writes the School list (School outreach, not Dropped/Referral) into Options A. `leads.book`: 'v2' = old archived sheet, 'tracker' = everything new; `/api/sheets` no longer sends tracker leads to the old sheet. `sheet_sync_health` + red banner on Studio → Today after 30 min without a pull. Manual: `docs/SHEETS-SYSTEM.md`. |
| Lead write-back | `leads.updated_source` ('sheet'/'studio'). A Studio → Today log sets 'studio'; the next pull (5 min) writes only the differing cells back into the Workshop leads sheet: Status / Next step / Next date / Do not contact. A sheet edit pushes with `touched` = the edited fields: for a 'studio' lead only those are taken (a stale row can't wipe a Studio log) and the lead flips to 'sheet' once the sheet has caught up. Last write wins. LMS-owned lead columns are now written cell by cell (formulas elsewhere survive). Schools follow the School outreach rules above (LMS is the main record). |
| Studio → Today | `/admin/today` (first nav item, mobile tab): counts (schools/leads due today or overdue, paid this week), schools to follow up (next date ≤ 7 days or Meeting set / Workshop booked, not Not interested), leads to follow up (from `sheet_snapshot` via the service-role client after an admin check: not paid, not do-not-contact, due ≤ 7 days or status empty / "interested" / "call", not "not interested"), grouped by tab. Call, WhatsApp (prefilled greeting) and Log: schools → `logOutreach` (WhatsApp counts as a call) + status/next step/date; leads → `admin_log_lead_contact` (CRM note, follow-up 10:00 IST). |
| Guest pay page `/pay` (2026-11-27) | Public, no login: parent types WhatsApp number (+ optional coupon) → Razorpay. `POST /api/guest-order` (price/coupon from DB, phone in order notes `guest_phone`, no `student_id`) → `POST /api/guest-verify` (HMAC + phone read from our order) → `record_purchase(p_phone)` = **pending purchase on that phone**; webhook records it too if the browser closes. Then (2026-11-27) the WhatsApp code is sent automatically and typed **on `/pay` itself** (same endpoints as login: phone-account, signInWithOtp, phone-accounts verify, settle) → `/onboarding` (sign-up box) → course. **Change number:** sign in with another number; `/api/guest-claim` moves the waiting purchase to it, allowed only with the claim token (HMAC of the payment id) that guest-verify gave the paying browser, and only while unclaimed. Several accounts on one number → `/login` "Which student?" → details → `claim_purchases` unlocks (verified login phone only, so a wrong number never exposes an account). Unclaimed ones show in Studio → Reconciliation. No migration. |
| Open WhatsApp button (2026-11-27) | Android often shows no notification for the code (tested by Chirag). `/login` and `/pay` show **"Open WhatsApp to see your code"** (`src/components/OpenCodeChat.js`, opens wa.me/917337645448 = AiSensy code number; env `NEXT_PUBLIC_CODE_WHATSAPP` overrides) + "only the newest code works". Resend stays 1 per minute. |
| Skip the code after paying (2026-11-27) | Two parents paid on `/pay` but the WhatsApp code never came. `/pay` now shows **"Code not coming? Skip it"**: the parent chooses a password, `POST /api/guest-session` checks the paying browser's claim token, reads the phone from our purchase (pending, < 3 days old), creates the account (phone confirmed + that password, `app_metadata.signup = paid-no-code`), signs in, `claim_purchases` → `/onboarding`. **New numbers only**: a number that already has an account still needs the code (never signs into an existing account). **Signing in again:** `/login` with the mobile number + that password (shown on screen "Save this"), or the WhatsApp code; forgot it → Studio → People → New password. No migration. |
| Sign-up chat (2026-11-27) | `/onboarding` is now a chat with Loki (`OnboardingChat.js`), like the website: who → class → name → school (tap list or "not here") → **course key only if Studio made unused keys for that school** (`signup_schools.has_keys`, `20261127000001`, applied 2026-11-27; key redeemed with `redeem_access_key` after sign-up, wrong key → `/unlock`) → parent name → parent WhatsApp (WhatsApp logo, prefilled for a parent on phone login) → parent sees "child must use this same login" → one-tap consent. Kannada line under every question. Section and student phone dropped from sign-up; school code (`p_code`) no longer asked. Teacher: name + teacher code + terms. |
| WhatsApp media upload (2026-11-28, `20261128000001`, **applied 2026-11-28** (live as `whatsapp_media_bucket`, do not apply again)) | Studio → Automations → message form: **Upload file** (JPG/PNG ≤ 5 MB, MP4 ≤ 16 MB, PDF ≤ 16 MB, WhatsApp limits) replaces pasting a link. Files go to the **public** bucket `whatsapp-media` at `{random uuid}/{name}` (AiSensy must fetch a public https link); only admins can write/list; the public URL fills `wa_templates.media_url`. Pasting a link still works. Files are not deleted when a message drops its media. The AiSensy template header type (image/video/document) must match the file. Tests WM1–WM4. |
| Your rules: custom automations (2026-11-28, `20261128000002`, **applied 2026-11-28** (live as `custom_automations`, do not apply again)) | Studio → WhatsApp → **Your rules**: build rules without SQL. **When:** after sign-up / after getting the course / when a module opens (any or Module 1–5) / after a new lead (no account) / on a fixed date+time; **delay** (minutes/hours/days); **send hours** (IST, inside the 9am–9pm sender window); **who:** parent or student, stage (anyone / not enrolled / enrolled), school, class 8–10, Module 0 progress; **message:** any saved template (its media and blanks fill as usual). New rules start Off; switching On starts the clock (nobody from before is messaged unless "include people already past this point", max last 3 days). One message per person per rule (per module for module rules). Filters are checked at send time. Test accounts / Do not contact / parent-DNC-silences-student apply. Rows live in `automation_rules` (`custom = true`) so queue, sender and History are shared; `custom_targets(rule)` finds people, `automation_custom_tick()` queues (called by the sender after `automation_tick`), `admin_custom_preview` = "Who would get this?" count. Delete only if it never sent. **Built-in `j_*` rules are unchanged** (message + On/Off only; their timing is still in SQL). Tests Z9101–Z9113; helper `src/lib/custom-rules.js`. **Test IDs must be one letter + digits (e.g. `Z9101`): `run.sh` ignores anything else, so two-letter IDs are never checked.** |
| WhatsApp journey v2 (2026-11-27) | `20261127000003` (replaces `…0002`), **both applied** (live 2026-11-27 as `course_whatsapp_journey` + `whatsapp_journey_v2`). Student (English, own WhatsApp from sign-up or the parent's) + parent (Kannada) messages: welcome 1 min after sign-up, follow-ups day 2/4/7 by Module 0 status, enrolled welcome + receipt 1 min after access, quest next day, module out / module complete (Sunday), Tue/Thu/Sat nudges, pending quiz/assignment Tue/Thu, parent 7 pm digest, course end + review + referral, newsletter. Nudges max 2/day/number; parent Do not contact silences the student. Sender every minute (Apps Script `sendWhatsApp`). Optional student WhatsApp step in the sign-up chat. Texts + setup: `docs/WHATSAPP-TEMPLATES.md`. |
| WhatsApp Studio phase 1 (2026-11-30, `20261129000001`, **applied 2026-11-30 after "apply"** (live as `20261129000001_whatsapp_studio`, do not apply again); PR #235) | Studio → WhatsApp tabs: Auto-send, **Broadcast**, **Audiences** (saved `wa_segments`, count + 5 sample names), Messages/History. One-time / daily / weekly / monthly broadcasts (`wa_schedule`), preview on a real audience member (`wa_preview`, same resolver as sending: `wa_render_params`), **Send test** to the saved test number (`wa_queue_test`), copy rule, priority/expiry/test-only per rule. Sender now calls `wa_dispatch` (send-time checks: expiry, cancelled, do-not-contact, test/duplicate accounts, priority, audience still matches, template mapping, quiet hours 8am–9pm IST via `wa_ist_hour()`, 40 sends/min, daily marketing cap) and `wa_complete` (stores provider reply). **`wa_settings`: test_mode ON, no test number yet → every message is skipped "Set test number" until Chirag saves one in Sending settings.** Test mode sends everything to the test number. Live drift: `seed_whatsapp_messages` + `rename_automations_delete_messages` (applied 2026-11-28) have no files in the repo. Remaining spec (editable journey, condition builder, more event sources, filters): `docs/WHATSAPP-STUDIO-STATUS.md`. Tests M111q, Z92xx. |
| WhatsApp automation v3, part A: engine (2026-12-06, `20261206000001_wa_v3_engine`, **applied 2026-12-05 after "apply a"** (live as `wa_v3_engine`, do not apply again; function sources verified identical to the tested ones); plan `docs/WHATSAPP-AUTOMATION-V3-PLAN.md`) | Extends the existing queue/sender. **`wa_events`** (unique kind+ref) filled by triggers: account created, first login / came back (from `activity_sessions`, OTP untouched), enrolment, paid access, payment, module started, video every 10% / completed, module + Module 0 + course completed, N modules, quiz passed/failed, assignment submitted/reviewed, certificate, lead status workshop done / callback (patterns in `wa_settings`), opt-out, new content, school offer end; hourly/daily sweep: module unlocked, AI points, rank, streak. **v3 rules** = `automation_rules.engine = 'v3'` (event + timing after/before/once/daily/weekly/monthly/check/inactivity, saved audience, `cond_tree`/`stop_tree` with nested all/any over `wa_fields`, frequency, max sends, min gap, preferred time `at_time`, priority, `mode` off/test/on, `purpose` conversion/learning/service, archive). New rules always start Off. `wa_v3_tick()` runs inside `automation_custom_tick` (no app change). **Send-time for every message:** 1 marketing + 2 utility per number per IST day (over → moved to next day, D6), student numbers held in school hours (default Mon–Sat 8:30–15:30, per-school override), v3 rules fully re-checked, payment cancels `conversion` messages, opt-out (`wa_optouts`, any number) cancels everything pending, no confirmation (D3). Weekly backstop 4 → 7 (D2). Language: student own number English, parent Kannada, no own number → parent Kannada unless the template is ticked `parent_english_ok`; templates paired by `group_key`, never sent in the wrong language. Why-log `wa_decisions` (90 days). `schools.price_inr`, `offer_ends_at`, school hours. Tests Z9501–Z9536. Studio RPCs come in C2; UI by Codex (X1–X5). |
| WhatsApp automation v3, part C2: Studio RPCs (2026-12-06, `20261206000002_wa_v3_rpcs`, **applied 2026-12-06 after "apply c2"** (live as `wa_v3_rpcs`, do not apply again; sources verified identical)) | Admin-only RPCs for the rule builder, contract in `docs/WHATSAPP-V3-RPCS.md`: `wa_v3_catalog`, `wa_v3_rules`, `admin_wa_v3_save` (new = Off), `admin_wa_v3_set_mode`, `admin_wa_v3_duplicate`, `admin_wa_v3_archive` (cancels queued), `wa_v3_preview` (count, sample names, excluded reasons), `wa_v3_sample` (first name + masked number), `wa_v3_test_send` (test number only, filled for a real match), `wa_v3_decisions` (why-log), `admin_wa_v3_settings`, `admin_wa_school` (price, offer end, school hours), `admin_wa_template_pair`. Tests Z9601–Z9616. UI by Codex (X1–X5). |
| WhatsApp automation v3, part C3: payments + calendar (2026-12-06, `20261206000003_wa_v3_payments_calendar`, **applied 2026-12-06 after "apply"** (live as `wa_v3_payments_calendar`, do not apply again; sources verified identical)) | `payment_attempts` (one row per Razorpay order: started / paid / failed / abandoned) written by `/api/create-order`, `/api/guest-order`, `/api/verify-payment`, `/api/guest-verify` and the webhook through `src/lib/payment-attempts.js` (`wa_payment_attempt`, service role; tracking only, never blocks or changes a payment). Events `payment_initiated`, `payment_failed`, `payment_abandoned` (unpaid after `wa_settings.abandon_minutes`, default 60, swept every minute; not fired when the family paid another way). **Chirag: add `payment.failed` to the Razorpay webhook events.** `wa_calendar` (doubt session / offer / content release / custom; per school or everyone) → events for "X before/after" rules; an offer sets the school's `offer_ends_at`; moving/deleting cancels queued messages; late "before" reminders are dropped. RPCs `wa_calendar_list`, `admin_wa_calendar_save`, `admin_wa_calendar_delete`, `wa_payment_attempts` (contract in `docs/WHATSAPP-V3-RPCS.md`). Tests Z9701–Z9715. Calendar page = Codex X6. |
| Privacy policy + Terms (2026-11-28) | Public `/privacy` and `/terms` in the LMS (`src/app/privacy`, `src/app/terms`, shared `src/components/Legal.js`; `/privacy` and `/terms` added to `PUBLIC` in `src/proxy.js`); same text on the website (`privacy.html`, `terms.html`, generated from the rendered LMS pages). "XP" renamed "AI points" everywhere users see it (2026-11-28; AiSensy WhatsApp templates still say XP, edit them in AiSensy). Retention: 3 years from last activity. Tapping "Yes, I agree" or paying = parent confirmation (no pre-ticked box). Linked from login, sign-up consent, `/unlock`, `/pay`, Help, Profile and `/delete-account`. Parent/guardian is the contracting party; we teach and the family supervises; AI tools are third-party; liability capped at fees paid with the legal carve-outs. **Keep in step with the product:** a new vendor, data field or retention rule = update both pages in the same PR. **Needs Chirag:** lawyer read-through; decide the retention periods in section 8; decide on PostHog recordings / Clarity / GA (see PR notes). |
| /pay: details first, code last (2026-12-05, no migration) | After paying on `/pay`, guest-verify gives the paying browser a **claim token** (HMAC of the payment id). `/api/guest-account` (token + still-pending payment, **new number only**) creates the account on the paid number with `phone_unproven` + `guest_payment` and a random one-time password; the browser signs in (no code, no password typed) → `/onboarding` ("Payment received ✓") → `/api/guest-unlock` links **only that payment** → `/confirm-number` asks the WhatsApp code last (optional, "Do it later"). No token, delayed payment or a number that already has an account → old way (`/login` with a code). Also 2026-12-05 (#259): `/unlock` + create-order now see payments on the login phone (`provenLoginPhone`; before, the check read a field the session never has). |
| Payment safety net | `POST /api/razorpay-webhook` (2026-11-09): Razorpay tells us about every captured payment even if the browser closed; records the purchase for the student in the order notes, safe to receive twice. **Needs Chirag:** Razorpay → Settings → Webhooks (URL `https://learn.beyondtatva.in/api/razorpay-webhook`, events `payment.captured`, `order.paid`) and the same secret as `RAZORPAY_WEBHOOK_SECRET` in Vercel. |
| Limits (2026-11-09) | Uploads: 10 MB + photo/PDF only (bucket), max **15 files per assignment, 60 per student** (DB rule); files a student removes are deleted on save. WhatsApp login codes: 1/min, 5/hour per phone. Studio Assignments/Enrollments show "Show more" when a list hits its limit. |
| Load test | `scripts/load-test.mjs`: N test accounts sign in and open dashboard/course/lesson at once, prints p50/p95/p99. Preview only (refuses production). Not run yet. |
| Removed 2026-11-09 | Workshop sign-up page `/w/<slug>` and Studio's UPI-screenshot card (0 claims ever). |
| Removed 2026-11-14 | Whole workshop registration system: tables `workshops` + `workshop_registrations`, `get_workshop`, `register_workshop`, `admin_register_leads`, Insights `workshops` block, Analytics "Workshop attendees to follow up" (migration `20261114000002_remove_workshops`). |
| Next step + phone pass (2026-11-10, on branch `claude/eloquent-carson-kh7eqx`, not merged yet) | One "next step" everywhere (`nextStep()` in `src/lib/catalog.js`): half-watched lesson → next lesson → module quiz → assignment → unlock → wait → certificate. Shown on the dashboard hero, top of the course page and after a lesson ("Lesson complete" + one button). Each open module has one big Start / Continue / Take the quiz button. Dashboard lost its duplicate "Start here" and "Continue watching" cards. Paid students no longer see "Unlock for ₹" on a module that hasn't opened yet. Studio sidebar grouped (Teach / Students and payments / Grow); Studio home links every section (Reconciliation, School keys, Analytics were unreachable on a phone). Tap targets ≥ 44 px and no sideways scroll on Studio home, Content, Teacher. Security headers on every response (`next.config.mjs`): no framing, nosniff, referrer policy, HSTS. Smoke suite: 35 pass; the 2 `/course` failures are only the test sandbox blocking the hero video. |
| Learning rules (2026-11-12; `20261112000001_quiz_two_tries_xp_rules` applied 2026-11-13) | **XP:** 10 per right quiz answer on the average of the student's tries; 100 per fully watched module; up to 50 per marked assignment (by marks); 10 per right quick check. The per-quiz XP number is no longer used. **2 tries per quiz**; answers show after a pass or the 2nd try. Rules live in one place for screens (`QUIZ_TRIES`, `XP_RULES` in `src/lib/catalog.js`) and in `student_xp` / `submit_quiz` in the database. **Studio → Quizzes → Review results** (`/admin/quizzes/<id>`): every student's tries and picked answers, % right per question, most common mistake, "Give tries back" (`admin_reset_quiz_attempts`). Scorecard quiz part = average of tries (was best try). |
| Offline downloads (2026-11-13, merged in #140; off until the Bunny steps are done) | "Download for offline" on each open module and lesson; `/downloads` page; saved inside the app, resumable, plays without internet, offline watch time syncs later. **Not live until Chirag does the 4 Bunny/Vercel steps in `docs/OFFLINE-DOWNLOADS.md`** (MP4 fallback, `BUNNY_CDN_HOST`, CORS). No database change. |
| Coupons | Studio → Enrollments → Coupons (code + price + time window). Applied on `/unlock`, priced on the server via `coupon_price`. |
| Module attachments | Studio → Content → module → Attachments (PDF/images ≤ 25 MB); students View/Download/Download all on open modules. |
| Tests | `npm test`, `npm run test:db`, `npm run test:e2e` (Playwright smoke; 2 checks parked as TODO). |
| Pipeline | Studio → Pipeline: one row per student (siblings separate since 2026-11-14), stages 1–5 (lead → bought), "stopped >24h", Follow-ups due, CSV export (same filters), Parents / School enquiries tabs. **Filters (2026-11-14, `20261114000005`, applied 2026-11-14):** School, Class, Section, Status (open / won / lost / do not contact, one rule `lead_outcome()` = `src/lib/crm.js`), Source, Siblings only, Due today/overdue, search; **Group by school** (cards: leads, open, won, lost, conversion %) and, inside a school, a Class → Section table. Filters live in the URL. Leads matched to students by account, else parent phone. Today: school filter, leads grouped by school, won/lost never shown. **2026-11-15:** Open / Closed tabs (closed = won, lost, do not contact), list grouped by school → sheet status. **Delete = 30-day trash** (`20261115000001`, applied): delete / clear / remove-duplicates move leads + notes to `leads_trash`; Pipeline → **Trash** restores; Duplicates → **Keep this, merge others** (`admin_merge_leads`: fills empty fields, combines sheet columns, moves notes, trashes the other). **Click any name** in Studio (`src/app/admin/PersonLink.js`) → student page, or the lead page `/admin/pipeline/lead/<id>` (lead + filled sheet columns + notes). School outreach: each school shows its lead numbers (links to Pipeline) and an after-workshop status filter. |

## Security hardening (2026-11-14, migration 20261114000001, applied 2026-11-15 after "apply")
**Applied 2026-11-15 after Chirag's "apply all" (recorded live under their file names):** `20261114000001_security_hardening`, `20261114000002_remove_workshops` and `20261114000007_leaderboard_full_list` (was `000001`, renumbered: two files shared that version). Before this the live app called `set_leaderboard_hidden` and read `consent_texts`, which did not exist. Workshop tables dropped (1 workshop, 0 registrations). All current students without parent confirmation are now hidden from the leaderboard until they switch it on. Open: Supabase Auth "leaked password protection" is off (dashboard setting).
Live once applied: consent wording versions + consent records, leaderboard off by default, workshop system removed (`20261114000002`),
cross-student tests for guardians / sessions / purchases / lesson_media.

**Postponed by Chirag, built but switched off (turn on when needed):**
- Admin MFA: `/mfa` screen is built. To turn on: enable TOTP in Supabase, every admin enrols at `/mfa`, set
  `REQUIRE_ADMIN_MFA=1` in Vercel, then Claude adds the `aal2` check to `is_admin()` (new migration).
- Video lock: set `BUNNY_EMBED_TOKEN_KEY` in Vercel, redeploy, then turn on Bunny embed token auth + allowed domain.
  Until then paid video links can be copied and shared.
- Parent WhatsApp confirmation: built (`/api/parent-consent`, Profile card hidden until `WHATSAPP_TOKEN` is set).
  When WhatsApp is connected, Claude adds "parent confirmed" as a requirement to join the leaderboard.

## Removed features (don't rebuild without Chirag asking)
- **Workshop registrations** (removed 2026-11-14). Parents booking a child into a Beyond Tatva workshop via a public
  link, seats, attendance, attendee follow-up. Gone from database, Studio and analytics.
  **Still here on purpose, don't remove:** school outreach statuses "Workshop booked" / "Workshop done" (school sales
  pipeline, Sheets tab creation, Today page), old leads with source `workshop` (shown as "Workshop form (old)"),
  coupon codes named like WORKSHOP499 (just names). In-school workshops are a *sales activity*, tracked in School
  outreach and Pipeline, not a product feature.
- **UPI-screenshot payments card** (removed 2026-11-09).
- **`/api/guest-session` ("Code not coming? Skip it") and `/api/guest-claim` ("Change number")** (removed 2026-11-28).
  The `/pay` page stopped calling them on 2026-11-27; the claim token is no longer put in the `/pay` address.
  Wrong number after paying = WhatsApp support (Studio → Reconciliation).

## Decisions (don't reopen without Chirag)
- **Website and LMS are completely separate.** The website (www.beyondtatva.in) is the front door for
  everyone: marketing, posts, selling, enrolling. The LMS (learn.beyondtatva.in) is only for
  enrolled students and people who choose "Try Module 0 free". No automatic redirects between them,
  only links the owner places (website: "Log in" / "Start free"; LMS: "Get the full course").
- **The login is the key** for individual buyers. **School deals use student keys** (2026-11-02): Studio → School keys makes one key per student, redeemed on /unlock.
- **Teachers** must accept the teacher terms (no sharing/selling, legal consequences) before their code works; Studio can revoke a teacher (2026-11-02).
- Payments only in the LMS (Razorpay on `/unlock`). The website takes no money (Chirag, 2026-11-09).
- WhatsApp login codes: 1 per minute and 5 per hour per number (`otp_send_allowed`, 2026-11-09); per-IP limits come from Supabase Auth rate limits.
- Payment, order, enrollment and webhook API bodies are size-capped (`src/lib/body.js`).
- Account = the student; parent phone stored for messages; access lives on one account (Studio can move it).
- Free Module 0 on unlisted YouTube; paid modules move to **Bunny Stream** (signed links), on hold.
- Password login (email + mobile + password, no code) since 2026-11-14. WhatsApp codes wait for **Meta Business verification** (not DLT: DLT is SMS only). No SMS anywhere.
- GitHub `main` is the only source of truth. No separate folders or copies.
- **More courses will come later** (e.g. an advanced AI course). Don't build multi-course screens yet,
  but don't add new single-course assumptions either: always store `course_id` on new data, and prefer
  passing a course id over using the `COURSE_ID` constant in new code. The database (access, keys,
  enrollments, quizzes, assignments) is already per course; the screens assume one course today.

**Live database (checked 2026-11-09), plus `20261109000001_weekly_batches` (applied 2026-11-09 after "apply 1"):** applied through `20261109000001_weekly_batches`, plus `20261109000002_otp_send_limits` (live as version 20261109141955; don't apply again).
Plus `20261109000003_upload_limits_close_workshops` (applied 2026-11-09). `20261112000001_quiz_two_tries_xp_rules` applied 2026-11-13 (live under its own version number; do not apply again). `20261114000003_password_signup_limits` applied 2026-11-14 after "apply" (sign-up limit + `email_for_phone`). `20261115000001_lead_trash_and_merge` and `20261115000002_seen_watch_tracking` applied 2026-11-15 after "apply" (live under their own version numbers; do not apply again). **Duplicate prefix fixed 2026-11-20:** live has two migrations with version `20261116000003` (`whatsapp_optouts` and `leaderboard_visible_and_batches`). The leaderboard file was renamed to `20261116000004_leaderboard_visible_and_batches.sql` so no two files share a prefix; it is already applied, do not re-apply. Live migration history still lists it as `20261116000003`.

## Road to launch (2026-11-02, timed on real pace: ~5–6 PRs/hour, migration PR 10–20 min)
| Phase | What | Who | Time |
|---|---|---|---|
| A | ~~Codex Sprint 1 tasks 4–8~~ **Done 2026-11-02** | Codex → Claude review | |
| C | ~~CRM notes → bulk enrollment → workshops~~ **Done 2026-11-02**, plus dashboards/insights | Claude (SQL/backend) → Codex (UI) | |
| B | ~~Website payment → LMS~~ **Replaced:** payment moved into the LMS `/unlock` (Razorpay + WhatsApp key). Refunds: a full refund in the Razorpay dashboard now ends access automatically (webhook `refund.processed`, 2026-11-14); **Chirag: add the `refund.processed` event to the Razorpay webhook.** Partial refunds keep access. | Claude | done |
| D | **Testing and fixing** (in progress, `docs/TESTING.md`): code freeze; automatic tests; real phones (cheap Android, iPhone, WhatsApp browser, slow 4G) with 2–3 families on the full path; Studio pass; security re-audit; backup restore drill; fix all critical/high | Everyone | ~1 day |
| Launch | Vercel Pro, Supabase Pro, Resend sender, real Module 0 videos, ~~Razorpay live~~ done 2026-11-09 | Chirag | 1 day |
Not before launch: WhatsApp automations, certificates/QR, Bunny signed video, interactive video questions, a second course.

## In planning
- **Phase 2 plan and Codex prompt: `docs/PHASE-2.md`** (2026-11-02).
- **Backups:** nightly encrypted dump via GitHub Actions, 30 days: `docs/BACKUPS.md`. Needs Chirag's 2 GitHub secrets.
- **Funnel: see `docs/FUNNEL-PLAN.md`.** Phase 1 approved 2026-11-01 and in progress. Payments now run in the LMS (see table); WhatsApp messaging comes later.
- No open PRs (2026-11-09). ~35 stale branches from 2026-10-31 to 11-05 remain on GitHub (superseded work); clean up later.
- **Before Sun 15 Nov 10:00 IST:** Module 1 video is uploaded (one 50 min lesson, title still "Module 1"; consider splitting into 10–15 min lessons). Modules 2–5 need videos by 29 Nov, 22 Nov, 6 Dec, 13 Dec (Batch 1).
- **Next: Phase D testing** — real phones with 2–3 families on signup → lesson → progress, exercising the 2026-11-08 progress/resume and duplicate features.

## Done 2026-11-27 (PRs #203–#222; migrations 20261127000001–03, all applied)
- Sign-in in English/Kannada, first-time tour (#203).
- **Guest pay page `/pay`** (no login): checkout design, coupon, logos, double-payment guard, iPhone crash fix, lead in Pipeline, code typed on `/pay`, resend only after a real send (#204–#209, #212, #214, #218).
- Sign-up chat with Loki, one question at a time; course key only for schools with keys (#210, #211, `000001`).
- Pipeline: Open / Closed / Bought tabs; paid-not-signed-in shows in Bought (#215, #216).
- WhatsApp course journey v1 → v2: student + parent messages, 1-minute sender (#217, #219, `000002`, `000003`).
- **After-payment login fixes:** "Code not coming? Skip it" on `/pay` (choose a password, sign in later with number + password) (#220); "Open WhatsApp to see your code" on `/login` and `/pay`, 1 code/minute (#221); "My school isn't here" always visible (#222).
- Payments: 4 real ₹499; 3 signed in and unlocked, **1 paid but never finished sign-up** (see Studio → Reconciliation / Pipeline → Bought).
- Finding: AiSensy delivers the codes but Android shows **no notification** (Chirag tested); parents asked for 5–7 codes each, each new one cancels the last.

## Review fixes (2026-11-28, branch `claude/nice-knuth-4gpt5w`, both repos)
- **Applied 2026-11-29 after "apply":** `20261128000003_review_fixes` (tests U801–U805): password sign-ups (`password_unverified`)
  no longer unlock a waiting purchase by themselves, they leave a Studio suggestion; they unlock after the first
  WhatsApp code / Google / email-code sign-in. `automation_claim` re-checks Do not contact for interrupted sends.
  `submit_quiz` locks per student + quiz (two tabs can't get a 3rd try).
- Code (no migration): verify-payment / guest-verify check the Razorpay payment is **captured**, for this order, full
  amount, INR (else "confirming", the webhook records it); webhook retries (500) when the student lookup fails
  instead of answering 200; PostHog `before_send` + Sentry scrub phone / payment id / codes from URLs
  (`src/lib/scrub-url.js`); offline watch time is re-sent until all of it is credited (`src/lib/offline-queue.js`);
  Log out first saves offline watch time, then clears this device's downloads and saved Downloads page
  (`src/components/SignOutForm.js`); hand-in "Update" keeps files uploaded a moment ago; Studio delete removes the
  student's whole `submissions/<id>/` folder; health check does a real read; Sheets scripts write form text as plain
  text (no formulas): **re-paste both .gs scripts**; nightly backup includes `whatsapp-media` and goes **red** when
  file-backup secrets are missing; signed-in checkout also checks a waiting purchase on the login phone.
- Website: `/api/lead` retries once and answers 502 when Studio didn't get the lead; the browser keeps it and re-sends
  on the next visit (same reference, counted once). Homepage chat now sends the student's name to Studio. Privacy
  answer no longer says "never shared".
- Coupons can't be ₹0 (database: price 1–100000), so "100% coupon" in tests means a ₹1 coupon.

## Same child, two leads (2026-11-29)
- Cause of the Leads Tracker flood (one paid student, 28 Nov): workshop form with one number, payment on /pay with another
  → two leads; the /pay one had no school and kept being re-added to the sheet. Live data fixed by hand (merged,
  pay-page lead in the trash).
- **Applied 2026-11-29 after "apply":** `20261129000002_lead_name_duplicates` (tests N801–N809). A lead from /pay, the website
  chat or the schools form whose student name (when it first appears) matches an OLDER lead with another phone,
  same class and school or blank, is **held**: not sent to the Leads Tracker, shown in Studio → Pipeline →
  Duplicates → "Same name, different phone". **Same child** = merge (admin_merge_leads), **Different children** =
  release for good. Never merged automatically (two Dhanyas at SVVN). Rows typed in the sheet or Studio are never held.
- Sheet script: a lead whose ID went missing is matched by parent phone + student name; one add per run; leftover
  cells below the data don't count as rows.

## Tomorrow (2026-11-28)
**Chirag**
1. Get the 1 paid-but-stuck family through sign-up (message them, or give Claude the details to set it up).
2. AiSensy → `login_otp1`: check the button type; if One-tap / Zero-tap, change to **Copy code**.
3. Android test: `/login` → Send code → "Open WhatsApp" → type code; and one `/pay` with a ₹1 coupon on a fresh number → sign up with that number → course unlocks.
4. Studio → School outreach: rename "Srvk" (and SVVN if needed) to full school names.
5. Watch WhatsApp journey v2 sends (Studio → WhatsApp → History).
6. SVVN batch starts Sun 29 Nov 10:00 IST: check Module 1 is ready.

**Claude**
1. Check every payment of the last 24 h has a signed-in, unlocked account; report.
2. On "remove it": drop the yellow "wait 10 seconds" box on `/login`.
3. Propose: alert Chirag when a purchase stays pending > 30 min after payment.

## Done 2026-11-01
- `learn.beyondtatva.in` live (GoDaddy CNAME), Supabase Site URL + redirect, Google OAuth origin, Google app **In production**
  (no logo yet: a logo triggers Google brand verification).
- Env vars set (Production): LMS `SUPABASE_SERVICE_ROLE_KEY`, `ENROLLMENT_WEBHOOK_SECRET`; website `ENROLLMENT_WEBHOOK_SECRET`, `LMS_URL`.
- Leads/pipeline migration applied to Supabase.

## Done 2026-11-14 (PRs #153–#156, migrations 20261114000003–06, all applied)
- Login: email + mobile + password, automatic reset email (Resend SMTP), Profile → Password, Studio → New password.
- School Outreach sync fixed (was stuck 8–14 Nov), two status columns, sheet imported once.
- SRVK leads closed (37 Not interested + Poorvi Enrolled, history notes kept).
- CRM: Pipeline filters (school, class, section, siblings, status, source, due, search), group by school, Today school filter.
- New School Leads Tracker sheet (100-school setup) + incremental sync, tested on a copy; red banner if a sheet stops.
- Incident: `RAZORPAY_KEY_SECRET` was overwritten by mistake in Vercel and redeployed; Chirag fixed it the same day
  (payment tested). `SHEETS_SYNC_SECRET` rotated; both sheets re-keyed. Lesson: check the variable *name* before pasting.

## Done 2026-11-15 (PRs #158–#171, all migrations applied to live, production deploy = `main` 42bb9b2, READY)
- Studio tabs prefetch the whole page on hover / focus / touch (faster switching; cold starts on Vercel Hobby remain).
- Pipeline Open / Closed tabs grouped by school → status; analytics trimmed.
- Leads: 30-day trash + restore, merge duplicates. Payments stay void-only (revoke keeps the row); students keep delete-with-name (no undo yet).
- Clickable names everywhere in Studio, lead page, sheet columns on student and lead pages.
- Real watch tracking (parts played) + analytics rebuild + score without active days.
- Watch-tracking audit: 4 ways to fake completion (no-parts save, fake short length, idle-then-dump, inflated learning minutes) closed in `20261115000008` (tests M2d, Z13, Z17d/g, Z18, Z19/b). Next.js upgraded to 16.4.6 (PR #168). `20261115000004_sibling_phones.sql` added: it was applied to live without a file; the SQL was recovered from the live migration history.
- Found: a sheet row needs School, Student name and a **10-digit** parent phone before it syncs (note on the name cell otherwise).
- Live DB caught up: 14 Nov security hardening (`20261114000001`), workshop removal (`…02`), full leaderboard (`…07`), test-account marking (`20261115000006–07`) applied 15 Nov.
- Studio analytics fix (PR #171): "Module watching" always showed 0 started (fetchAll rows read wrongly).
- To check on a phone: play a module 2 min → % rises; drag to the end → not complete.

## Certificates + locked videos (2026-11-15, branch `claude/wizardly-faraday-fng2g6`)
- **Certificates:** premium ivory/gold design (`src/components/Certificate.js`). Unlocks only when every lesson of every module is watched
  (`issue_my_certificate`, migration `20261115000009`, tests K9–K19). A "Coming soon" module or a module with no lessons blocks it.
  ID like `BT-7F3A-C91E`; public check at `/verify/<ID>` shows first name + last initial only. Download = Save as PDF (A4 landscape).
  **Needs "apply" for `20261115000009` before merge.**
- **Locked paid videos (code already on main, switched off):** Chirag: Bunny → Stream library → Security → turn on
  *Embed view token authentication*, copy the token key, add it in Vercel as `BUNNY_EMBED_TOKEN_KEY` (Production + Preview), redeploy.
  Do the Vercel key + redeploy **first**, then switch Bunny on, or videos stop playing in between.

## Left to deploy / switch on (end of 2026-11-15): ALL DONE (Chirag confirmed 2026-11-15)
- [x] Razorpay `refund.processed` webhook event  - [x] Supabase reset template + email limit (+ phone sign-in)
- [x] Backup GitHub secrets  - [x] Vercel Pro / Supabase Pro  - [x] Module videos + weeks in Studio  - [x] Phone check + family test
Full feature audit, flaws and next fixes: **`docs/AUDIT-2026-11-15.md`**.

## Waiting on Chirag (2026-11-14) — superseded: Chirag confirmed all done 2026-11-15
- Old archived sheet ("Workshop Leads v2 … Srvk closed"): delete its two timers (it now fails every 5 min with the old key).
- Clean-up: delete test accounts "Test 1" and the school "lokis school"; merge Poorvi Hegde's duplicate account
  (Studio → People → Duplicates); decide if admin accounts should be left out of Pipeline (Claude: 1-line change).
- Supabase: paste the "Reset Password" email template (docs/login-setup.md step 5); raise email rate limit to ~100/hour.
- Supabase Phone provider + `SEND_SMS_HOOK_SECRET` so students can sign in by typing their mobile (step 6). Optional.
- Start Meta Business verification + a dedicated WhatsApp number (needed for WhatsApp automations and codes).
- Before the Durga workshop (Fri 20 Nov): enter forms in the School Leads Tracker; check Studio → Pipeline → Durga.
- Parent consent text: mention the XP leaderboard (first name + initial; opt-out in Profile).
- Real Module 0 videos; set each paid module's week in Studio → Content (Batch 1 starts 15 Nov 2026).

## Backlog (owner → task)
**Claude (lead: database, security, integrations)**
- Certificates: completion rule, certificate ID, public QR verification page, PDF.
- ~~Resend email sender~~ done (SMTP set). Login/reset email templates: Reset Password template given 2026-11-14.
- **Next: automations.** Message queue + templates + opt-in/do-not-contact checks + send log + scheduled sender.
  Email first (works now): welcome / how to log in, "module opens Sunday", inactive 7 days, payment received,
  "Send payment link" status → message. WhatsApp after Meta verification. Automations page in Studio shows sent/failed.
- CRM v2: per-person timeline (calls, messages, payments, progress) and auto follow-up tasks.
- Optional: hide admin/test accounts from Pipeline and analytics.
- Students: 30-day undo for account deletion (needs auth-account handling). Sheet: make "Not synced" rows obvious (red cell + count in A1).
- Bunny Stream signed playback for paid modules (on hold).
- **Play Store app** (TWA, no payment inside the app): checklist and status in `docs/PLAY-STORE.md`. Code side done; waiting on Chirag's Play Console account.
- Automations (WhatsApp provider + email), CRM: after launch.
- Interactive video editor (questions on the video timeline): later.

**Codex (builder: UI tasks, small PRs)**
- Earlier list (PWA install prompt, in-app browser warning, Profile edit + Help page, loading skeletons) is **done**. No open Codex task: wait for Claude to write the next one.

Codex tasks that need a table, an API route or auth changes: stop and hand back to Claude (Claude builds all SQL/backend).

## Monitoring (2026-11-20)
- PostHog (analytics) and Sentry (errors) via `src/instrumentation-client.js` + `src/instrumentation.js`. Keys are in
  Vercel. Minors: account id only, no names/emails/phones; recordings mask all text/inputs and block media.
- PostHog: page views, clicks, web vitals, heatmaps, exceptions, masked recordings. Funnel events: `signed_up`,
  `onboarding_completed`, `checkout_started`, `payment_completed` (once per payment, server: `src/lib/track.js`),
  `lesson_completed`, `quiz_submitted` (browser: `src/lib/track-client.js`). Website pages tag `app: website`.
- Sentry: errors (incl. error pages), 20% tracing, warn/error logs, replays on error only (masked), release = commit,
  cron monitor `whatsapp-automations` (/api/automations/run), uptime monitors for both sites.
- Tracking is tag-based so new content needs no code: lesson events carry `module`, `module_title`, `lesson_n`,
  `lesson_title`; `quiz_submitted` carries `quiz_title`; WhatsApp sends emit `whatsapp_sent|failed|opted_out` with
  `rule_key` + `campaign` (no phone/name, not a person). Person props: `role`, `grade`, `paid`. Studio → Analytics →
  Live tracking (`/admin/analytics/live`, `src/lib/monitoring.js`) groups by these tags.

## Class competition (2026-11-25)
Migration `20261125000001_class_section_race` applied live 25 Nov after "apply" (recorded as `class_section_race`; do not apply again). Optional `profiles.section` (A-F), `school_races` window, `school_race()` returns leading class names only. SVVN: 26 Nov 08:00 to 28 Nov 08:00 IST. Password sign-up limit is 150/hour, 300/day per IP while a race is on.

## Studio hardening + module analytics (2026-12-02, branch `claude/jolly-newton-m6s5xw`)
Migration `20261202000002_studio_hardening_module_analytics` **applied to live 2026-12-02 after "apply"** (do not apply again; tests H901–H911, R901–R914). **Merge this branch right away:** the live `redeem_access_key` now answers JSON, and the old `/unlock` code treats a wrong key as success. Found while applying: `20261201000001_phone_squatting` (PR #244) is **not** in the live migration history.
- **Admin check:** every Studio page, server action and the Pipeline CSV export now asks the database `is_admin()` first
  (`requireAdmin` / `adminPage` / `studioClient` in `src/lib/supabase/server.js`). Before, pages trusted `profiles.role`,
  so someone removed from `studio_admins` still saw Today (all leads) and student login emails via the service role.
- **School keys:** `redeem_access_key` returns `{ok, course}` / `{ok:false, error}` and counts wrong/used keys per account
  (10/hour, 30/day, table `key_redeem_misses`); keys could be guessed before. Callers: `/unlock`, sign-up chat.
- **Safe deletes:** deleting a module / lesson / quiz / assignment that students have data on asks for its exact name
  (`admin_content_usage`, checked on the server). PDF/newsletter delete and "Give access" ask first; Give access never
  overwrites a paid/key access. Approve, End race, Revoke teacher, Give access now show errors (`src/app/admin/StudioAction.js`).
- **No silent 1,000-row cut:** Pipeline + CSV use `admin_pipeline_all` (JSON); People, keys (no 500 cap), notes,
  enrollments, reconcile, quiz results page through all rows (`src/lib/fetch-all.js`). One formula-safe CSV writer (`src/lib/csv.js`).
- **Quiz counts** skip test/duplicate accounts (`admin_quiz_stats`); quiz results mark them "Test account".
- **Analytics → Modules** (`/admin/analytics/modules`, `/[id]`): per module who can open it, started / watching /
  finished / stopped (no activity in that module for 3/7/14 days) / not started, with names and %; per lesson drop-off;
  quiz (passed, tried, not tried + names), assignments (handed in, marked, not handed in + names), PDFs (opened by whom,
  opens, downloads). CSV per filter. "Started" = really played part of a lesson. SQL: `module_progress` (internal),
  `admin_module_overview`, `admin_module_report`, `admin_funnel`. Overview counts in SQL (no whole-table loads); per-lesson
  "Module watching" card moved to the module page; Needs a nudge shows the student's current module.
- **Speed** (Sentry, 14 days: Studio home p50 2.2 s, Pipeline p95 11 s): admin check runs beside the page reads,
  `getStudioCourse` (no admin progress, no session wait), student page 3 → 1 round trips, Studio home links prefetch only
  on intent, saves refresh Studio pages only (content saves still refresh everything).
