# Codex tasks: colour + life pass (LMS and website), 2026-12-11

Foundation is on `main` (Claude, PR `claude/studio-colours`, built on top of the lavender redesign #307). **Use it, don't rebuild it.**

## What already exists (use these)
- **Studio section colours** (CSS tokens in `src/app/globals.css`, light + dark): `teach` (violet), `people` (green),
  `grow` (orange), `overview` (= brand indigo). Tailwind classes: `bg-teach`, `text-teach`, `bg-teach-soft`,
  `border-teach/40`, same for `people` and `grow`.
- `src/components/ui.js`: `IconTile`, `Badge`, `Progress` accept `tone="teach" | "people" | "grow" | "overview"`.
  `toneClass(tone)` = soft background + text; `toneFill[tone]` = solid fill.
- `src/lib/nav.js`: every Studio link has `section` + `tone`; `studioSectionFor(pathname)` returns the link a page belongs to.
- Shell: navy floating Studio sidebar, colour strip + section label in the top bar (Studio pages outside the sidebar,
  e.g. Reconciliation, show plain "Studio" in indigo).
- From the lavender redesign (#307), already everywhere: page content rises in (`bt-page`), `bt-lift` = hover lift for
  cards that are links (never on static cards), animated progress bars and rings.
- `SectionDot tone="…"` (ui.js): the small coloured dot before a heading. Use it, never copy the span.
- Section map: Teach = Content, Quizzes, Assignments · Students and payments = Payments, Schools & people,
  School keys, Races and batches (Reconciliation page too) · Grow = Pipeline, Outreach, Analytics, Live tracking, WhatsApp.

## Rules for every task
- UI only. Don't touch `supabase/**`, `src/app/api/**`, `src/lib/supabase/*`, `src/proxy.js` (AGENTS.md).
- One task = one PR, branch `codex/<task>` from latest `main`. `npm run lint`, `npm test`, `npm run build`.
  Screenshots at **375px and 1280px, light and dark** in the PR. End with "Ready for Claude's review."
- Colour carries meaning, it isn't decoration: a page uses **its own section tone** plus success/warning/danger for
  status. No new hex colours in components; use tokens. Text on a tone must stay readable (use `text-<tone>` on
  `bg-<tone>-soft`, or white on `bg-<tone>`).
- Motion: short (≤ 300 ms), only `transform`/`opacity`, and every animation off under `prefers-reduced-motion`.
- Copy: plain English for 13–15 year olds and parents. No new features, no fake numbers.

---

## Part A — Studio (admin), page by page

### A1 `codex/studio-tones-teach`: Content, Quizzes, Assignments
- Stat cards / icon tiles on these pages use `tone="teach"` (status badges keep success/warning/danger).
- Primary action buttons stay `btn-primary` (brand). Section headers inside cards: small `teach` dot like Studio home.
- Assignments marking queue: "To mark" count as a `teach` badge; marked rows fade to muted.
- Done when: the three pages read as one violet family next to the sidebar.

### A2 `codex/studio-tones-people`: Payments, Reconciliation, Schools & people, School keys, Races
- `tone="people"` for tiles/stats. Reconciliation mismatches stay `danger`.
- Races: the live race card gets a thin `people` progress line for time left.

### A3 `codex/studio-tones-grow`: Pipeline, School outreach, Analytics, Live tracking, WhatsApp
- `tone="grow"` for tiles/stats and the active tab pill in Analytics tabs (`AnalyticsNav.js`) and WhatsApp tabs.
- Pipeline stage cards (1. Lead … 5. Bought): one colour ramp from muted → `grow` → `success` for Bought, so the funnel
  is readable at a glance. Same ramp in the Analytics "Student journey" bars.
- Outreach status chips: Not contacted = neutral, in progress (Called…Workshop confirmed) = `grow`, Workshop done /
  Partner = success, Dropped/Closed = muted. Keep the exact status words.

### A4 `codex/studio-today`: Today page
- Group the day into three coloured blocks with the section dot: "Teach" (to mark), "Students" (paid not signed in),
  "Grow" (follow-ups due, schools due). Empty block = one muted line "Nothing here today", not hidden.
- Overdue items get a `danger` left border.

### A5 `codex/studio-empty-loading`: empty and loading states
- Every Studio list uses `Empty` with the page's tone icon tile instead of plain text.
- `loading.js` skeletons for admin pages that lack one (people, outreach, content, analytics/*).

---

## Part B — Student app ("add life", kids aged 13–15)

### B1 `codex/student-module-colours`: one colour per module
- Give each module a fixed accent (website module cards: amber, orange, pink, teal, blue, purple for 0–5; modules
  after 5 repeat the cycle). Split parts ("Module N · Part X") keep their module's colour.
  Put the map in `src/components/course.js` (one object, static Tailwind classes).
- Use it on: module cards (left border + "Module N" label), course page header, lesson page breadcrumb, progress
  ring on Progress page per module. Same module = same colour everywhere, website included.

### B2 `codex/student-celebrations`: small wins feel like wins
- Lesson complete / quiz passed / module finished: a short confetti or star burst (pure CSS, ≤ 1 s, no new
  dependency) + the existing message. Quiz pass shows AI points gained counting up.
- Under reduced motion: no burst, message only.

### B3 `codex/student-dashboard-polish`
- Dashboard hero: keep the indigo card, add a soft gradient (indigo → violet) and the module accent on the
  "next step" button row. AI points ring animates from 0 on first view of the day only.
- Top learners: the student's own row highlighted; top 3 get gold/silver/bronze dots.
- Remove the large empty right card when "All modules are out" has nothing else to say (merge into the hero).

### B4 `codex/student-micro-motion` (small: the redesign did most of this)
- Check every card that is a link has `bt-lift`; add it where missing.
- Module list items stagger in (40 ms apart, max 6) on the Course page.

---

## Part C — Website (`BEYOND-TATVA-web`, static HTML + `assets/css/*.css`, `assets/js/*.js`)

Claude reviews these too. Never add a root-level `.md`/`.js` file to the website without checking `.vercelignore`
(root `*.js`/`*.md` are excluded from deploys; `docs/` folders are **not**, so don't add one there).
Test at 375px and 1280px, check Lighthouse mobile before/after (paste both scores).

### C1 `codex/web-mobile-hero` (highest priority: most parents arrive on a phone from WhatsApp)
- At 375px the sticky "₹499 / Join now" bar covers the hero cards ("modules, one payment", "7 day refund").
  Show the sticky bar only after the hero has scrolled out of view.
- The Loki chat card in the hero takes a full phone screen. On mobile, collapse it to one row
  ("Ask Loki · 4 quick taps → unlock Module 0") that opens the chat in a bottom sheet.
- Don't open the Loki popup on first page load. Open it on a tap, or after 25 s / 50% scroll, at most once per visitor.
  A modal before the parent has read anything costs sign-ups.

### C2 `codex/web-proof`: real proof section (no fake content)
- New section after the stats strip: "Real classes in Udupi". Workshop photos from `website images/` /
  `assets/photos` (**Chirag approved showing students' faces, 2026-12-11**), plus mentor intro (photo, name, one line).
- **No testimonials section** (Chirag, 2026-12-11: not required). Never invent quotes or numbers.

### C3 `codex/web-tools-section`: "Not just ChatGPT"
- The floating tool logos leave a large empty area on desktop. Use a tidy grid (4 × 2 desktop, 2 × 4 phone): logo,
  name, one line "what it's best for". Keep the "not linked to these companies" note.

### C4 `codex/web-consistency`
- Section widths differ (FAQ is narrower than the rest). One max width and one heading style across sections.
- Module cards: reuse the same module colours as the LMS (B1).
- Pricing card: add the module accent strip on top and keep it the only gradient button on the page, so "Join now"
  is the obvious action.

### C5 `codex/web-speed`
- Hero character image and module thumbnails: serve WebP/AVIF at the shown size, `loading="lazy"` below the fold,
  width/height set (no layout shift). Target: LCP < 2.5 s on Lighthouse mobile.

---

## Part D — Onboarding and loading (added 2026-12-12, Chirag)

Same rules as above. UI only: `src/app/onboarding/*.js`, `src/components/*`, `loading.js` files, `globals.css`.
Don't touch `src/app/api/**` (the lead-match and sign-up routes already save consent). Every animation: transform/opacity
only, ≤ 400 ms per step, off under `prefers-reduced-motion`, no new dependencies, smooth on a ₹10k Android phone.

### D1 `codex/onboarding-reward`: sign-up feels like a reward, talks like a person
Files: `src/app/onboarding/OnboardingChat.js`, `LeadMatch.js`, `SignupStart.js`.
- **Progress you can feel:** keep "Step N of M" but make the bar a row of dots that fill as answers land; each answer
  pops a small ✓ and "+1" sparkle into the bar. Last step: bar glows full before submit.
- **Talks like a human:** Loki shows a typing indicator (three dots, 400–900 ms based on message length) before each
  question. Questions reuse what was just said: "Nice to meet you, Ananya! Which class are you in?",
  "Udupi's SVVN, great. Who should we WhatsApp about your progress?". Short, warm, no exclamation spam
  (max one "!" per message), no slang. Keep the Kannada lines; same tone.
- **Number matches a lead we already know (LeadMatch card):** replace the implied consent ("Tapping Yes means you
  agree…") with an **explicit consent tick** above the button: "I'm the parent or guardian and I agree to
  {first name} using Beyond Tatva." The Yes button stays disabled until it's ticked. Same tick on the Edit form.
  Copy for the card: "We think we know {first name} already, from {school or 'our workshop'}. Is this right?"
  Students are minors: this is the parent's real consent, so never pre-tick it.
- **Welcome moment (not cringe):** after the last answer saves and before redirecting, show a full-screen
  "Entering the AI world" moment of ≤ 2.5 s: the Beyond Tatva mark, the orbit rings expanding outward, a soft
  lavender light sweep, then "Welcome, {first name}. Module 0 is ready." and the page fades into the dashboard.
  No confetti rain, no sound, no emoji wall. Tap anywhere skips it. Reduced motion: just the text for 1 s.
  Shown once per account (localStorage key), never on later logins.
- Done when: a full sign-up at 375px (student path, parent path, teacher path and the lead-match card) is recorded in
  the PR as screenshots of each step plus the welcome moment, light and dark.

### D2 `codex/loading-everywhere`: waiting never feels stuck
- **Every route has a loader.** These Studio pages have no `loading.js` (blank screen while data loads): enrollments,
  crm, pipeline/lead/[id], pipeline/merged, pipeline/trash, pipeline/duplicates, content, access, quizzes,
  quizzes/[id], outreach, races, today, reconcile, analytics, analytics/modules, analytics/modules/[id],
  analytics/students, analytics/students/[id], analytics/live. Add a skeleton shaped like each page
  (`LoadingSkeleton` + `bt-skeleton` shimmer). Studio skeletons: no facts, just the shape (Chirag works fast there).
- **Student and sign-up loaders use `FactLoader`.** Make it more alive: after 4 s show a calm second line
  ("Still loading, almost there…"); after 12 s show "Slow connection? Keep this page open." with a Retry button
  (`router.refresh()`). The orbit keeps moving the whole time so it never looks frozen.
- **Fix the facts list** (`src/components/FactLoader.js`); several break project rules:
  remove the two **streak** lines (streaks were removed by Chirag), the FOMO lines ("Your classmates are learning AI
  right now. Don't let them get ahead!", "Jobs that use AI are growing fast…"), and any number we can't source
  ("up to 20% better focus", "2x better"). Replace with true, checkable facts (e.g. AlphaFold protein structures, the
  origin of "robot", ChatGPT's 2-month growth) and plain study tips with no made-up numbers. Aim for 20 entries;
  put the source for each fact in a code comment. Add a Kannada version of each line for `lang="kn"`.
- **Buttons that wait** (save, submit quiz, pay, upload): show a spinner inside the button and keep its width, so
  nothing jumps. Check every `pending` state in `src/app/**` client components.
- Done when: throttled to "Slow 3G" in Chrome, every page in the app shows something moving within 150 ms, and the
  PR lists any page that still shows a blank screen.
