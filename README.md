<div align="center">

<img src="Support/AppIcon-preview.png" width="112" alt="Moxie Timer icon">

# Moxie Timer

**A floating time tracker for macOS that logs straight to [Moxie](https://www.withmoxie.com) and keeps you focused while you work.**

[![Download](https://img.shields.io/github/v/release/flyingwebie/moxie-timer?label=download&color=22B07A)](https://github.com/flyingwebie/moxie-timer/releases/latest)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-1B2149)
![SwiftUI](https://img.shields.io/badge/SwiftUI-native-3B4C93)
![Unofficial](https://img.shields.io/badge/Moxie-unofficial-orange)

<img src="docs/images/workspace/timer.png" alt="Pip with two running timers and today’s quest" width="47%">
<img src="docs/images/workspace/capture.png" alt="Setting up a new timer" width="47%">

</div>

> [!IMPORTANT]
> **This is NOT an official Moxie product.** It's an independent, unofficial widget with no affiliation with or endorsement
> from Moxie, and it comes with no warranty. The authors take no responsibility for its use. See the [Disclaimer](#disclaimer).

## Why

Opening a browser tab to start a timer is exactly the moment you get distracted. Moxie Timer lives in a small pill
that floats above your work on every Space.

Press **⌃⌥Space** to start a timer from any app. Enter a task or just press Return and sort it out later.
A quick timer stays local until you assign a client and send it. Use **Tasks** to create a task in Moxie.

- ⏱ **Multiple timers** run across projects and survive quitting. Choose **Switch** to pause the current one,
  **Run both timers** for parallel work, or **Pause all others** when several are active. The pill lists
  your other timers under the main one; click one to make it the main timer. Mark exports and other unattended work as **Background** so you
  can still get a reminder when you start working on something else.
- 🎯 **Focus mode:** type a task, link it to a client and project, press Enter and you're focused. One task at a
  time, a tiny first step, adaptive focus blocks and real breaks.
- 🧾 **Time you can trust:** entries wait for your end-of-day review, with gap filling and "not tracking" reminders.
- 📊 **Insights and a coach:** hours, focus, billable share and wins by week, month or year, with one tip at a time on
  how to use your time.
- 🦊 **A pet that keeps you on track:** it suggests the next job in a speech bubble, celebrates, worries when you drift,
  and can talk with a local AI voice.
- 📞 **Calls aware:** breaks, nudges and the pet wait while you're on a call, and the timer keeps going.
- 🔒 **Local first:** your history, learned projects and AI voices stay on your Mac.

## Stop a timer and check Moxie

![The compact bar with Pause and Stop side by side](docs/images/recovery/running.png)

Click the bar to open the timers, or drag it anywhere to move the widget. The header of the open window
drags too. Select a row to put that timer on top. To rename one, use **⋯ → Edit this timer**.
**Pause** leaves the timer open. **Stop** ends the selected timer and records its work in Today.
Each additional row also has its own controls. Finishing a task is a separate choice.

One timer can be linked to Moxie. Check the status under the title. **Running locally** means
Stop affects only this Mac. For a linked timer, the widget saves the intervals first, then checks the
portal clock and saved entries. **Hold for review** keeps the time in Today until you send it.
With immediate sending enabled, an eligible single interval uses Moxie’s stop-and-save action.
Split work, missing links, excluded idle time and overlapping billable time need review.

If the widget shows **Compare**, open it to see both totals, start times and the last check.
Choose **Check again** after reconnecting. A retry is offered only for the same linked clock.
If the totals disagree, check which intervals to keep before confirming **End linked timer**.
When Moxie already has a saved entry, confirm that record instead of sending again.
An unresolved stop survives a restart and stays locked in Today. See the [recovery guide](docs/design/moxie-timer/Recovery-plan.md).

## Main screen

**Settings → Views** has four layouts, each with a drawn preview. The same choice sits behind the layout button on the
main screen.

- **Timer & day:** the running timer beside project tasks and standalone tasks.
- **Three columns:** timers, project tasks and standalone tasks side by side.
- **Tasks first:** the timer in a slim bar, and both task lists below it.
- **One thing:** the running timer and the next few jobs, nothing else.

With no timer running, the pet suggests the next job in a speech bubble under the bar. Choose **Start**, or ask for
another. Turn it off under **Settings → Views**.

## Tasks and standalone time

Open **Tasks** and use **List** for project work or **Focus** for a single task. Project tasks and standalone tasks
share the screen equally. **Cards** sets what a task card shows, and whether cards are compact. Opening a task
shows a **Back** button to the list. Connect Moxie MCP and
set your workspace email in **Settings → Moxie account**. The right pane shows standalone tasks assigned
to you. These are shared workspace records without a client or project. Private dock To-Dos stay separate.

Add a task with an optional due date, choose **Start**, then confirm the timer. Standalone work defaults
to non-billable. Stop the timer and send held entries from **Today**. The clock on each task counts
work recorded on this Mac, including open timers and held entries. **Moxie hours** fetches your saved
time for the task across devices. The figures can overlap, so they are shown separately. Use **Completed**
to check past work.

## Focus mode

<p align="center"><img src="docs/images/workspace/focus.png" alt="Choosing a task to focus on" width="100%"></p>

How it works:

1. **Type the one thing.** Open **Tasks → Focus** and use the box at the top. Pick a **client**, **project** and
   **due date** right there (searchable chips), then press **Enter**: **Add & focus** creates the task in Moxie,
   assigned to you, and starts focusing on it. **Add for later** adds it to Up next instead, and **Just focus** starts
   without creating a Moxie task. When Up next is filtered, the box starts from that client and project, so new tasks
   land where you're looking.
2. **…or take it from Up next.** Your open Moxie tasks and tickets, ranked by overdue, due soon, priority and age, and
   filtered by client or project. Tasks you just added stay pinned on top with a **NEW** badge. Hover a task and click
   to focus on it, or let **Pick for me** choose (with AI if you turn it on).
3. **Tiny first step**, then **focus in adaptive blocks** (below).

More detail:

- **Tiny first step:** write, or let AI suggest, a 2-minute first action. It stays visible while you work.
- **Adaptive blocks:** a 5-minute warm-up, then focus. The suggested length grows after a block you finish and shrinks
  after one you stop early (15–90 min). When it ends, a full-screen break appears (snooze once for 5 min).
- **Focus on this** starts a block on one timer. Selecting another timer leaves the block attached to its task.
  Switching away pauses that task and its block. End the block to keep tracking without a countdown.
- **Staying on task** includes a visual reminder after one active minute without a timer, a question after
  five minutes and an optional check-in every 25 minutes. In **Settings → Reminders**, choose the interval,
  turn check-ins during focus blocks on or off, and mark distracting apps and sites.
  After three minutes away from the task, return, switch, or tell the widget this is work.
- **Finish** saves the time and clears the task from Up next. Closing tasks and tickets in Moxie from the widget is
  opt-in (Settings → Focus & breaks).

## Time you can trust

<img src="docs/images/workspace/review.png" alt="Reviewing a 12-minute overlap and splitting the time" width="100%">

- **Today** shows held entries, untracked gaps and running clocks. Stop holds entries on this Mac by
  default. You can fill or dismiss gaps, restore idle time and review the day at 17:30. The day chart
  zooms to your hours. Dashed areas have no recorded time; click one to add some.
- **Unsent** lists everything still on this Mac, from every day. Use the pencil to edit an entry and the
  paper plane to send it. You always see the full list before anything goes to Moxie, and an entry with a
  problem never blocks the others.
- **Pauses don’t count.** An entry from Moxie counts the time Moxie recorded, not its full start-to-end span. Moxie
  doesn’t say when a pause happened, so other work fills the pauses first, and unsent time for the same client counts
  as the same work.
- **Resolve shared time** before sending. Time tracked counts each second once, while Timer total sums
  all tasks. Assign the overlap to one task, split it, bill neither, or bill both in full. You can undo
  the choice before sending. If you make an entry longer later, the new shared time needs its own decision.
- **Settings → Timers & billing** lets you set client rates and project overrides. Estimates stay local
  and separate by currency. Check the preview and confirm the entries you want sent. This creates time
  records only. Invoicing and payment happen separately.
- **Timers run only on this Mac** by default, even when Moxie is connected. Turn on **Settings → Timers & billing →
  Also run my timer in Moxie** to mirror one eligible clock and to be offered timers started elsewhere. You can also
  choose **Mirror in Moxie** from a single timer’s menu. Other clocks keep running locally. A mirrored stop
  records the work locally before releasing the linked live timer. If a save is uncertain, the widget reads
  Moxie to look for a copy. When it can’t tell, the entry is marked **May be in Moxie** and only goes out
  if you choose **Send anyway**.
- **Edit as you go:** ±5/±15 minute nudges, and type a start time or a duration (`45m`, `1.5h`, `1:30`).
- **Change the assignment** by choosing a client and project task, a ticket or standalone work.
  Choose **Whole timer** to move the entire session, or **From now** to preserve the earlier intervals under
  their original assignment. Notes and the next step stay with the work. **Undo assignment** restores the prior choice.
- **History, week by week:** charts on the left, entries on the right. Step back through past weeks with the arrows.
  Hours per day are set against the week before, clients against their own last week, and a strip shows the hours you
  usually work. Click a day or a client to list only that. Click an entry for all its details: times, project, task, notes, billable, whether it was sent, and its Moxie ID.
- **Missing time** appears after one active minute during work hours. At five minutes, choose the suggested start, now or skip.
- **Idle detection** asks about time away on the widget, even when collapsed. Choose **Keep**, **Discard**
  or **Discard & pause**. With several timers, choose which ones to correct. Change the five-minute
  threshold under **Settings → Focus & breaks → Ask about time away after**.
- **Project suggestions:** the app learns which apps (and, with Accessibility permission, which window titles) go with
  which client or project, and suggests them. The learned data stays in a local file.

## Insights

<img src="docs/images/workspace/insights.png" alt="Insights with shared time flagged for review" width="48%">
<img src="docs/images/workspace/history.png" alt="Weekly history and daily entries" width="48%">

**The coach** sits on top with one tip at a time and a button that does it: start an overdue task, send held time, protect
your best hours or open unbilled work. Set it up in **Pets → Coach**: topics (planning, focus, billing, follow-ups,
balance), how it talks, your goal and your weekly hours. Tips come from the figures on this Mac and need no AI. With an
AI engine on, it also writes one tip a day when you open Insights. The AI gets your hours, your goal and stand-ins such
as “Client A” and “Task 1”. Real names are sent only if you turn on **Share client and task names**. **One tip a day in
the bar** is optional.

A calm look back that counts what went right. Switch between **week**, **month** and **year**, and go back with the
arrows.

- **The numbers:** tracked hours, focus hours (and their share of tracked time), billable share, tasks done and focus
  blocks. Tracked time is compared with the same point last period, so Tuesday afternoon is set against last Tuesday
  afternoon, not a whole week.
- **Hours per day** (per month in the year view), with the focused part highlighted. Hover a bar for its numbers.
- **Wins:** your focus streak, best day, longest stretch, focus blocks finished and every drift you came back from.
- **Where the time went:** hours per client with the billable part shown in the bar. Click a client for its projects.
- **When you work:** a strip of your busiest hours of the day.

The expanded widget keeps the same size as you switch tabs. Use the gear in the top right or press
**⌘,** to open Settings. Use **Tasks → Focus** and **History** to return to a focus block or
review weekly entries. **Pets** and the voice controls stay in the bottom bar.
Insights counts each second of tracked and billable time once, including running timers. Project rows
show effort on each task. Check shared billable intervals in Today before estimating fees.
The main totals use this Mac’s timers. The separate Moxie breakdown checks invoice links when Moxie is connected.

## Client reports and SLA maintenance

<img src="docs/images/workspace/reports.png" alt="A sample one-hour care agreement with two monthly checks and a payment cycle" width="100%">

1. Open **Reports** and choose **Open example PDF** to try the FWS layout with fictional data.
2. Connect the Flying Web Solutions workspace through **Settings → Moxie account → Connect Moxie MCP**.
   Reports work independently of the live timer switch. Choose **Add client** and check the exact ID.
3. Enter the payment day. Open **Default projects → Only selected** to choose which projects to include in
   future reports and scheduled deliveries. Check **Time without a project** separately if needed.
   **All projects** includes unassigned time and future projects. Under **Project agreements**, choose
   **Add project** to set confirmed SLA hours or fixed estimates independently of the report selection.
4. For a one-hour maintenance agreement, set **Included hours** to 1 and leave **Updates** and
   **General review** selected. Choose the reminder lead time and hour. Start either timer in **Tasks**
   or **Reports**. Tick a step when completed. Completion never adds time and logged hours never mark
   a step done. The checklist resets each cycle. Allow notifications in macOS for reminders outside the widget.
5. Pick a period to see its hours, days worked, projects and entries before you make a PDF. To change one
   report, open **Projects in this report → Only selected** and choose the projects. The overview updates,
   then use **Generate PDF**. Use the pencil on an entry to correct its project, notes or billable setting in Moxie.
   Entries on an invoice are locked. Moxie links an entry to a project or a ticket, not both, so choosing a project
   replaces the ticket link and keeps the ticket’s name in the notes. **Restore default** brings back the agreement's selection.
   Only included work appears in totals, charts and activity notes. Reports use closed entries for the exact
   client across all users, including non-billable time. Open work stays separate. Review notes before sharing.
   **Report history** lists generated files, project selections and delivery outcomes.

<img src="docs/images/workspace/picker.png" alt="Selecting just the Website care project for a report" width="49%">
<img src="docs/images/workspace/editor.png" alt="Default projects and monthly maintenance setup" width="49%">

The named month is the end month. An October report with payment day 25 includes 25 September
through 24 October, using Dublin midnight boundaries. Missing payment days clamp to the final day
of that month. **Custom dates** includes both dates. Open periods are marked interim.

**Delivery** starts in manual mode. Each client can have a monthly PDF, a draft in Apple Mail, or an
explicitly approved automatic email to one address. Set an hour and a delay of up to 14 days after
the payment day. Mail uses the default sending account. Try a draft first and grant macOS Automation
permission if prompted. The app checks every five minutes and at launch, deferring checks during calls.
Keep the app running or enable **Settings → General → Open at login**. It catches up on missed runs
after activation. No server job runs while the Mac is asleep or the app is closed.

Scheduled deliveries wait for unresolved local time and running Moxie entries in the selected projects. Automatic mail also
waits for missing descriptions unless explicitly allowed. Resolve blocked items in **Report history**.
After an uncertain Mail handoff, check Drafts, Outbox and Sent before manually preparing another email.
Mail submission does not prove receipt. Reports never create invoices or change client records.

The renderer, logo and fonts are bundled from the FWS time-report skill. PDF generation uses local
Python with ReportLab and Pillow. With `uv` installed, the first run can download the pinned runtime
and dependencies. Without it, install both libraries for Python 3.9 or later. Generated PDFs, schedules
and completion state are private to the Mac under `~/Library/Application Support/MoxieTimer/Reports`.
The app removes its temporary input after rendering. For a build that exercises the local PDF renderer,
run `MOXIE_TEST_PDF=1 bash scripts/test.sh`.

## Your pet

<img src="docs/images/workspace/pets.png" alt="Companions, wardrobe, personality and daily quest" width="49%">
<img src="docs/images/workspace/settings.png" alt="Choosing Luna in the Companions settings" width="49%">

Open **Pets** or **Settings → Companions** to choose Pip, Bud, Luna, Mochi, Zig, Boo or Byte.
Choose **Classic** to see your unlocked classic pets. Both screens share your selection, nickname and
accessories. The pet stays in view on the left while you change things, and shows or says each change at once. You can
hide the pet and keep tracking.

- **Quests:** pick today’s main quest (20 XP): review your time, finish a focus block, take a planned break, finish two
  tasks, send your time or come back after drifting. The others give 10 XP as a bonus. Do the main quest on as many days as
  you work in a week (five at most) to open a chest with 60 XP.

- **Mood, levels and a wardrobe:** XP (about 1 per focused minute, plus bonuses) unlocks more to wear.
  **Wardrobe** shows every item, and you can try on the locked ones.
- **Skills: who the pet is and how it reacts.** Pick a **persona** (Coach, Hype friend, Calm mentor, Drill sergeant,
  Dry sarcastic, Italian nonna, Quiet, or your own), or let **Surprise me** pick a different one each day. Add
  **situation rules** that change its lines when something is true: morning start, late night, Monday morning or
  Friday afternoon, task due today, 90+ minutes without a break, a rough patch of drifts, a great run, or a long time
  away. Up to two rules apply at once, in the order you set. Settings → Companions → **Manage skills…** opens the editor,
  with example lines per moment (with `{task}`, `{app}`, `{level}`, `{streak}`) and a preview that writes sample lines.
  **Pets → Skills** shows which of the 12 moments each skill has lines for. **Fill** writes the empty ones from built-in
  lines and leaves yours alone. A situation rule speaks only in the moments it’s switched on for.
  Skills are Markdown files in `~/Library/Application Support/MoxieTimer/Skills`, so you can edit and share them.
- **Fresh lines every day:** with AI on, the pet rewrites 8 lines per moment for your persona and 4 for each situation
  rule once a day (and soon after you edit a skill), trying the "Write with" engine first (Claude Code CLI by
  default). A prepared line is used only while its context still fits. Displayed words stay fixed.
- **Pets → Personality** says a line as soon as you change the persona, mood, voice, volume or speed. Pick a moment
  under **What it says when…** to hear how it reacts. Hand-written check-ins, returns, focus endings and reviews also work offline.
  Open **Recent messages on this Mac** to favourite or retire a line.

<p align="center"><img src="Support/pets-preview.png" width="640" alt="Pets and their moods"></p>

### A voice of its own

<img src="docs/images/workspace/voice.png" alt="Voice frequencies, quiet hours and phrase previews" width="100%">

In **Settings → Voice & phrases**, choose Text only, Quiet, Balanced, Chatty or Custom.
Balanced includes spoken check-ins and allows up to three spoken prompts per rolling hour, at least
12 minutes apart across all timers. If a check-in comes sooner, the card still appears. Only playback
counts toward the limit. Chatty allows up to six spoken prompts per hour, at least six minutes apart.
Use the waveform to mute until tomorrow or for 30 minutes. Calls and breaks suppress automatic speech.
Personal names are off by default. **Greetings and reactions** can speak independently of names and quest
celebrations. Text only keeps the personality. Preview, favourite, retire or write phrases for each moment.
See the [phrase bank and timing rules](docs/design/moxie-timer/Voice.md).

| Voice | Runs on | Good at | Memory while loaded |
| --- | --- | --- | --- |
| **Mac voices** | Built in | Works right away; Premium/Enhanced voices sound best | — |
| **KittenTTS 2** | Local AI | 47 voices that act out emotions, sounds and stress | ~6 GB |
| **KittenTTS Mini/Micro/Nano** | Local AI | Tiny and instant, no expressions | ~0.4 GB |
| **Kokoro** | Local AI | 28 English voices, almost instant, can copy a voice from a recording | ~1.5 GB |
| **VoxCPM2** | Local AI | 30 languages; describe the voice you want or copy one; emotions as style | ~5–6 GB |
| **VibeVoice** | Local AI | Very natural English, copies a recording (research release) | ~4–5 GB |

- **One click to install:** each local voice gets its own Python environment in `~/.moxie-timer/voice` (uses `uv` if
  you have it). Models download to `~/.cache/huggingface`. Nothing is sent anywhere.
- **Slow voices still feel instant:** the pet writes and voices its next line for each moment in the background.
- **Copy a voice:** give Kokoro, VoxCPM2 or VibeVoice 5–30 seconds of one person speaking (any audio file, Voice
  Memos too). Only use a voice you have permission to copy.
- **Music makes room:** Spotify, Apple Music, YouTube in any browser and every other app go down to 20% while the pet
  talks, and come back as they were when it’s done. Choose the level, or turn it off, under **Settings → Voice &
  phrases**. It needs no permission, doesn’t touch any app’s volume slider, and never turns down a call.
- **Voice tags** in square brackets: an emotion at the start (`[joyful]`, `[stern]`…), a sound anywhere (`[laugh]`,
  `[sigh]`, `[pause]`…) and `[stress: word]`. The bubble hides them, and **Try a line** shows only the tags the
  selected voice understands.
- **Voice models on this Mac** lists every installed voice with its size, shows which model is loaded and how much
  memory it uses, and removes a voice in one click.
- **Call my name first:** with your name and a hot word, nudges open with "Sam, listen up!" in the line's emotion.

AI for picking tasks and writing lines (Settings → General) is tried in your order: Apple on-device (macOS 26 with Apple
Intelligence), Ollama, then the Claude Code, Codex or Gemini CLIs with your existing subscriptions.

## Calls

While another app uses the microphone (Zoom, Google Meet in a browser, Teams, Slack huddles, FaceTime…) you're
**in a call**: the timer keeps tracking, but the break screen, drift nudges, check-ins, idle prompts and pet bubbles
wait. A break that comes due during the call appears when it ends. No permission is needed: macOS only reports *that*
the mic is in use and by which app, never audio. Always-on recorders and dictation apps can be ignored, and there's an
**I'm in a call** switch for anything detection misses.

## Download

Grab the latest `MoxieTimer-x.y.z.zip` from [Releases](https://github.com/flyingwebie/moxie-timer/releases/latest),
unzip, and move it to /Applications. It's signed with an Apple Developer ID and notarized by Apple, so it opens
without Gatekeeper warnings.

It updates itself from GitHub Releases: a banner offers **Install & relaunch**, and a running timer carries over.

## Setup

1. In Moxie, open **Custom API** and choose **Enable**.
2. Copy the API key and the **workspace base URL** (e.g. `https://pod00.withmoxie.dev/api/public`) into **Settings → Moxie account**.
3. Enter the email of the Moxie user the time belongs to, or pick it from the workspace users list.
4. Press **Test connection**.

The API key is stored in the macOS Keychain.

<details>
<summary><b>Build from source</b></summary>

Requires macOS 14+ and Xcode 16+ (Swift 5.10+). Build with Xcode 26+ to include Apple's on-device AI engine.

```sh
./scripts/build-app.sh            # → build/MoxieTimer.app
./scripts/build-app.sh --install  # copies to /Applications and launches
./scripts/build-app.sh --notarize # also notarizes and staples (needs NOTARY_PROFILE)
```

Add `--universal` for an Apple Silicon + Intel binary. For development you can also `open Package.swift` in Xcode and
run the `MoxieTimer` scheme. Local builds are signed with the first "Developer ID Application" certificate in your
keychain (ad-hoc when there's none, or with `--adhoc`), so permissions survive rebuilds. To notarize locally, save your
credentials once with `xcrun notarytool store-credentials moxie-notary` and pass `NOTARY_PROFILE=moxie-notary`.

</details>

<details>
<summary><b>API limitations</b></summary>

| Moxie web widget | This widget | Why |
| --- | --- | --- |
| Billable toggle | Sent as `billable` (not in the documented schema) | The app checks the saved entry Moxie returns and tells you if the toggle was ignored. If Moxie rejects the field, the entry is saved again without it |
| Ticket link | Added to the entry's notes as `Ticket #123 …` | No ticket field on time entries |
| Recent list / edit entry | Local log of entries sent from this Mac | The API can't list, edit or delete time entries |
| Client logos | Initials | Not returned by `clients/list` |

Each pause closes the actual interval. Resuming starts a new one. An older clock stored with only an
elapsed duration is restored as a single interval up to its last pause or resume. Earlier pause times
cannot be reconstructed from that saved duration.

Endpoints used: `clients/list`, `projects/search`, `tasks/list`, `tasks/create`, `tasks/update`, `taskStages/list`,
`tickets/list`, `users/list`, `timeWorked/create`.

Marking a task complete sets it to the project type's "complete" stage via `tasks/update`. That endpoint accepts any
task fields but isn't fully documented, so the app checks Moxie's reply and tells you if the change wasn't confirmed.

</details>

<details>
<summary><b>Signing, local data and updates</b></summary>

Releases are signed with a Developer ID certificate and notarized by Apple (the certificate and notary credentials are
encrypted GitHub secrets), so macOS keeps the app's Keychain and Accessibility permissions across updates. The updater
only installs updates signed by the same certificate or by the project's Developer ID team.

Local entries (`~/Library/Application Support/MoxieTimer/history.json`) are backed up once a day, keeping 14 days;
restore from Settings → Local data. Restoring merges missing entries back without overwriting newer ones. AI-written
pet lines live in `pet-skill-lines.json` and the pet's skills in `Skills/` in the same folder.

On launch and every 6 hours, the app checks this repo's latest GitHub release. If the tag (`v1.2.0`) is newer than the
installed version, it downloads `MoxieTimer-<version>.zip`, checks it against the `.sha256` file, swaps the app bundle
in place and reopens it. You can also check manually in Settings or from the menu bar, or turn automatic checks off.
The app has to be somewhere it can write to, such as /Applications, and not opened straight from Downloads.

</details>

<details>
<summary><b>Releasing</b></summary>

```sh
./scripts/release.sh 1.2.0
```

This starts the **Release** workflow on GitHub. It builds a universal app, creates tag `v1.2.0`, and publishes
`MoxieTimer-1.2.0.zip` with a SHA-256 file. You can also run the workflow from the Actions tab or push a `v*` tag.
Installed copies offer the update automatically.

</details>

<details>
<summary><b>Icon and images</b></summary>

The app icon is original artwork (`Support/AppIcon.svg`). It doesn't use any Moxie logo or brand asset. Run
`swift scripts/make-icon.swift` to rebuild `Support/AppIcon.icns` from it.

The screenshots in `docs/images` are of the real app with made-up demo data (Northwind Studio, Bluebird Bakery and
friends are fictional). `scripts/marketing/render.sh` regenerates `hero`, `focus`, `time` and `insights`: it builds the
app's views with demo data in a throwaway home folder (your real data, settings and Keychain are never touched),
briefly shows each screen in a corner of your display to capture it, and lays out the 1600×900 images with headless
Chrome. Layouts live in `scripts/marketing/*.html`; `compose.sh` re-lays them out from saved captures.

</details>

## Disclaimer

**Moxie Timer is an unofficial, independent project. It is not made, endorsed, sponsored or supported by Moxie
(withmoxie.com) or its owners.** "Moxie" is a trademark of its owner and is used here only to describe what the app
works with.

This software is provided "as is", without warranty of any kind. The authors accept no responsibility or liability for
any loss of data, incorrect or missing time entries, billing errors, or any other damage arising from its use.
Use it at your own risk and check your time entries in Moxie.
