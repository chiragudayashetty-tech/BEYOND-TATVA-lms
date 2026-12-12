# WhatsApp Automation Manual (Studio → WhatsApp)

A complete guide for the Beyond Tatva team, with worked examples. Read Part A once. After that, use Parts B–F as a reference.

**Contents**
- A. How it works
- B. First-time setup (step by step, with examples)
- C. Building rules: every field explained
- D. Worked examples: 10 complete rules, field by field
- E. The other tabs (Funnel, Calendar, Audiences, Broadcast, Messages, Settings)
- F. Daily routine, safety checklist and troubleshooting

---

## Open the WhatsApp dashboard

**Overview** opens first. Check sending health and test mode, then the live message totals. The volume chart groups messages by their creation day in India time. Select **Daily counts** for the numbers behind the bars. The seven-day delivery rate is the share marked sent among sent and failed messages. Read receipts are available in AiSensy.

**Next 12 hours** combines scheduled rules with messages already waiting. Switch to 24 or 48 hours to look further ahead. The schedule shows eligible recipients, queued numbers and recorded delays. Payment and login messages appear after the event happens. If the schedule is unavailable, open **Messages → Waiting** to inspect existing queue entries.

Use the **Student funnel** to see the count at each stage and the percentage of the preceding stage. Select **Explore** to inspect its rules. **Top rules this week** ranks rules by live sends.

## A. How it works

### A1. The flow of one message

```
 TRIGGER            WAIT              CHECK                     SEND                         STOP
 something     →   right away    →   is this person in the  →  the template group:      →  stops when they pay
 happens or        after 2 h         audience? do the           English to the student,      (conversion rules),
 a clock time      1 day before      conditions match?          Kannada to the parent        or when the stop
                                                                                              condition is met
```

**Example:** Ravi's mother starts paying, then closes the page.
→ After 60 minutes with no payment, the event *Payment abandoned* fires.
→ The rule "Payment abandoned – 1 h" waits 0 minutes.
→ It checks: Has paid = No.
→ It sends `pay_reminder` in Kannada to the parent.
→ If she pays before the 24-hour follow-up is due, that follow-up is cancelled automatically.

### A2. Words used in this manual

| Word | Meaning |
|---|---|
| **Template** | A message pre-approved by WhatsApp in AiSensy. You can't send free text to people who haven't messaged you. |
| **Template group** | The English and Kannada versions of the same template, paired by a shared group name. |
| **Event** | Something a person did, or a date arriving: first login, quiz failed, payment abandoned, offer ends… |
| **Rule** | "When ___ happens, wait ___, if ___, send ___ to ___." |
| **Audience** | A saved group of people (by school, class, stage…), reusable in many rules. |
| **Condition** | An extra check inside a rule (Has paid = No, Class = 9 …). |
| **Mode** | Off (nothing sent), Test (only to your test number), On (real families). |
| **Decision log** | The record of *why* each person did or didn't get each message. |

### A3. Built-in safety: you can't switch these off by accident

1. **Re-check before sending.** Every waiting message is checked again at the moment it's sent. If the person paid, opted out or no longer matches, it's skipped.
2. **Caps per number.** Each number gets at most 1 marketing and 2 utility messages a day, plus the weekly limit (default 7). Messages over the cap wait for the next day or are dropped after the rule's *expiry*.
3. **School hours.** A student's own number gets no messages during school hours (default Mon–Sat, 08:30–15:30). Parents can get messages any time.
4. **Opt-out.** Anyone who replies STOP, or is marked Do not contact, never gets anything again.
5. **Paying stops selling.** Rules marked *Conversion* stop the moment the family pays, by any route.
6. **New rules start Off.** Nothing is sent until you choose Test or On.
7. **Master test switch.** While *Send only to my test number* is ticked (Broadcast → settings), **everything** goes only to you.

### A4. Language rule

| Who receives | Language sent |
|---|---|
| Parent's number | Kannada version of the group. If there isn't one: English, but only if *parent English OK* is ticked. Otherwise it's skipped. |
| Student's own number | English version. |

---

## B. First-time setup (do once, in this order)

### B1. Create the templates in AiSensy
1. In AiSensy, create a template and choose the **category**:
   - **Marketing** for offers, reminders to buy and nudges.
   - **Utility** for account, payment and class information.
2. Put a numbered blank where a name or other detail goes: `{{1}}`, `{{2}}`…
3. Submit it and wait for approval.
4. Create a **campaign** for it in AiSensy (API campaign). Note the **exact** campaign name.

**Example: welcome pair**

English (`bt_welcome_en`):
```
Hi {{1}}, welcome to Beyond Tatva! 🎉 Your free Module 0 is unlocked. Start here: learn.beyondtatva.in
```
Kannada (`bt_welcome_kn`):
```
ನಮಸ್ಕಾರ! 🙏 {{1}} ಇಂದು Beyond Tatva ಗೆ ಸೇರಿದ್ದಾರೆ. ಉಚಿತ Module 0 ಆರಂಭವಾಗಿದೆ. ಅವರ ಪ್ರಗತಿಯನ್ನು ನಾವು ನಿಮಗೆ ತಿಳಿಸುತ್ತೇವೆ.
```
> Have a Kannada speaker check every Kannada text before you submit it.

### B2. Add each template in Studio → Templates
1. Click **Create template**.
2. Fill in the form:

| Field | Example | Notes |
|---|---|---|
| Display name | Welcome (EN) | Only you see this. |
| AiSensy campaign name (exact) | `bt_welcome_en` | One wrong letter and the send fails. |
| Category | Marketing | Same as in AiSensy. Decides which daily cap it uses. |
| Language | English | |
| Body text | paste the approved text | Used for previews only. |
| Blank `{{1}}` | *Student first name* | Pick from the list, or *Fixed text*. |
| Media type | None / Image / PDF / Video | Only if the AiSensy template has a header. |

3. Tick **Can be sent**, then **Save template**.
4. Repeat for the Kannada version. For it, set Blank `{{1}}` to *Student first name* as well: the parent reads their child's name.

> ⚠️ **A template without *Can be sent* shows as "· not ready" in rules and sends nothing.** This is the most common setup mistake.

### B3. Pair the languages (Templates → pairing controls)
1. Give both versions the **same group name**, for example `welcome`. Use only lowercase letters, numbers and `_`.
2. Only when there's no Kannada version and English is fine for parents, tick **parent English OK** on the English one.

**Result:** the rule's list shows *"Welcome (EN) + Welcome (KN)"*. Choose that once, and each person gets the right language automatically.

### B4. Settings tab
| Setting | Recommended start | Why |
|---|---|---|
| Marketing per number per day | 1 | WhatsApp quality rating; nobody likes two sales messages a day. |
| Utility per number per day | 2 | |
| Weekly limit per number | 5–7 | Backstop across all rules. |
| School hours | 08:30–15:30, Mon–Sat | Students' phones stay quiet in class. |
| Workshop-completed status pattern | `workshop done` | The text in the lead sheet's status column that means the workshop happened. |
| Callback status pattern | `call back\|callback` | `\|` means "or". |

### B5. Broadcast tab → settings box
- **My Indian WhatsApp number:** your test number, 10 digits.
- **Send only to my test number:** keep this **ticked** until you've tested everything. Untick it on go-live day.

### B6. Audiences (optional but useful)
**Audiences → new audience.** Example:

| Field | Value |
|---|---|
| Audience name | Class 9 – St Mary's – not enrolled |
| Recipient | Parent |
| School | St Mary's |
| Class | 9 |
| Stage | Not enrolled |

Save it. It now appears in every rule's **Saved audience** list. If a rule was already open, close and reopen it.

### B7. Check the sender
The Google Apps Script sender sends waiting messages through AiSensy every 5 minutes (up to 100 each time). To check it:
1. Send a test from any rule.
2. Within 1–2 minutes it should reach your phone, and **Messages** should show *Sent*.
3. If it stays *Waiting*, open Apps Script → Triggers. There must be a time-driven trigger for `sendWhatsApp` that runs every 5 minutes. In the sheet, **Beyond Tatva sync → Check sync (fix timers)** sets it up.

---

## C. Building a rule: every field explained

Go to **Rules → New rule**.

### C1. Basics
- **Title:** say what it does and when. ✅ "Payment abandoned – 1 h nudge (parent)". ❌ "Rule 3".
- **Description:** optional notes for the team.

### C2. When (timing)

| Timing | Use it for | Example |
|---|---|---|
| **After event** | Reacting to something a person did | 2 h after *Quiz failed* |
| **Before event** | Reminders before a known date | 1 day before *School offer ends* |
| **Once** | One fixed date and time | 15 Jan, 18:00 |
| **Daily** | Every day at a time | Every day 18:30 |
| **Weekly** | Chosen weekdays | Mon, Thu at 18:00 |
| **Monthly** | A day of the month | Day 1 at 10:00 |
| **Check** | Daily scan: whoever matches the conditions that day | Daily 19:00, days since last learning > 5 |
| **Inactivity** | Nobody did X for N days | No learning for 3 days |

*Before* only works with dated events: offer ends, doubt session, calendar entry and content release.

### C3. Events

| Stage | Events |
|---|---|
| Leads | Workshop completed (lead status), Callback requested (lead status), School offer ends |
| Account | Account created, First login, Came back (login, max once a day), Enrolment |
| Learning | Module unlocked, Module started, Video reaches % (10–100), Video completed, Quiz passed / failed, Assignment submitted / reviewed, Module completed, N modules completed, AI Points reach N, School rank reaches N, Streak reaches N weeks |
| Payment | Payment started, Payment failed, Payment abandoned (unpaid after 60 min) |
| Paid | Payment successful, Paid course access granted |
| Finished | Course completed, Certificate issued |
| Other | WhatsApp opt-out, New content released, Doubt session, Custom calendar date |

Some events take extras. For *Video reaches %*, choose 50 and module 1, for example. For *AI Points reach*, enter 500.

### C4. Who: audience and conditions
- **Saved audience:** pick one, or leave *Everyone who matches*.
- **Conditions:** add rows. Each row is *Field – Rule – Value*.
  - The top group is **all conditions** (AND) or **any condition** (OR). Groups can contain groups, up to 3 levels.
  - Module fields (video %, quiz status…) ask for a **Module**. *Same module as the event* means the module that fired the event.
  - **Missing data never matches**, except with "is empty".

**Condition examples**

| You want | Build it as |
|---|---|
| Not paid yet | Has paid **is** No |
| Class 8 or 9 | Class **between** 8 and 9 |
| Didn't log in this week | Days since last login **is above** 7 |
| Watched less than half of the module that fired | Video watched % (Same module as the event) **is below** 50 |
| Failed or never tried quiz 1 | **any condition**: Quiz status (Module 1) **is** Tried, not passed · Quiz status (Module 1) **is** Not started |
| Hasn't already got the price message in 14 days | Templates already sent **does not contain** `bt_courseprice` (look back 14 days) |
| Only St Mary's, not paid, and either inactive 3+ days or under 30 % video | **all**: School is St Mary's · Has paid is No · **any**: [Days since last learning above 3 · Video watched % (current) below 30] |

### C5. Stop when
Use this for repeating rules. When it becomes true, no more sends. Example: *Module completed (Module 1) is Yes* stops a "keep going with Module 1" reminder.

### C6. Send
- **Send to:** Student / Parent / Both. With *Both*, each gets their own language.
- **Template group:** the pair from B3.
- **Media:** only if the template has a header image, PDF or video.

### C7. How often
| Frequency | Means | Example |
|---|---|---|
| Once per person | Ever, once | Welcome |
| Once per event | Each time the event happens | Each failed quiz |
| Once per module | Once for each module | "Module N unlocked" |
| Recurring | Repeats with **max sends** and a **gap** | Weekly digest, max 8, gap 7 days |

### C8. Advanced
- **Purpose:** *Conversion* stops when they pay. *Learning* and *Service* keep going after payment.
- **Priority:** if two rules want the same slot on the same day, the higher number goes first.
- **Expiry (hours):** if a message can't go out within this time because of caps or school hours, it's dropped. Use 24 for most rules and 2–4 for time-critical ones like "session starts soon".
- **Include past:** Off means only events from now on. On means people whose event already happened also get it. Use this carefully: it can send to many people at once.

### C9. Save, preview, test, switch on
1. **Save rule.** It's created **Off**.
2. Read the **Preview**:
   ```
   42 recipient numbers (31 people) match · 31 parent · 11 student
   Example names: Aarav, Diya, Kiran, Meera, Rohan
   Not included
     Already paid: 18
     Conditions not met: 140
     No Kannada version of this template: 6
     Opted out: 3
   Example message for Aarav
     Hi Aarav, welcome to Beyond Tatva! 🎉 Your free Module 0 is unlocked…
   ```
   - "Some message values are missing" means a blank has nothing to fill it. Fix the template mapping.
   - If you edit the audience or conditions, the preview says *"You changed the rule. Save it to update this preview."* Save, and it refreshes.
3. **Send test to saved test number:** the real message, filled in for one real match, goes to your phone only.
4. Set **Mode → Test** for a day. Real triggers run, but everything goes to you.
5. Set **Mode → On**. You'll be asked to confirm.

**Other buttons:**
- **Duplicate:** makes a copy, which starts Off.
- **Archive:** hides the rule and cancels its waiting messages.
- **Restore:** brings an archived rule back, still Off.

---

## D. Worked examples: 10 complete rules

Each block is exactly what to fill in. "—" means leave the field at its default.

### D1. Workshop thank-you + price (leads → account)
| Field | Value |
|---|---|
| Title | Workshop done – thanks + price (parent) |
| When | After event · **Workshop completed** · 120 min |
| Conditions | Has paid **is** No |
| Send to | Parent |
| Template group | Workshop thanks (EN + KN) |
| How often | Once per person |
| Purpose | Conversion |
| Expiry | 24 h |
| Include past | Off |

*Why:* the parent is most interested on the day of the workshop. 2 h later they're home.

### D2. Callback requested
| Field | Value |
|---|---|
| Title | Callback requested – we'll call you |
| When | After **Callback requested** · 0 min |
| Send to | Parent |
| Template group | Callback confirm |
| How often | Once per event |
| Purpose | Service |
| Expiry | 4 h |

### D3. Welcome on first login
| Field | Value |
|---|---|
| Title | Welcome – first login |
| When | After **First login** · 0 min |
| Send to | Both |
| Template group | Welcome (EN + KN) |
| How often | Once per person |
| Purpose | Service |

### D4. Didn't start Module 0 within 2 days
| Field | Value |
|---|---|
| Title | No learning 2 days after signup |
| When | **Inactivity** · what: learning · 2880 min (2 days) |
| Conditions | Days since registration **is below** 10 · Modules completed **is** 0 |
| Send to | Student |
| Template group | M0 reminder |
| How often | Once per person |
| Purpose | Learning |

### D5. Quiz failed – encourage retry
| Field | Value |
|---|---|
| Title | Quiz failed – try again (student) |
| When | After **Quiz failed** · 60 min |
| Conditions | Quiz status (Same module as the event) **is** Tried, not passed |
| Stop when | Quiz status (Same module as the event) **is** Passed |
| Send to | Student |
| How often | Once per event |
| Purpose | Learning |

*The stop condition means that if they passed in that hour, nothing is sent.*

### D6–D7. Payment abandoned: a 2-step sequence (make two rules)
| Field | D6 | D7 |
|---|---|---|
| Title | Payment abandoned – step 1 | Payment abandoned – step 2 |
| When | After **Payment abandoned** · 0 min | After **Payment abandoned** · 1440 min (24 h) |
| Conditions | Has paid **is** No | Has paid **is** No |
| Send to | Parent | Both |
| Template group | Pay reminder | Last chance |
| How often | Once per event | Once per event |
| Purpose | Conversion | Conversion |

In **Journey map**, these show as steps 1 → 2 under *Payment abandoned*. If the family pays after step 1, step 2 is cancelled.

### D8. Payment failed – help
| Field | Value |
|---|---|
| When | After **Payment failed** · 15 min |
| Send to | Parent |
| Template group | Payment help (with "Call us" button) |
| Purpose | Conversion |
| Expiry | 6 h |

### D9. School offer ending (uses Calendar)
1. **Calendar → new entry:** What is it? **Offer**. Title "St Mary's ₹999 offer". Starts: 31 Jan 23:59. School: **St Mary's**. Saving sets the school's offer end.
2. Rule:

| Field | Value |
|---|---|
| When | **Before** event · **School offer ends** · 1440 min (1 day) |
| Conditions | Has paid **is** No |
| Send to | Parent |
| Template group | Offer ends |
| Purpose | Conversion |

Only St Mary's families get it. If you move the offer date in Calendar, waiting reminders move with it: the old ones are cancelled and new ones made.

### D10. Weekly progress digest to parents
| Field | Value |
|---|---|
| When | **Weekly** · Sun · 18:30 |
| Conditions | Has course access **is** Yes · Days since last learning **is below** 14 |
| Send to | Parent |
| Template group | Weekly digest (blanks: student name, video %, quiz, assignment) |
| How often | Recurring · max 12 · gap 7 days |
| Purpose | Learning |

---

## E. The other tabs

### E1. Journey map

Follow each connected row from its trigger through the audience check to the recipient and template. Open a template title to see its saved message text, language and campaign. Rules in separate rows run independently. A stage’s people count covers the whole stage, even when the rules are filtered.

Choose **Live student journey** to focus on enabled personal-event rules. **Current automations** also includes scheduled rules, older automations and broadcasts. **Include archived** adds retired rules. Choose an audience or template group to find the rules that reference it. A selection with no matches means there is no matching path in the current view.

A student’s own number and their parent’s number can follow different language paths. A missing active version is shown at the end of its path. **Edit rule** opens the existing editor, where you can preview matching people and exclusions. **Add rule** is available at an empty funnel stage.

### E2. Calendar
Kinds: **Doubt session**, **Offer** (needs a school), **Content release**, **Custom**.
- Example: a doubt session on Sat 4 pm for everyone, with a rule "2 h **before** Doubt session" → students get a reminder at 2 pm.
- Moving or deleting an entry cancels reminders still waiting for the old time. The screen warns you first.

### E3. Audiences
Saved groups for rules and broadcasts. Rename or edit an audience, and every rule using it follows from its next run.

### E4. Broadcast
A one-off message to an audience, for example an announcement or a festival greeting.
1. Pick the audience and template.
2. Fill in any fixed blanks.
3. Click **Send test to me**.
4. Click **Schedule broadcast**, now or at a set time.

The same caps, opt-outs and test switch apply.

### Student journey and rule limits

Open **Journey map → Live student journey** to follow live rules from sign-up through later events. Each entry shows the wait, template category, recipient and audience. Tap the audience name to inspect it. Earlier sign-ups are excluded when the audience has a registration start date.

**Rules → select a rule → Sending limits** shows the daily, weekly and first-day allowances. Marketing templates consume the marketing allowance even for a service rule. WhatsApp may decline them with error 131049.

### E5. Messages and the decision log
- **Find a person** searches the queue by phone or name across queue history. Use **Older messages** after the first 100 matches. Enter a full phone number to see decisions, including skips before queuing. For name searches, open a match’s decision log.
- **Messages:** each queued message with its status: *Sent*, *Waiting*, *Failed*, *Not sent* (skipped, with the reason), *Opted out*.
- **Decision log** (from a rule or a person): *why* each message went out or not. Example lines:
  - `queued` – Payment abandoned – step 1 – Diya – +91 •••••4521
  - `skipped` – Already paid
  - `delayed` – School hours (student number)
  - `cancelled` – Cancelled: payment received

### E6. Templates
Create, edit, duplicate or delete templates, tick **Can be sent**, and pair languages. Deleting a template that rules use makes those rules skip with "No template".

---

## F. Daily routine, go-live checklist, troubleshooting

### F1. Go-live checklist
- [ ] Templates approved in AiSensy; campaign names copied exactly; **Can be sent** ticked
- [ ] English + Kannada paired (same group)
- [ ] Settings: caps, weekly limit, school hours
- [ ] Test number saved; a test message reached your phone (sender works)
- [ ] Each rule: preview checked, test send checked, one day in **Test** mode
- [ ] Untick **Send only to my test number**
- [ ] Switch rules to **On** one at a time, starting with service messages (welcome), then conversion

### F2. Every day (5 minutes)
1. Check **Overview** for engine or sender issues, test mode and today’s queue counts. Open **Messages → Waiting** for the next attempt in India time and the recorded delay reason. Daily limits and school hours can move that time.
2. **Rules:** check *sent today* and *skipped today*. A sudden jump in skipped needs looking at.
3. **Journey map:** once a week, look for the biggest drop and improve the message at that stage.

### F3. Troubleshooting
| You see | Why | Fix |
|---|---|---|
| Template shows "· not ready" in the rule | **Can be sent** isn't ticked on it | Templates → Edit → tick *Can be sent* → Save (the rule can be saved meanwhile, but sends nothing) |
| "No Kannada version of this template" | No Kannada version in the same group | Add and pair it, or tick *parent English OK* |
| Preview count is 0 | Conditions or audience too narrow, or nobody has the event yet | Read the "Not included" reasons; loosen one condition |
| Rules are On but families get nothing | *Send only to my test number* is still ticked | Broadcast → settings → untick |
| Messages stay "Waiting" | Sender not running, school hours (students), or caps reached | Check the Apps Script trigger; otherwise wait |
| "Daily cap" / "Weekly limit" skips | The number already got its quota | Normal. Raise limits only if really needed |
| Failed, with an AiSensy error about the campaign | AiSensy campaign name doesn't match exactly | Fix it in Templates |
| New audience not in the list | The rule was open before you made the audience | Close and reopen the rule |
| A parent got English | No Kannada pair, and *parent English OK* was ticked | Add the Kannada version |
| "Before" option missing for an event | Only dated events allow it | Use offer end, doubt session, calendar entry or content release |

### F4. Good practice
- **Start small.** Begin with D1, D3 and D6/D7. Add more after a week of results.
- **One goal per message,** with one button: *Pay now*, *Watch Module 1* or *Call us*.
- **Marketing messages:** at most 1 a day. More than that hurts the WhatsApp quality rating and gets you blocked.
- **Name your rules by stage and step** so the Funnel reads like a story.
- **Review weekly.** In the decision log, look at which messages led to a payment within 48 h. Keep those, rewrite the rest.

## G. Safety and health checks (added 2026-12-06)

- **Red banner "Test mode is OFF"** on the WhatsApp page: rules and broadcasts are going to real families.
- **"Needs attention" box** on the WhatsApp page lists problems found right now. The same list goes to Sentry once an hour:
  - the engine failed (with the error);
  - test mode is on but no test number is saved;
  - a rule's template can't be sent (tick **Can be sent** in Templates);
  - a rule had matching events in the last day but did nothing (check its audience and conditions);
  - a new rule reached the safety limit;
  - more than 1 in 10 messages failed in the last day;
  - messages have waited over 2 hours during sending hours (is the sender running?).
- **New rule safety limit** (Settings tab, default 20): for its first 24 hours after you switch it On, a rule sends to at
  most this many people. Then it sends normally. If you expect more on day one, raise it before switching the rule On.
  0 turns the limit off. Rules that run once a day simply miss the people over the limit on that first day.
- **Two timers start the sender** every 5 minutes: the Google Sheet (Apps Script) and Supabase itself. If one stops, the
  other keeps going; they never send the same message twice.
