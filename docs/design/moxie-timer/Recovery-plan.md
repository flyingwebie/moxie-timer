# Moxie Timer · reliability, layout and character

Implementation and verification record · 21 December 2026 · macOS

**First release goal** — From the compact bar, stop the timer you can see in one click. Know where the time went and whether Moxie is still counting. If either answer is uncertain, keep the record and show one clear way to check it.

Bring back the strongest parts of the [earlier bar](../../images/pill.png) and the original pet skills. Keep parallel timers, standalone tasks and the [review workflow](README.md). Work in three independently testable releases.

| Order | Work | Condition for release |
| --- | --- | --- |
| P0 | Fix timer control and verification. Restore Stop to the bar. | No false success, lost intervals, duplicate submissions or commands sent to another clock in the failure tests below. |
| P1 | Bring back the pet’s character in text and speech. | The same situation sounds distinct in different personas, even offline. The visible message and audio agree. |
| P2 | Simplify the workspace and prevent misplaced time. | The displayed task, saved destination and controls stay consistent across screens, window sizes and relaunch. |

## Local build 2.20.2

![The compact bar with two timers](../../images/recovery/multiple.png)

The bar now shows Stop beside Pause or Resume. Click the title for Quick Edit, drag the time to move
the bar and open the ellipsis for additional actions. Selecting a timer leaves the other clocks alone.
The inline warning opens **Compare timers**. For disputed time, Stop freezes the Mac intervals first.
Confirm **End linked timer** only after comparing both clocks. This keeps the local intervals for review.
If the portal has already saved the time, use **Check again** or confirm the matching saved record.
A stopped local timer can coexist with a different running Moxie timer.

### Live review-mode check

The service rejected the original release request because it lacked `confirmDiscard: true`.
Starting in 2.20.1, the widget checks the linked timer, sends that confirmation with
`timer_discard`, then reads both the active timer and saved entries. A session renewal
doesn't automatically replay a command that could act on a different timer.
The widget also keeps the elapsed whole seconds when converting a start with fractional
seconds into a review entry.

With **Hold for review** enabled, the live service confirmed release of an existing
paused timer through **End linked timer**. We also tested the compact Stop button with
non-billable time while running (2.20.1) and after pausing (2.20.2). Each follow-up read
showed no active timer. No time was submitted. The temporary rows were removed after
verification, and the original held entry survived relaunch.

In 2.20.2 the review list shows seconds, the comparison uses the seconds displayed on each
clock, and starting a timer clears the previous Stop message. All 149 automated tests passed.

![Simulated difference of 2 hours 52 minutes 14 seconds](../../images/recovery/compare.png)

The screenshots use synthetic data. To reproduce them, set `MOXIE_SNAPSHOTS` to an absolute output
directory when running `bash scripts/test.sh`. The test script redirects the home directory and the
snapshot harness uses a simulated service. Running the test binary outside that environment risks
writing to the installed app’s history.

| Area | Verified locally | Remaining release checks |
| --- | --- | --- |
| Timers | Live review-mode checks above, request payload, ineffective release, lost readback, duplicate requests, account changes, elapsed drift, offline pause, damaged history and stop within the first second | In an isolated Moxie workspace, confirm exactly one saved entry for immediate sending. Check wall times and links. |
| Character | Six built-in personas, custom Markdown, privacy, rotation, stale speech requests, mute and text only | Listen with the selected Mac and VibeVoice voices. Measure live first-audio delay. |
| Layout | Native SwiftUI captures across running, paused, multiple, offline, disputed, retry, stopped, editing, personality, Today and compact layouts. Display clamping tested with synthetic bounds | Check hardware display changes, VoiceOver, keyboard navigation and resource usage during a real workday. |

Moxie’s current-timer commands have no target-ID parameter. The app reads the clock immediately
before a change, checks the result and refuses unattended retries. A portal switch during the request
can still race the command. An explicit new sign-in requires review of prior links.
History keeps daily backups on this Mac. Resolve disputed entries before downgrading.

## Findings from 2.19.3 before the changes

The screenshot shows **4:31:42 in Moxie** and **01:39:28 in the widget**, a gap of **2:52:14**. The image does not show a shared timer ID. A local timer can legitimately run alongside a different Moxie timer.

**While using 2.19.3** — Click the timer count, confirm the selected task and use **Stop & save**. Check the portal separately. If a clock is still running, compare its task and start time before touching it. If the portal already saved the same work, use **Today → Verify** to reconcile it before sending anything. Avoid Discard while the two records disagree.

| Finding | Evidence |
| --- | --- |
| The primary action moved. | In v2.17.2 Pause and Stop were adjacent. In the [2.19.3 bar](../../../Sources/MoxieTimer/Views/TimerDashboard.swift) the count opens a popover containing **Stop & save**. The expanded timer and macOS menu also have Stop. |
| Stopping and posting are separate operations. | [TimerStore](../../../Sources/MoxieTimer/Stores/TimerStore.swift) writes intervals locally, removes the clock, then asks [MoxieLiveTimer](../../../Sources/MoxieTimer/Stores/MoxieLiveTimer.swift) to release its mirror with `timer_discard`. The current path takes a nonthrowing response as success. The separate `timer_stop` path that saves a Moxie entry exists but is unused by this flow. |
| Polls can miss a discrepancy. | Polling checks identity and running/paused state. It does not compare the two elapsed values. The [MCP reader](../../../Sources/MoxieTimer/API/MoxieMCP.swift) can also return nil for both absence and an unreadable timer. |
| The pet has two ways to write. | [PetStore](../../../Sources/MoxieTimer/Pet/PetStore.swift) uses skills, situation rules and fresh lines in `say`. Common questions and focus/return messages use `prompt` and the [phrase bank](../../../Sources/MoxieTimer/Pet/Prompts.swift). Personal speech depends on the names permission and the quest-complete event. Ordinary [bubbles](../../../Sources/MoxieTimer/Views/WidgetRoot.swift) appear only when collapsed. |
| Some edits can change where time goes. | [Quick Edit](../../../Sources/MoxieTimer/Views/QuickEditPopover.swift) replaces the entire draft when accepting a suggestion. The [title](../../../Sources/MoxieTimer/API/Models.swift) prefers task over ticket, while live start prefers ticket. A remote link without a display name can be dropped on adoption. These are risks to test, not a diagnosis of a specific past entry. |

At baseline, all 120 existing tests passed via `bash scripts/test.sh`. Three temporary tests using the existing fake service reproduced the following behaviour in an isolated copy. No portal request was made. These are the first three regression tests to add permanently, with the **required** outcomes below.

| Reproduction | Observed | Required |
| --- | --- | --- |
| Acknowledge release but keep the same timer running | The row became editable, the app reported a local save and the next poll offered the old timer again. | Keep the row locked. Show **Still running in Moxie** with a check action. Never offer the same clock as new. |
| Return the same ID with the two screenshot durations | The gap went unflagged. | Display both times and the last check. Preserve all original intervals. |
| Pause offline, then reconnect while Moxie still reports running | A poll restarted the local clock and cleared the error. | Keep the local pause time. Reconcile the pending action before applying a remote update. |

## P0 · One reliable Stop

### 1. Put the control back

- Keep the owl, task, elapsed time, Pause/Resume and **■ Stop** in fixed positions. Use the second text line for **Live in Moxie**, **Local only**, **Checking Moxie** or **Needs attention**. Keep elapsed digits and both controls fully visible for long names and 100-hour durations.
- Click the title to edit. Keep a separate drag area. Move the pencil, inactive call toggle, sound options and secondary actions into an overflow menu. Keep an active call visibly indicated with one-click exit. Show the timer switcher when there are multiple clocks. Keep New timer separate from Stop.
- Give each secondary row its own Pause/Resume and Stop. Identify the linked clock even if it is paused or unselected. Selecting a row only changes what is displayed. Name which timer will pause when switching, and which timers will keep running.
- Bind actions to the displayed clock ID at click time across the bar, menu, dashboard, details, Focus and shortcuts. Show **Stopping…** immediately, freeze the end time at the click, and ignore duplicate clicks for that ID. A second click must never fall through to the next timer.
- Pause keeps a clock open. Stop preserves its time. **Finish task** changes task status only by explicit choice. Keep **Discard time** separate and confirmed. Stopping an unnamed clock must work even without account setup.

### 2. Verify what happened in Moxie

Persist the action, clock ID, account, confirmed remote identity, stop time and original intervals together before any remote change. If storage fails, keep the clock recoverable and show the error. Serialize changes for the linked timer, including in-flight starts, pauses, stops and polls. Use the same result in every view, including [Focus](../../../Sources/MoxieTimer/Stores/FocusStore.swift), which currently relies on a missing error to infer success.

| Situation | Action and result |
| --- | --- |
| Local only | Save locally. Follow the existing review/send preference for eligible rows. Leave the live clock alone. |
| Linked and held for review | After durable local capture and fresh identity verification, release only the matching mirror. Confirm it has ended and check for a saved entry before unlocking review. Show **Stopped in Moxie · Held in Today**. |
| Linked and set to send immediately | For one eligible interval, verify the service contract in a test workspace, use the save-on-stop operation once and link the returned entry ID. Read back time, destination and billable status. If correction fails, mark that ID for review. Never create a second entry. |
| Multiple intervals, excluded idle time, missing context or billing overlap | Preserve the real spans and require review. Keep pauses out of billed time. Do not turn the wall-clock span into one entry. |
| Different timer, uncertain ownership or mismatched account | Leave the portal timer untouched. Show both records with client, task, start, duration and last confirmation. Offer **Compare timers** or **Leave running in Moxie**. Never match by title alone. |
| Offline, timeout, malformed reply or lost response | Show **Stopped here · Moxie unconfirmed** persistently. Lock Send. On reconnect, wake or launch, re-read the live clock and saved entries. Link a unique confirmed match, offer retry for the same verified live ID, and keep ambiguity in Today. |

Treat running, paused, explicitly absent and unreadable responses separately. Never equate failed decoding with absence. Recheck identity immediately before a change. If the service cannot target a specific ID, handle the possibility of a portal switch between requests and avoid unattended destructive retries. A successful poll must not erase a pending failure.

### 3. Make disagreements actionable

- Compare both clocks at a common timestamp after each change and on the existing poll. Account for pauses, excluded idle, manual corrections and backdated starts. Explain intentional differences. As a starting threshold, flag unexplained differences over 30 seconds on two consecutive reads. Show large discrepancies and state conflicts immediately.
- Open **Compare timers** from the bar. Show what each clock tracked, highlight the missing or extra span and offer **Check again**, **Review intervals** and **Open Moxie**. Keep disputed time out of Send and reports. Never silently choose the larger number.
- Provide a local diagnostic timeline with action, time, anonymized clock reference, last successful check and result. Exclude credentials, task content and client names. Use it to distinguish stale portal display, a different timer, a rejected command and an unknown reply.

## P1 · Give the pet its character back

The [original personas and rules](../../../Sources/MoxieTimer/Pet/PetSkillTemplates.swift) are still in the app. Preserve edited Markdown, daily rotation, the generated library, favourites, retired lines, nicknames, voice choices and mute settings. No reset or voice download should be required.

1. **One way to choose a line.** Route missed starts, task changes, check-ins, returns, focus endings, reviews, greetings, quiet stretches and wins through the same selector. Apply today’s persona and up to two matching situation rules. Use the actual focus owner or relevant clock. Never borrow another selected timer’s task name.
2. **Protect the facts.** Keep times, decisions and action buttons under app control. Let the pet supply the wording. A question must still ask the right thing. Keep save failures, conflicts and destructive confirmations literal. Never joke about lost work or claim a save before verification.
3. **Write for offline use first.** Give each persona several short, hand-written alternatives per frequent moment. Prefer matching custom lines and fresh cached variants. Rotate without repetition until exhausted. An optional AI refresh may fill future slots. A late response never replaces a line someone is reading or hearing.
4. **Separate character, timing and sound.** In Pets → Personality show the active persona, daily rotation, matching rules, **Manage skills** and **Try a moment**. Keep Playful, Calm and Direct as tone modifiers. In Voice show the engine, readiness, rate, volume, frequency, quiet hours, privacy and a sample with **Listen** and **Stop**. Link the two screens.
5. **Make privacy independent.** Turning names off removes names from text sent to speech and from optional model context. It must still allow anonymous jokes. Give personal reactions their own event controls instead of routing every one through Quest complete. Text-only keeps full character. Preserve emoji-only and prompts-off choices.
6. **Show it where people work.** Put a small speech area next to the pet in expanded Timers and Focus. Show one dismissible bubble under the collapsed bar. Keep it clear of controls and inside the screen. A pending question outranks a celebration. Add favourites, retire and a short local recent-messages view.
7. **Make speech dependable.** Use the same chosen words for display and audio, stripping performance tags from text. Prepare slow voices such as VibeVoice ahead of time. Cancel stale audio on a call, break, mute, task change or answered question. Count speech only when it plays. On failure keep the text, explain why audio was skipped and offer a Mac voice preview. Respect the [existing frequency limits](Voice.md).

### A small audition for Luna

Keep the same check-in actions under every version — **Keep going**, **Switch**, **Take a break**.

| Persona | Check-in | Welcome back |
| --- | --- | --- |
| Dry sarcastic | “I’ve swivelled my head twice. Still on this one?” | “I guarded your spot. A crumb made a move. I handled it.” |
| Italian nonna | “Amore, same job or shall I put the kettle on?” | “Eccoti! Sit down. I saved you the good biscuit.” |
| Hype friend | “Still flying or shall we land for snacks?” | “YOU’RE BACK. I did a tiny lap of the menu bar.” |
| Calm mentor | “How’s your energy? We can stay here or pause.” | “There you are. One small step is plenty.” |

Use character-specific details sparingly. Luna can swivel her head. A different pet should have its own gestures. On a rough day soften the line. During a call stay silent. A sync problem gets plain wording such as **Your time is safe on this Mac. Moxie may still be running.**

## P2 · Make the workspace predictable

| Area | Proposed improvement |
| --- | --- |
| Navigation | Keep Timers, Tasks and Today prominent. Group History, Insights and Reports under a secondary menu on narrow windows. Preserve current shortcuts. Use Today consistently for held time. Return from editing to the originating list, date, filter, selection and scroll position. |
| Timers | Restore the older quick-start field when idle. Pin the selected timer and its controls. Group the others by running and paused state, with explicit counts. Keep a linked portal timer visible. Make the expanded list scroll without moving Stop. |
| Tasks and Focus | Distinguish viewing a task, timing it and completing it. Keep a visible next step and one focus owner. End a focus block independently of the client clock. Offer Switch, Run both and Pause all others with an accurate preview and undo. |
| Assignment | Use one editor and validation policy for Quick Edit, Details, captured time and Today. Show client → project → task or client → ticket. Preserve standalone tasks as their own type. Keep unknown remote IDs until names load. Never infer identity from a matching label. |
| Reassignment | Keep notes, billable choice, next step and intervals when suggesting a task. Preview changed links and ask whether to move the whole session or split from now. Provide Cancel and Undo. Explicitly label changes waiting for the live clock to close. |
| Today and History | Put **Needs attention** first, followed by ready and sent entries. Distinguish unverified stops, overlaps, gaps and missing clients. Open the exact affected row from any warning. Show tracked versus billable totals, an interval timeline and the destination before Send. Keep sent rows locked. |
| Layout and placement | Replace hard minimum widths and crowded fixed columns with a stacked narrow layout. Remember position per display. Clamp the panel, popovers and bubbles to the visible area after a resize, display change or wake. Avoid jumping when messages arrive. Keep Reset position easy to find. |
| Accessibility | Use text or symbols alongside colour. Provide clear focus rings, keyboard navigation, VoiceOver labels that include the target, full-title tooltips, high contrast, larger text and reduced motion. Announce state changes without reading every second. |
| Responsiveness | Restrict one-second redraws to clocks. Recompute daily totals and conflicts on relevant changes. Keep speech preparation, reports and network waits away from interactive controls. Measure idle CPU, memory and time to first audio before choosing further optimizations. |

## Verification and release order

- **First change** — Turn the three reproductions into permanent regression tests. Add a fake service that can delay, reorder, reject or acknowledge a command without applying it. Cover start then immediate Stop, double click, selection change, remote stop elsewhere, different IDs, unreadable replies, expired credentials and app termination between writes.
- **Timer release** — Ship verified Stop and the bar together. Test review on and off, a paused owner with a different local clock running, unnamed work, edited times, sleep, midnight, offline recovery, partial write and correction failure. Confirm against a designated test account with synthetic work. Check the portal clock and saved entry count independently. Require zero entries before explicit Send in review mode and exactly one for a single direct save.
- **Pet release** — Cover every reminder with two or more personas, names disabled, quest speech disabled, AI unavailable and a slow voice. Verify text-only, calls, mute, quiet hours and stale replies. Listen to samples and check the same message appears in collapsed and expanded layouts. Test upgrades with edited skills.
- **Workspace release** — Test long names, similarly named projects, task/ticket conflicts, multiple monitors, small windows, keyboard-only use and VoiceOver. Compare screenshots for idle, running, paused, several clocks, offline, disputed and stopped states. Verify the selected destination after editing and reopening.
- **Rollout** — Keep existing histories and settings readable. Test migration with a copy, retain a recovery backup and release each change independently. Roll back visual changes separately from verification. Keep unresolved records locked across upgrades.

## Optional development skills

These are authoring and review tools. The pet’s personality comes from the built-in skill files. The following shortlist comes from `npx skills find`, with approximate install counts at review time. No installation is required to use the plan.

| Skill and source | Best fit | Optional command |
| --- | --- | --- |
| [AvdLee · Swift Concurrency](https://skills.sh/avdlee/swift-concurrency-agent-skill/swift-concurrency) · 18.8k | Serializing timer changes and cancelling stale polls and speech | `npx skills add avdlee/swift-concurrency-agent-skill@swift-concurrency` |
| [twostraws · SwiftUI Pro](https://skills.sh/twostraws/swiftui-agent-skill/swiftui-pro) · 42.7k | State ownership, view updates, accessibility and navigation | `npx skills add twostraws/swiftui-agent-skill@swiftui-pro` |
| [ehmo · macOS Design Guidelines](https://skills.sh/ehmo/platform-design-skills/macos-design-guidelines) · 5.7k | Panel behaviour, keyboard control, menus and resizing | `npx skills add ehmo/platform-design-skills@macos-design-guidelines` |
| [content-designer · UX Writing](https://skills.sh/content-designer/ux-writing-skill/ux-writing) · 4.1k | Action labels, recovery messages and tone consistency | `npx skills add content-designer/ux-writing-skill@ux-writing` |
