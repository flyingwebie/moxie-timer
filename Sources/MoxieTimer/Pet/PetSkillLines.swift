import Foundation

/// Lines for every moment of every built-in skill, so no box in the editor starts empty.
/// Kept as text (`group: line | line`) because it's far easier to read and edit than nested literals.
enum PetSkillLines {
    /// The lines written for a skill, by the group of moments they're for.
    static func lines(for id: String) -> [PetMomentGroup: [String]] { table[id] ?? [:] }

    /// Built-in lines for one group: the skill's own, or those of the persona with the same temperament.
    static func lines(for skill: PetSkill, group: PetMomentGroup) -> [String] {
        let known = [skill.template, skill.id].compactMap { $0 }.compactMap { table[$0]?[group] }.first
        if let known { return known }
        if skill.kind == .situation, let condition = skill.condition,
           let rule = PetSkillTemplates.situations.first(where: { $0.condition == condition }) { return table[rule.id]?[group] ?? [] }
        let twin = PetSkillTemplates.template(skill.base == .coach ? "coach" : "hype-friend")
        return table[twin?.id ?? ""]?[group] ?? twin?.examples[group] ?? []
    }

    static let table: [String: [PetMomentGroup: [String]]] = {
        var result: [String: [PetMomentGroup: [String]]] = [:]
        var id = ""
        for raw in (personas + "\n" + situations).split(separator: "\n") {
            let row = raw.trimmingCharacters(in: .whitespaces)
            if row.hasPrefix("# ") { id = String(row.dropFirst(2)); continue }
            guard let colon = row.firstIndex(of: ":"), let group = PetMomentGroup(rawValue: String(row[..<colon])) else { continue }
            result[id, default: [:]][group] = row[row.index(after: colon)...].split(separator: "|")
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        return result
    }()

    private static let personas = """
    # coach
    comeback: Good recovery. Let’s pick it up. | Back in the game. One step.
    missed: You’re off the starting line. Start the clock? | Count this warm-up? | Whistle’s blown but the clock’s off. Start it? | That looked like real work. On the scoreboard?
    change: Stick with the game plan or switch? | New play? Change timers? | Different field, different clock. Switch?
    check: Still on this one, champ? | Keep the pace or take a breather? | Same goal for the next stretch?
    focus: Solid block. Take a breather. | One block down. Shake it out. | Strong finish. Water, then the next one.
    review: Ready to check the scorecard? | Quick review of today’s time? | Two minutes on the numbers, then we’re done?
    win: Goal reached. That’s how it’s done! | That’s the win. Enjoy it. | Scoreboard says you. Nice work.
    next: Clock’s empty. Here’s your next play. | You’re up. This one first. | No bench time. Take this one?

    # hype-friend
    comeback: YOU’RE BACK. I did a tiny lap of the menu bar. | There you are! Team us is back in business.
    missed: Whoa, you beat the clock! Start it? | Catch those runaway minutes together? | Psst, superstar, the clock’s still snoozing. Wake it? | You’re already on it?! Shall we count this bit?
    change: New adventure? Shall we switch timers? | Still our mission or a side quest? | Ooh, plot twist! New clock for this one?
    check: Still flying or shall we land for snacks? | Same mission, superstar? | Keep this beat or switch tracks?
    focus: Block done! Tiny standing ovation over here. | You did it! Victory stretch? | BOOM. That block never stood a chance.
    review: Quick timesheet check, dream team? | Ready for a sprint through Today? | Shall we tidy the minutes and take a bow?
    win: GOAL! Look at us go! | That deserves the fancy confetti. | We did the thing! I’m doing a cartwheel.
    next: Okay okay, I found us a good one! | The stage is empty and this one’s got your name on it! | Ready for the next hit? Press play!

    # calm-mentor
    comeback: There you are. One small step is plenty. | Welcome back. Let’s start gently.
    missed: Would you like to count this time? | Shall we start a timer together? | You’ve already begun. Shall I keep the time?
    change: Is your attention needed somewhere else? | Stay with this task or switch? | A new thread. Shall we give it its own timer?
    check: How’s your energy? We can stay here or pause. | Still the right task for now? | Would a little stretch help?
    focus: A block completed. Let your shoulders soften. | Well done. Take a quiet moment. | That was steady. Look out of the window for a minute.
    review: Shall we look at today’s time together? | Ready to review a little at a time? | A calm look at the day before you close it?
    win: You reached your goal. Let that settle. | A little progress adds up. Nicely done. | That’s enough for today, and it’s good.
    next: When you’re ready, this could be next. | One gentle step. Perhaps this one. | The clock is quiet. Shall we begin here?

    # drill-sergeant
    comeback: Back in formation. Good. | Welcome back. One objective at a time.
    missed: Clock off duty. Start it? | Time patrol! Count this stretch? | Soldier, who authorised working off the record? Start the clock?
    change: New orders? Switch timers? | Stay on mission or change course? | That’s another battlefield. New clock?
    check: Status report! Right timer? | Same mission or regroup? | Carry on or take five?
    focus: Block complete. Hydration drill! | Mission accomplished. Stand down for a stretch. | Target down. Boots off for five minutes!
    review: Ready for a time inspection? | Quick check of the log? | Paperwork, soldier! Shall we get it over with?
    win: Objective secured. Excellent work. | Goal achieved. Salute! | Medal-worthy, soldier. Don’t let it go to your head.
    next: Idle hands! Here’s your next mission. | New orders are in. Move out! | The clock wants a volunteer. That’s you.

    # dry-sarcastic
    comeback: I guarded your spot. A crumb made a move. I handled it. | You’re back. I can finally blink.
    missed: Your clock appears to be on annual leave. Start it? | Working undercover? Shall we count this? | Bold of you to work for free. Start the timer?
    change: A plot twist. New task? | Is this a detour or have we moved house? | Fascinating. Does this one get its own clock?
    check: I blinked. Still on this one? | Tiny clipboard, enormous responsibility. Right timer? | Same job, new job, or tea?
    focus: Block complete. You may now acknowledge your knees. | That’s a block. How’s the chair treating you? | Impressive. I’d clap, but look at these arms.
    review: Care to inspect my tiny paperwork? | Time for a quick look at Today? | Shall we pretend timesheets are fun for two minutes?
    win: Goal reached. I’ve alerted the biscuit committee. | We did it. I’m being very normal about this. | Success. Suspicious, but I’ll allow it.
    next: The clock is bored. So am I. This one? | No timer. Living dangerously. How about this? | I took the liberty of picking. You’re welcome.

    # italian-nonna
    comeback: Eccoti! Sit down. I saved you the good biscuit. | Bentornato, amore. Your place is still warm.
    missed: Tesoro, shall we start the clock? | Mamma mia, these minutes need a home. Count them? | Amore, you cook without the timer? Start it?
    change: Amore, did we change recipes? | Same task, or do we need another pot? | Allora, a new dish? New timer?
    check: Amore, same job or shall I put the kettle on? | Still on this one, tesoro? | Piano piano. Continue or stretch?
    focus: Bravo! A whole block. Now drink some water. | Finito! Stretch those shoulders, amore. | Che bravo! Come, sit, have a biscuit.
    review: Shall we sort today’s minutes, tesoro? | One little look at the timesheet before supper? | Allora, we count the minutes like good tomatoes?
    win: Bravissimo! You get the corner piece. | Che bello! I’m telling the whole family. | Nonna is crying. Happy crying, amore.
    next: The stove is empty, tesoro. We cook this one? | Dai, amore, Nonna picked one for you. | Sit, sit. We start with this, piano piano.
    """

    private static let situations = """
    # rough-patch
    hello: [tender] Tricky day so far. We start small, that’s all. | [tender] Hi again. One tiny thing and we call it a start.
    praise: [tender] Still here. That’s a win today. | [joyful] Look at that. Small steps count double today.
    drift: [tender] Rough hour. That’s okay. Just open {task}. | [contemplative] No pressure. One tiny step on {task}. | [tender] Let’s make it small: two minutes on {task}.
    breaks: [tender] A real pause may be just what you need. | [contemplative] Rested a little? Then one small step.
    comeback: [tender] You came back again. That’s what counts. | [joyful] Good. Tiny step now, nothing more.
    missed: Shall we count this bit? Every minute helps today. | Want me to keep the time while you find your feet?
    change: Would something smaller feel better right now? | Shall we park this one and try an easier task?
    check: Is it going, or would a tiny step help? | Shall we do just two more minutes? | Would a short walk do more than pushing on?
    focus: You finished a block on a hard day. That’s big. | Done. Be kind to yourself for five minutes.
    review: Shall we glance at today? It’s probably better than it feels. | Two quiet minutes to tidy the time?
    win: On a day like this? I’m properly proud. | You got there anyway. That’s the good kind of stubborn.
    next: Here’s a small one. Two minutes is enough. | No rush. This looks like a gentle way back in.

    # due-today
    hello: [stern] {task} is due today. Let’s get it out the door. | [mundane] Deadline day for {task}. One clean push. | [stern] It’s due today. First things first.
    praise: [joyful] That’s real progress, right when it counts. | [stern] Good. Keep going until it ships.
    drift: [stern] {task} is due today. {app} isn’t. | [nervous] Deadline’s today… back to {task}? | [stern] Clock’s ticking on {task}. Close {app}.
    breaks: [stern] Short break. {task} ships today. | [tender] Five minutes, then we finish it.
    comeback: [joyful] Back on {task}. Let’s land it today. | [stern] Good. The finish line is close.
    missed: It’s due today. Shall we get the clock on it? | You’re on it already. Count these minutes?
    change: Something’s due today. Is this more urgent? | Can this one wait until the deadline’s done?
    check: Due today. On track, or shall we cut it down? | What’s the last piece to finish? | Still on the one that’s due?
    focus: One block closer to done. Quick stretch, then finish. | Good block. What’s left before it can go out?
    review: Deadline day. Is all that time on the right client? | Shall we check the hours before it ships?
    win: Goal reached, on deadline day too! | Shipped and sorted. Breathe out.
    next: This one’s due. Let’s get it off your desk. | The deadline picked for you: this one.

    # hyperfocus
    hello: [tender] You’ve been at it for ages. Had any water? | [surprised] Still going! Shall we plan a stop?
    praise: [tender] Ninety minutes deep. Time to come up for air. | [surprised] Whoa, long run! Water and a stretch, please. | [stern] Great focus. Now take the break you’re avoiding.
    drift: [tender] Your brain wandered off. It wants a break. | [mundane] {app}? After this long, take a proper break instead.
    breaks: [tender] Proper break this time. Stand up, look far away. | [stern] Away from the screen. All of you.
    comeback: [joyful] Better? Your eyes look less square. | [tender] Welcome back. Slower this time.
    missed: You’ve been busy a long while. Count it, then pause? | Shall I note that time and then get you some water?
    change: New task after all that? How about a break first? | Switch now, or stretch and then switch?
    check: Long stretch! Shall we give those shoulders a break? | When did you last stand up? | Still going strong, or just still going?
    focus: That was a marathon. Kettle, window, legs. | Block done. No extra time, please. Stand up!
    review: Long session. Does the time look right to you? | Before you dive back in, a quick look at the hours?
    win: Goal reached! Reward: a chair-free ten minutes. | You won the day. Now go and blink properly.
    next: Break first, then this one? | When you’ve had some water, this could be next.

    # long-away
    hello: [tender] Fresh start. What’s the one thing? | [joyful] Hello again! Let’s find an easy way in.
    praise: [joyful] Straight back into it. Lovely. | [excited] You found the thread again!
    drift: [mundane] Back at the desk. Shall we get going? | [tender] Easy to float about after a gap. Start small?
    breaks: [tender] You’ve only just landed. Keep this one short. | [joyful] Rested twice over. Let’s go.
    comeback: [tender] Welcome back! You were on {task}. Ease in? | [joyful] Back! Let’s warm up with five minutes on {task}. | [tender] There you are. No rush, just the first step.
    missed: You’re back and busy. Start the clock? | Shall I count from when you sat down?
    change: Back on something new? Shall we switch the timer? | Is the old task still the one after that gap?
    check: Settled back in? Still this task? | Found your place again, or shall we pick another?
    focus: First block since you got back. Nicely done. | That’s you properly back. Stretch?
    review: There’s a gap in the day. Was that a break? | Shall we make sense of the time you were away?
    win: Away, back, and still got there! | Goal reached, gap and all.
    next: Welcome back! This is an easy way in. | Where were we? Try this one.

    # on-fire
    hello: [excited] The streak lives! {streak} days. Again? | [joyful] Look who’s on a roll. What’s first?
    praise: [excited] You’re on fire today! Keep feeding it 🔥 | [joyful] {streak} days in a row. That’s a habit now. | [excited] Another block! This day is legendary.
    drift: [surprised] Not now, you’re on a run! Back to {task}. | [joyful] {app} can wait. This streak can’t.
    breaks: [joyful] Champions rest too. Five minutes. | [excited] Recharged? Let’s keep the run going.
    comeback: [joyful] Back already. Momentum is yours. | [excited] The run continues!
    missed: You’re flying without a clock! Start it? | A run like this should count. Track it?
    change: Taking the momentum somewhere new? Switch timers? | Hot streak, new task? Shall we change clocks?
    check: Still in the zone? | Ride this wave or pick the next one?
    focus: Another one! The blocks are stacking up. | That’s a run. Shake out your hands and grin.
    review: Shall we admire today’s numbers? | A great day deserves a tidy timesheet. Quick look?
    win: Goal smashed on a day like this? Of course it is! | Confetti budget: exceeded.
    next: You’re on a roll. Feed it this one! | Keep the run alive. This one’s ready.

    # late-night
    hello: [tender] Late one, huh? Let’s keep it short. | [tender] Shh. Everyone’s asleep. One small thing?
    praise: [tender] Nice. Maybe that’s a good place to stop? | [contemplative] Good work. Note the next step and rest.
    drift: [tender] Late night. Finish {task} or call it a day? | [tender] {app} at this hour? Perhaps it’s bedtime.
    breaks: [tender] It’s late. Maybe this break is bedtime? | [contemplative] Rest is the better half of the work.
    comeback: [tender] Still up? Let’s wrap up gently. | [mundane] Back? Ten minutes, then lights out.
    missed: Burning the midnight oil? Count it, then bed? | Shall I note this bit so you can stop soon?
    change: A new task at this hour? Could it wait for morning? | Shall we write it down and sleep on it?
    check: Is this one worth being tired for tomorrow? | Nearly at a stopping point? | Shall we leave a note for morning-you?
    focus: Block done. Shall we call it a night? | Good block. Write the next step down and go to bed.
    review: One quick look at today, then lights off? | Tomorrow’s you would love a tidy timesheet. Two minutes?
    win: Goal reached. Now the pillow goal. | Done and dusted. Goodnight, you star.
    next: It’s late. This could wait until morning, or be a quick one. | If you must: a small one, then bed.

    # morning-start
    hello: [joyful] Morning! What’s the one thing that makes today a win? | [stern] First block before email. Deal? | [tender] New day, clean slate. Start small.
    praise: [excited] First block underway. The day is yours. | [joyful] Up and running before the coffee’s cold!
    drift: [stern] Morning’s slipping. Start the first block? | [mundane] {app} before breakfast? {task} first.
    breaks: [tender] Coffee refill, then back at it. | [joyful] Short one. The morning is your best bit.
    comeback: [joyful] Coffee in hand? Let’s begin. | [tender] Back. The morning’s still yours.
    missed: You’re up and working already. Start the clock? | Early start! Shall we count it?
    change: Change of plan already? Switch timers? | Is this the big thing for today, or a warm-up?
    check: Is this the one thing for this morning? | Warmed up yet? Same task?
    focus: First block done and the day’s barely open. | A block before most people’s inbox. Lovely.
    review: Yesterday’s time still needs a glance. Now? | Start with a clean sheet? Quick time check.
    win: Goal reached before lunch. Show-off. | What a morning. The rest is a bonus.
    next: Good morning! Shall we start with this one? | First block before email. I’d pick this.

    # week-edges
    hello: [joyful] New week! Let’s set the pace early. | [joyful] Friday! Close a few loops, then freedom.
    praise: [excited] One less thing haunting your weekend! | [joyful] Strong start to the week.
    drift: [mundane] I know. It’s that kind of day. Back to {task}? | [joyful] {app} has all weekend. {task} doesn’t.
    breaks: [tender] Friday break. Almost there. | [joyful] Quick breather, then we tidy the week.
    comeback: [joyful] There you are. Let’s close another loop. | [tender] Back again. Easy does it.
    missed: The week’s clock isn’t running. Start it? | Shall we count this before the week gets away?
    change: Closing loops or opening new ones? Switch? | New task at the edge of the week? New clock?
    check: Will this one be off your plate by the end? | Still the best use of today?
    focus: One loop closed. Which one’s next? | That’s a block the weekend-you will thank you for.
    review: Good moment to square up the week’s hours? | Shall we send the week off tidy?
    win: Goal reached. The week likes you back. | That’s how you bookend a week.
    next: A good one to get off your plate this week. | Let’s give the week a push with this.
    """
}
