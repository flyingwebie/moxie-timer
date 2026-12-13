import AppKit
import PDFKit

enum ReportRenderer {
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MoxieTimer/Reports", isDirectory: true)
    }

    static var script: URL? {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        return bundle.url(forResource: "render_report", withExtension: "py", subdirectory: "Resources/FWS/scripts")
    }

    static func render(client: Ref, cycle: ReportCycle, payload: ReportPayload) async throws -> URL {
        guard let script else { throw ReportProblem("The FWS PDF renderer is missing. Rebuild the app bundle.") }
        return try await Task.detached(priority: .utility) {
            let fm = FileManager.default
            let root = directory
            let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: scratch, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: scratch) }
            try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let file = scratch.appendingPathComponent("report.json")
            try JSONEncoder().encode(payload).write(to: file, options: .atomic)
            let pdf = scratch.appendingPathComponent("report.pdf")
            let runner = Process()
            let args = ["-I", "-B", script.path, "--client", client.name, "--month", cycle.month,
                        "--payment-day", String(max(cycle.paymentDay, 1)), "--data", file.path, "--output", pdf.path]
            var params = args
            if cycle.custom {
                params += ["--first-day", ReportCycle.format(cycle.start, "yyyy-MM-dd"),
                           "--through", ReportCycle.format(cycle.end.addingTimeInterval(-1), "yyyy-MM-dd")]
            }
            let paths = [NSHomeDirectory() + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
            if let uv = paths.map({ $0 + "/uv" }).first(where: fm.isExecutableFile) {
                runner.executableURL = URL(fileURLWithPath: uv)
                runner.arguments = ["run", "--no-project", "--no-config", "--python", "3.12", "--with", "reportlab==4.5.1",
                                    "--with", "pillow==13.0.0", "python"] + params
            } else if let python = paths.map({ $0 + "/python3" }).first(where: fm.isExecutableFile) {
                runner.executableURL = URL(fileURLWithPath: python)
                runner.arguments = params
            } else { throw ReportProblem("Install uv or Python 3 with ReportLab and Pillow to generate reports.") }
            runner.currentDirectoryURL = scratch
            let output = Pipe()
            runner.standardOutput = output
            runner.standardError = output
            try runner.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            runner.waitUntilExit()
            guard runner.terminationStatus == 0,
                  let line = String(decoding: data, as: UTF8.self).split(separator: "\n").last,
                  let summary = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  (summary["entries"] as? Int) == payload.timeEntries.count,
                  let seconds = summary["seconds"] as? Double, abs(seconds - payload.seconds) < 0.001,
                  let document = PDFDocument(url: pdf), document.pageCount > 0 else {
                throw ReportProblem("Couldn’t verify the PDF. Check uv, its first-run download or Python’s ReportLab and Pillow installation.")
            }
            let slug = client.name.components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }.joined(separator: "-").prefix(64)
            let name = String(slug) + "-" + (cycle.custom ? cycle.key : cycle.month) + "-" + UUID().uuidString.prefix(8) + ".pdf"
            let result = root.appendingPathComponent(String(name))
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: pdf.path)
            try fm.moveItem(at: pdf, to: result)
            return result
        }.value
    }
}

@MainActor
enum ReportMail {
    // All client-supplied values are Apple event parameters, never AppleScript source.
    static let source = """
    on deliver(addressText, subjectText, bodyText, filePath, shouldSend)
        set reportFile to POSIX file filePath as alias
        tell application "Mail"
            set letter to make new outgoing message with properties {subject:subjectText, content:bodyText & return & return, visible:false}
            tell letter
                make new to recipient at end of to recipients with properties {address:addressText}
                make new attachment with properties {file name:reportFile} at after last paragraph
            end tell
            if (count of attachments of letter) is not 1 then error "Check attachment"
            if shouldSend then
                if not (send letter) then error "Check Outbox"
            else
                set visible of letter to true
                activate
            end if
        end tell
        return "ok"
    end deliver
    """

    static func deliver(_ plan: ReportPlan, cycle: ReportCycle, url: URL, send: Bool) throws {
        guard plan.validAddress, !send || (plan.delivery == .automatic && cycle.end <= Date.now && !cycle.custom),
              url.pathExtension == "pdf", FileManager.default.fileExists(atPath: url.path),
              let script = NSAppleScript(source: source) else { throw ReportProblem("Check the recipient and PDF before opening Mail.") }
        let event = NSAppleEventDescriptor(eventClass: 0x61736372, eventID: 0x70736272, targetDescriptor: nil,
                                           returnID: -1, transactionID: 0)
        event.setParam(NSAppleEventDescriptor(string: "deliver"), forKeyword: 0x736e616d)
        let args = NSAppleEventDescriptor.list()
        let subject = "Time report · \(plan.client.name) · \(cycle.label)".components(separatedBy: .newlines).joined(separator: " ")
        for (i, value) in [plan.recipient, subject, plan.message, url.path].enumerated() {
            args.insert(NSAppleEventDescriptor(string: value), at: i + 1)
        }
        args.insert(NSAppleEventDescriptor(boolean: send), at: 5)
        event.setParam(args, forKeyword: 0x2d2d2d2d)
        var error: NSDictionary?
        let result = script.executeAppleEvent(event, error: &error)
        guard error == nil, result.stringValue == "ok" else {
            throw ReportProblem("Check Mail’s Drafts, Outbox and Sent folders, then check Automation permission in System Settings.")
        }
    }
}

extension ReportRenderer {
    static func example() async throws -> URL {
        let cycle = ReportCycle.containing(.now, day: 1).shift(-1)
        let client = Ref(id: "sample", name: "Example only · Northwind Studio")
        let project = ReportProject(id: "sample-care", name: "Website care", kind: .sla, allowance: 1)
        let tasks = [("Updates", "Applied site updates and checked the contact form.", 2400.0),
                     ("General review", "Reviewed page layouts and checked backups.", 1500.0)]
        let rows = tasks.enumerated().map { index, item in
            let start = cycle.start.addingTimeInterval(Double(index + 1) * 86400 + 36000)
            return ReportEntry(id: String(index), clientId: client.id, timerStart: start.formatted(.iso8601),
                               timerEnd: start.addingTimeInterval(item.2).formatted(.iso8601), durationSeconds: item.2,
                               projectId: project.id, projectName: project.name, taskName: item.0, notes: item.1)
        }
        return try await render(client: client, cycle: cycle, payload: ReportPayload(timeEntries: rows, projects: [project.metadata]))
    }
}
