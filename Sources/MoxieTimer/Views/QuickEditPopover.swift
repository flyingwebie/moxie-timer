import SwiftUI

struct QuickEditClockPopover: View {
    let clockID: UUID
    let onClose: () -> Void
    @Environment(TimerStore.self) private var timer
    @Environment(WidgetUI.self) private var ui

    var body: some View {
        if let item = timer.clock(clockID) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(item.isUntitled ? "Name this timer" : "Edit timer").font(.headline)
                        Spacer()
                        Button("Full details ›") {
                            onClose()
                            ui.editDetails(for: clockID, timer: timer, focusTitle: false)
                        }.buttonStyle(.link)
                    }
                    ClockAssignmentEditor(item: item, compact: true, onClose: onClose)
                }.padding(16)
            }.frame(width: 364, height: min(475, max(260, ui.displaySize.height - 110)))
                .foregroundStyle(Theme.ink).background(.white)
        } else {
            Text("This timer has closed.").padding()
        }
    }
}

/// Keep edits separate from the live clock until the destination and scope are explicit.
struct ClockAssignmentEditor: View {
    let item: WorkClock
    let compact: Bool
    var onClose: (() -> Void)?
    var onPendingChange: (Bool) -> Void = { _ in }
    @Environment(TimerStore.self) private var timer
    @Environment(TaskInbox.self) private var inbox
    @Environment(Catalog.self) private var catalog
    @Environment(AppSettings.self) private var settings
    @Environment(MoxieLiveTimer.self) private var live
    @State private var edited: EntryDraft?
    @State private var original: EntryDraft?
    @State private var error: String?
    @FocusState private var typing: Bool
    private var draft: EntryDraft { edited ?? item.draft }

    private func stage(_ value: EntryDraft) {
        if original == nil { original = item.draft }
        edited = value
        error = nil
    }

    private var matches: [MoxieTask] {
        let q = draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard compact, !q.isEmpty, draft.task == nil, draft.ticket == nil else { return [] }
        return Array(inbox.visibleTasks.filter {
            ($0.name + " " + $0.timerDraft.contextLabel).localizedCaseInsensitiveContains(q)
        }.prefix(3))
    }

    var body: some View {
        let binding = Binding(get: { draft }, set: stage)
        VStack(alignment: .leading, spacing: 9) {
            if compact {
                TextField("Title or notes", text: binding.notes).textFieldStyle(.roundedBorder).focused($typing)
                ForEach(matches) { task in
                    Button {
                        var next = draft
                        next.assignLinks(from: task.timerDraft)
                        stage(next)
                    } label: {
                        Label(task.timerDraft.destination, systemImage: task.isTicket ? "ticket" : "checklist")
                            .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.link)
                }
            }
            EntryFields(draft: binding, showNotes: false)
            if let original, let edited {
                if !original.sameAssignment(as: edited) {
                    Text("From " + original.destination + (original.isBillable ? " · Billable" : " · Non-billable"))
                        .font(.caption).foregroundStyle(Theme.muted)
                    Text("To " + edited.destination + (edited.isBillable ? " · Billable" : " · Non-billable"))
                        .font(.callout.bold())
                    if item.id == timer.mirrorID {
                        Text("The live timer keeps its original links until Stop. Split intervals go to Today.")
                            .font(.caption).foregroundStyle(Theme.muted)
                    }
                }
                HStack {
                    Button("Cancel") { reset(); onClose?() }
                    Spacer()
                    if item.session.isRunning && !original.sameAssignment(as: edited) {
                        Button("From now") { commit(split: true) }.disabled(edited.needsAssignmentReview)
                    }
                    Button(original.sameAssignment(as: edited) ? "Save" : "Whole timer") { commit(split: false) }
                        .disabled(edited.needsAssignmentReview)
                }.controlSize(.small)
            } else {
                HStack {
                    if timer.canUndoAssignment { Button("Undo assignment") { timer.undoAssignment() } }
                    Spacer()
                    if compact { Button("Done") { onClose?() } }
                }
            }
            if let error { Text(error).font(.caption).foregroundStyle(Theme.danger) }
        }
        .disabled(timer.isSaving)
        .onChange(of: edited != nil) { _, pending in onPendingChange(pending) }
        .onDisappear { onPendingChange(false) }
        .onAppear { if compact { NSApp?.activate(); typing = true } }
        .task {
            if compact && settings.isConfigured {
                await catalog.loadClients()
                await inbox.refreshIfStale(mcp: live.isActive ? live.mcp : nil)
            }
        }
    }

    private func reset() { original = nil; edited = nil; error = nil }

    private func commit(split: Bool) {
        guard let original, var edited, let current = timer.clock(item.id) else { return }
        if !compact {
            edited.notes = current.draft.notes
            edited.background = current.draft.background
            edited.nextStep = current.draft.nextStep
        }
        guard current.draft.sameAssignment(as: original), !compact || current.draft == original else {
            error = "This timer changed. Cancel and check its latest details."
            return
        }
        if original.sameAssignment(as: edited) {
            timer.updateDraft(item.id) { $0 = edited }
        } else if !timer.reassign(item.id, from: current.draft, to: edited, splitAt: split ? .now : nil) {
            error = "Couldn’t apply this split. Check the timer and try again."
            return
        }
        reset()
    }
}
