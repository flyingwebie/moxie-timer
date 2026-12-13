# Moxie Timer for macOS

**Approved design · macOS**

[Open the eight review boards](../../../output/pdf/Moxie-Timer-Review.pdf) · [Edit in OpenPencil](Moxie-Timer.fig) · [Read Pip’s lines](Voice.md) · [Inspect the pet artwork](Companions.png)

![Expanded widget, floating pill, timer picker and missed-time prompt](Timers.png)

## Try a morning on paper

1. **11:32.** You realise you started work eight minutes ago. Pick **Track from 11:24**, confirm the task and edit the start if needed. If you have no time for details, leave it unnamed. The widget keeps the time locally.
2. **11:54.** An export starts for another client. Press **⌃⌥Space**, type “Video export” and choose **Run both timers**. The first clock stays live in Moxie. Both run on the Mac.
3. **While you work.** Click the count in the pill to see the running timers. Pick one to display. The clocks keep their states. Click the fox for the companion collection, or the waveform to mute speech.
4. **12:06.** Stop both timers. In **Today**, a 12-minute overlap needs a decision. Assign it to one client, divide it, or bill neither. Preview the amounts before applying. Sending is a separate action.

Board 03 shows an alternative. If the second job takes your full attention, choose **Switch**. The first timer pauses and retains your next step. **Undo** restores the previous state and keeps a record of what changed.

## What each action means

| Action | Proposed behaviour |
| --- | --- |
| Start fast | With no timer running, Return starts immediately. A blank entry appears as “Untitled” under Today. No task is created in the client workspace without a separate choice. |
| Start or resume while busy | Ask whether to switch or run alongside. Default to Switch. If several clocks are running, name the exact timer that will pause and list those that will continue. Offer to pause all. |
| Select a timer | Show its elapsed time and controls in the pill. The running count excludes paused work. Selection never transfers live sync or changes a focus block. |
| Focus | One optional block belongs to one task. Ending a block leaves its timer running. Switching away pauses that block and saves the next step. Other timers do not earn focus credit. |
| Pause, stop or finish | Pause preserves the timer. Stop ends it and holds the entry locally by default. Finish task is a separate, explicit action. The row menu offers details, notes and stop. |
| Recover time | Suggest the last active interval with editable bounds. Skip is final for that suggestion. Never assume that activity was client work. Keep manual entry available from Today. |
| Resume after a break | Ask once about idle time across all affected timers. Show the interval and a per-timer choice. Keep corrections reversible until sent. Restore open timers after a restart. |

Keep the floating window draggable. If more timers are open than fit, scroll the list with the selected timer and New timer still visible. For long names, prioritise the task and keep the full client and project accessible by keyboard and in details. Today also leads to recent entries, insights and the weekly view.

## One clock in Moxie

The [current live timer integration](../../../Sources/MoxieTimer/Stores/MoxieLiveTimer.swift) handles one remote timer. The widget mirrors the first eligible timer. All others say **Running locally**. Pausing the mirrored timer keeps its link. Stopping it leaves the others local unless you explicitly choose another to mirror.

If Moxie already has a timer, show its task and start time with **Use this timer** and **Keep mine local**. Never replace an unrelated clock. If a remote stop already saved an entry, match it before allowing another send. If the connection drops, preserve the local record, show **Waiting to sync**, and check Moxie before retrying. An uncertain save needs verification. A confirmed save must never be resubmitted.

## What gets billed

Keep the original start, pause and resume intervals. **Time tracked** counts each moment once. **Timer total** sums every active interval across tasks. Pauses never fill a gap. Review uses the actual intervals so a pause in the middle of a task stays in the right place.

| Example from board 04 | Timer total | Billable after split | Sample rate | Estimate |
| --- | ---: | ---: | ---: | ---: |
| Northwind · Site audit | 120 min | 120 min | €60/h | €120 |
| Studio Kite · Proposal edits | 24 min | 0 min | Non-billable | — |
| Northwind · Checkout fixes | 42 min | 36 min | €80/h | €48 |
| Luma · Video export | 12 min | 6 min | €60/h | €6 |
| **Total** | **198 min** | **162 min** | | **€174** |

The 12-minute overlap leaves 186 unique minutes, including 24 non-billable minutes. The example uses whole minutes. Keep second-level precision underneath. A split can assign any portion of the shared interval up to its duration. For three or more tasks, divide each shared interval once among all participating timers. Preserve unallocated time as non-billable. Keep the original clocks available for comparison.

The send preview lists client, project, date, exact intervals, billable status and any already-sent items. Block conflicting or unassigned billable entries. Recheck after edits. Treat invoiced records as locked. Estimate locally using project rates before client defaults. Unknown rates show “Rate missing” and stay outside the money total. Show separate currency totals. These examples use fictional data. Sending time does not create an invoice or confirm payment.

## Companions

Pip puts on headphones while you work, raises a paw for a question and jumps when a review is complete. A still pose replaces motion with Reduce Motion. Work continues when the pet is hidden. Existing progress, wardrobe, personas and unlocked pets carry over. The artwork explores seven companions, including three expressions for Pip. It is a concept sheet, with the remaining species and animation frames still to design.

**Get ready to invoice** is an optional three-step quest. Track a client task, account for untracked time and review the day. If there are no gaps, that step is already complete. Dismissing a non-work interval counts too. The +20 XP example is a once-per-day celebration of the completed review. No points per timer, money amount or recovered minute. No loss on days off. Other goals include a short focus block or a planned break. A shorter next block is available when the last one ended early.

## Review checks

- **Keyboard and access.** Tab moves through actions, arrows move through lists and Return activates the selection. Escape closes without stopping. Use whole-row choices, visible focus, labels for icon buttons and readable state text alongside colour. VoiceOver should announce changes, never every second. Keep solid surfaces and still poses available.
- **Visual checks.** OpenPencil exported eight frames with embedded artwork. Its standard checks found no warnings or errors after revisions. Its stricter touch preset flagged 46 controls below touch sizing. This proposal keeps compact pointer controls for macOS. Keyboard, VoiceOver and enlarged text need a working build to verify.
- **Motivation check.** Using the Drive Motivation skill’s qualitative rubric, I scored the existing experience 7/10. Choice, progress, adaptive focus and immediate feedback are present. The link to billable time is weak and streak-gated pets can create pressure. To address both, show the minutes reconciled and keep the review reward optional, with no streak requirement or lost access. This is a design judgement to test with users.

## Design references

The skills search led to [OpenPencil](https://skills.sh/open-pencil/open-pencil/open-pencil) for editable layers and export, [macOS design guidelines](https://skills.sh/ehmo/platform-design-skills/macos-design-guidelines) for window behaviour and keyboard controls, [UX writing](https://skills.sh/content-designer/ux-writing-skill/ux-writing) for action labels and [Drive Motivation](https://skills.sh/wondelai/skills/drive-motivation) for optional progress. The boards use Inter for portable previews. The Mac app uses system typography and tabular digits.
