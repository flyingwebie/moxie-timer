import Foundation

/// Written atomically with every interval. Only the original command or an explicit
/// retry may mutate the portal. Recovery after a crash is always read-only.
struct MirrorStop: Codable, Hashable {
    let owner: UUID
    let account: String
    let requested: Date
    var identity: String?
    var post: Bool
    var savedID: String?
    var disputed: Bool
    var adjusted: Bool
}

struct TimerDiagnostic: Identifiable {
    let id = UUID()
    let time = Date()
    let reference: String
    let action: String
}

extension TimerStore {
    var accountKey: String {
        let connection = UserDefaults.standard.string(forKey: "timerConnectionID")
        return [settings.baseURL, settings.userEmail, connection].compactMap { $0 }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.joined(separator: "|")
    }

    var recovery: [LoggedEntry] {
        history.pending.filter { $0.mirrorStop != nil }
    }

    func recoveryRows(_ owner: UUID) -> [LoggedEntry] {
        recovery.filter { $0.mirrorStop?.owner == owner }
    }

    func recordStop(_ record: MirrorStop, message: String?) throws {
        let old = recoveryRows(record.owner)
        guard !old.isEmpty else { throw LogError.changed }
        var rows = old
        for i in rows.indices {
            rows[i].mirrorStop = record
            rows[i].sendError = message
            rows[i].needsVerification = true
            rows[i].moxieId = record.savedID
        }
        guard old != rows else { return }
        guard history.replace(old, with: rows) else { throw UpdateError(history.storageError ?? "Couldn’t save the stop request.") }
    }

    func resolveStop(_ record: MirrorStop, matches: [String: MoxieRemoteEntry]) throws {
        let old = recoveryRows(record.owner)
        guard !old.isEmpty, old.allSatisfy({ $0.mirrorStop == record }) else { throw LogError.changed }
        var rows = old
        for i in rows.indices {
            if let match = matches[rows[i].id] { rows[i].link(to: match) }
            rows[i].mirrorStop = nil
            rows[i].needsVerification = nil
            rows[i].sendError = nil
        }
        guard history.replace(old, with: rows) else { throw UpdateError(history.storageError ?? "Couldn’t save confirmation.") }
        notice = matches.isEmpty ? "Stopped in Moxie · Held in Today" : "Verified in Moxie."
    }
}
