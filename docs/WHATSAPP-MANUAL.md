# WhatsApp automation: how to use it (Studio → WhatsApp)

This guide is for the Beyond Tatva team. It walks you from "nothing set up" to "messages going out on their own", and explains every tab.

---

## 1. How it works in one picture

```
Something happens          Wait            Check                Send                     Stop
(student logs in,     →  (right away,  →  (in this audience?  →  (template, in English  →  (when they pay,
 quiz failed, payment     after 2 h,       grade 9? not paid?)    to students and           or when the stop
 abandoned …)             1 day before)                          Kannada to parents)        condition is met)
```

- A **rule** is one of these lines. Each rule watches for one **trigger**: either an event or a clock (every day 18:00, every Monday, no login for 3 days).
- Every message is checked **again just before it is sent**. If the person paid, opted out, or no longer matches in the meantime, it is skipped and the reason is logged.
- Safety limits apply to every number:
  - per day: 1 marketing message and 2 utility messages (anything over waits for the next day);
  - per week: the weekly limit (default 7);
  - students' own numbers only get messages after school hours;
  - opted-out numbers never get anything.
- **Parents get Kannada and students get English.** A rule sends one *template group*: the English and Kannada versions of the same message.

---

## 2. First-time setup (do these once, in this order)

### Step 1: Make the template in AiSensy and get it approved
WhatsApp only allows pre-approved templates. Create them in AiSensy, and use `{{1}}`, `{{2}}` where the name or other details go.

### Step 2: Add it in Studio → **Templates**
1. Click **Create template** (or **Edit** one that is already there).
2. Fill in the fields:
   - **AiSensy campaign name (exact)**: copy it from AiSensy character for character.
   - **Language**: English or Kannada.
   - **Category**: marketing or utility, the same as in AiSensy.
   - **Body text**: paste the text so the preview looks right.
   - **Values**: for each `{{n}}`, pick what fills it (student first name, parent name, module, a fixed text …).
3. Tick **Can be sent** and save.
   > ⚠️ If a rule's **Template group** list is empty, this tick is missing. A template that isn't ticked never shows in rules.
4. **Pair the languages:** give the English and Kannada versions the same **group** name (for example `welcome`). Without a Kannada pair, parent messages are skipped with "No Kannada version of this template". If English is fine for a parent, tick "parent English OK".

### Step 3: Sending settings → **Settings**
- **Daily caps** (marketing and utility), the **weekly limit**, and **school hours and days**.
- **Workshop and callback status patterns**: the lead statuses that mean "workshop done" and "call back". These fire the workshop and callback triggers.
- **Test number and global test switch** (**Broadcast** tab → settings box): *My Indian WhatsApp number* is where test messages go.
  **Send only to my test number** is a master switch: while it is ticked, **every** message from every rule goes only to you, even rules that are On.
  Untick it when you're ready to message families.

### Step 4: Optional: an **Audience** → **Audiences**
An audience is a saved group, such as "Grade 9, St Test school, not enrolled". Make it once and use it in many rules. After you save an audience, **reopen the rule** (or reload the page) to see it in the rule's *Saved audience* list. Saving the rule updates who it reaches.

### Step 5: The sender must be running
The Google Apps Script sender picks up waiting messages every minute and sends them through AiSensy. If **History** shows messages stuck at "Waiting", the sender isn't running: check its time-driven trigger in Apps Script.

---

## 3. Making a rule (**Rules** tab → **New rule**)

| Field | What to put |
|---|---|
| **Title** | Short and clear, for example "Payment abandoned – 1 h nudge". |
| **When** | *After an event* (with a delay), *Before* a dated event (offer end, doubt session, calendar entry), *Once* at a date, *Daily / Weekly / Monthly* at a time, *Check daily*, or *Inactivity* (no login or learning for N days). |
| **Event** | What starts it. Some events take a module or a % (video reaches 50 %). |
| **Saved audience** | Optional. Leave it on "Everyone who matches" to use only conditions. |
| **Conditions** | Extra checks: "Paid is No", "Grade is 9", "Quiz status for module 1 is not started"… Use groups for AND / OR. |
| **Stop when** | Stops a repeating rule, for example "Module 1 completed". |
| **Send to** | Student, Parent or Both. |
| **Template group** | The English + Kannada pair. |
| **How often** | Once per person, once per event, once per module, or recurring (with *max sends* and the *gap* between them). |
| **Purpose** | **Conversion** messages stop automatically when the family pays. **Learning** and **service** messages continue. |
| **Expiry** | If a message can't go out within this many hours (because of caps or school hours), it is dropped. |
| **Include past** | Off: only events from now on. On: also people whose event already happened (use with care). |

**Save** creates the rule **Off**. Nothing is sent yet.

### Check before switching on
1. **Preview** (below the form) shows how many numbers and people match, why others are left out, and the **example message filled in** for a real person. "Some values are missing" means a `{{n}}` has nothing to fill it.
2. If you change the audience or the conditions, the preview says "Save it to update this preview". Save, and it refreshes.
3. **Send test to saved test number**: sends the real message, filled in for one real match, to *your* test number only.

### Modes
- **Off**: nothing is sent.
- **Test**: the rule runs, but every message goes only to the test number. Use this for a day to check timing.
- **On**: real students and parents get messages. You'll be asked to confirm.

**Duplicate** copies a rule (as Off). **Archive** hides it and cancels its waiting messages; it can be restored.

---

## 4. The other tabs

- **Funnel**: the whole automation as a map. It shows the six journey stages (Leads → Account → Learning → Payment → Paid → Finished) with how many people reached each, and every rule as *trigger → wait → check → send → stop*. A stage with "No messages here yet" is a gap. Tap a rule to edit it, or **+ Add rule** to fill a gap.
- **Calendar**: dated events such as doubt sessions, offers (per school), content releases and custom dates. Rules with *before* or *after* timing on these events send reminders. Moving or deleting an entry cancels reminders already waiting for the old date.
- **Broadcast**: a one-off message to an audience, outside the rules.
- **History**: every message: Sent, Waiting, Failed, Not sent, Opted out. The rule's **Decision log** shows *why* each person got or didn't get a message.

---

## 5. Recipes to start with

| Goal | When | Conditions | Send to | Purpose |
|---|---|---|---|---|
| Thank you after a workshop + price | After *Workshop completed*, 2 h | Paid = No | Parent | Conversion |
| Welcome | After *First login*, right away | none | Both | Service |
| Unfinished payment | After *Payment abandoned*, 0 h and 24 h (two rules) | none | Both | Conversion |
| Payment failed help | After *Payment failed*, 15 min | none | Parent | Conversion |
| Quiz retry | After *Quiz failed*, 1 h | none | Student | Learning |
| Gone quiet | Inactivity: no learning for 3 days | Enrolled = Yes | Student | Learning |
| Offer ending | 1 day **before** *School offer ends* | Paid = No | Parent | Conversion |
| Doubt session reminder | 2 h **before** *Doubt session* | none | Student | Service |

---

## 6. Troubleshooting

| You see | Why | Fix |
|---|---|---|
| Template group list is empty | No template has **Can be sent** ticked | Templates → open it → tick *Can be sent* → save |
| "No Kannada version of this template" | No Kannada template in the same group | Pair it, or tick *parent English OK* |
| Preview count is 0 | The conditions or audience are too narrow, or the event hasn't happened | Read "Not included" reasons |
| Messages stay "Waiting" | The sender isn't running, it's school hours (students), or a daily cap was hit | Check the Apps Script trigger; wait for the next window |
| "Weekly limit" / "Daily cap" skips | The number already got its quota | Normal. Raise the limits in Settings only if needed |
| New audience not in the list | The rule editor was open before you made it | Close the rule and reopen it |
| Rules are On but families get nothing | *Send only to my test number* is still ticked | Broadcast → settings → untick it |
| Nothing ever arrives on the test number | Test number missing or wrong, or the sender is off | Settings → test number; check the sender |
