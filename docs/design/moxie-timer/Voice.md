# What Pip says and when

**44 original lines plus persona-specific alternatives.** Spoken prompts are optional. A person already using a muted or text-only pet keeps that choice. With speech enabled, start on Balanced. No audio is included in this design.

## Personality and privacy

Open **Pets → Personality** to try a moment. The current persona and up to two situation rules apply to
the text even during quiet hours. **Text only** keeps visual messages. Quiet as a persona leaves the
pet silent, while the Quiet frequency limits how often it can speak. Necessary timer decisions still work.

![Luna trying a dry check-in](../../images/recovery/pets.png)

**Greetings and reactions** controls speech for everyday encouragement separately from **Quest complete**.
Turning off names keeps the character and withholds automatic personal context. Use placeholders in
custom lines and skills. Literal text you put in the skill can be included in optional AI requests.
Existing Markdown files stay in place. The editor supports additional examples for missed starts,
changes, check-ins, reviews and wins. Recent messages stay in memory for the current launch.

## Frequency

| Preset | Maximum in any 60 minutes | Minimum gap | What gets through |
| --- | ---: | ---: | --- |
| Text only | 0 | — | Silent cards with the same actions |
| Quiet | 1 | 30 min | Missing time or a requested daily review |
| Balanced | 3 | 12 min | Missing time, task changes, check-ins, focus endings and reviews |
| Chatty | 6 | 6 min | Also enables returns, celebrations, greetings and reactions |
| Custom | 0–8 | 5–60 min | Choose events, limits and quiet hours independently |

These limits apply across all timers and count a line once playback starts. A quiet hour with no useful prompt stays quiet. Turning **Pet prompts** off hides optional bubbles and speech. Billing conflicts and save failures remain visible. The waveform in the widget offers **Mute for 30 minutes**, **Mute until tomorrow** and **Voice settings**.

| Moment | Trigger and response |
| --- | --- |
| Missed start | During work hours, show an untracked indicator after 1 active minute without a relevant clock. After 5 minutes, ask once. A background export alone should not suppress this. Offer the detected start, now or skip. |
| Possible switch | After 3 minutes in a user-marked distraction or a different known project, ask about the focused task. Keep timing. Offer return, switch or “This is work”. Suppress a dismissed suggestion for this context until it changes. |
| Check-in | Defaults to every 25 minutes, including active focus blocks. Settings → Reminders can exclude blocks. Wait during brief inactivity and restart after a call, break or confirmed absence. Offer continue, switch and take a break. |
| Return | Show the saved step after an explicit return. Keep it silent if the question that caused it was spoken. |
| Focus ending | Give one cue. Offer a break or another block. Never stop client clocks because a block ended. |
| Review | Once at the chosen review time on workdays, only when there is something to resolve. If a call is in progress, offer a silent summary afterwards. |
| Quest complete | Once per completed daily goal. Show the outcome and let it fade. No response required. |

### When several things happen together

1. A call, manual mute, quiet hours or a break suppresses unsolicited speech. Cancel queued or late audio. After a call, show only the still-relevant summary. A long day never triggers a burst of missed messages.
2. Choose one useful question. Missed time comes first, then a likely task change, a scheduled review, a focus ending, a check-in and finally a celebration. Combine coincident wins into the same card.
3. If speech is at its limit, use a silent card for necessary decisions. Drop stale encouragement. Never repeat an ignored prompt more loudly.
4. Rotate through eligible lines for that moment before reusing one. A favourite goes earlier in the next rotation. **Retire** removes the line until restored. **Listen** uses sample data. Keep client names, task names, app names and money private by default.

## Playful phrase bank

The editor substitutes real values only when the facts are known. Use natural singulars and times when speaking. If a detail is missing or private, choose another line. A question about activity never automatically creates a billable entry.

### Missed timer · 8

1. Found {minutes} loose minutes. Want me to keep them?
2. You started before the clock did. Count the last {minutes} minutes?
3. The timer’s still in its pyjamas. Wake it up?
4. I can start from {time}. Does that sound right?
5. Was that work, or shall we let those minutes go?
6. Need a clock for this one?
7. Want to start now and name it later?
8. {name}, did those {minutes} minutes count?

### Task switch · 6

1. New job, new clock?
2. Still on this one, or shall we switch?
3. Want to leave this running in the background?
4. I’ve got your place. What are we timing now?
5. Are both timers still doing useful work?
6. Quick detour or a new task?

### Check-in · 7

1. Is this still the right timer?
2. Keep going, switch, or stretch?
3. How’s that first step going?
4. Want five quiet minutes to finish up?
5. I’ve got two clocks running. Still need both?
6. Shall we save a note for later?
7. Ready for a smaller step?

### Back on task · 5

1. Right where you left it.
2. Welcome back. I kept your spot.
3. Headphones on. I’ll keep time.
4. Your next step is still here.
5. Back together. Ready when you are.

### Focus finished · 8

1. Block done. Your timer’s still running.
2. That’s {minutes} minutes. Fancy a stretch?
3. Paws off the keyboard for a minute?
4. Good place to pause. Save a note?
5. That block’s in the bag. Another one?
6. Want a shorter round next?
7. I’ll watch the clock. Go get some water.
8. Nice work. Shall we wrap this one up?

### Time review · 6

1. Two clocks shared {minutes} minutes. Who gets them?
2. There’s a gap at {time}. Was that a break?
3. One entry still needs a client.
4. Ready to check today’s timesheet?
5. I’ve kept your entries here. Want to review them?
6. One last overlap to sort out.

### Quest complete · 4

1. You caught {minutes} minutes that nearly slipped off your timesheet.
2. Every entry has a home. Nicely done.
3. All checked. Tomorrow’s you says thanks.
4. That’s the last overlap sorted. Tiny fox dance!

## Same moment, different personality

| Situation | Calm | Direct | Playful |
| --- | --- | --- | --- |
| No clock | Would you like to count this time? | Start from {time}? | Found {minutes} loose minutes. Want me to keep them? |
| Different task | We can save your place here. | Pause this and switch? | New job, new clock? |
| Review | Your entries are ready when you are. | Review today’s entries? | Two clocks shared {minutes} minutes. Who gets them? |

Keep the existing personas and custom skills. The examples demonstrate tone changes. Keep totals, privacy, action labels and the meaning of each choice consistent across personas. Voice model settings stay under **Voices**, separate from how often the pet speaks.
