# Studio WhatsApp funnel handoff

The Funnel tab depends on `wa_v3_funnel()`. At main commit 4745e2e, the RPC is absent. Claude's backend branch is `claude/wa-v3-funnel`. Once the RPC and its response contract land on main, Codex can build the tab.

Show six stages in order, with bar widths proportional to people and a visible marker for zero. Show each count as a percentage of the preceding stage. Use a dash when the preceding count is zero or absent. Render the rule title, timing, recipient and seven-day sends in a chip that opens its editor. Label each mode alongside its colour. Use “No messages here yet” for empty stages and “Not tied to a step” for other rules. Check wrapping and editor navigation at 375px.

## Ideas for the wider WhatsApp workspace

- Put Rules, Funnel and History near each other so staff can move from planning a message to checking what happened.
- Add a “View history” link on each rule that opens History with that rule already selected.
- Label time windows consistently across the overview. For example, the Failed and Waiting cards currently use seven days of queue data but only Sent names that window.
