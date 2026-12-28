import SwiftUI

struct AccountSettings: View {
    @Environment(AppSettings.self) private var settings
    @Environment(Catalog.self) private var catalog
    @Environment(WidgetUI.self) private var ui

    @State private var users: [MoxieUser] = []
    @State private var status: String?
    @State private var statusIsError = false
    @State private var isTesting = false

    var body: some View {
        @Bindable var settings = settings

        VStack(alignment: .leading, spacing: 14) {
            field("API key") {
                SecureField("Paste your workspace API key", text: $settings.apiKey)
                    .textFieldStyle(.plain)
                    .onChange(of: settings.apiKey) { catalog.reset() }
            }

            VStack(alignment: .leading, spacing: 6) {
                CapsLabel("Your email in Moxie")
                HStack(spacing: 6) {
                    FieldBox {
                        TextField("you@example.com", text: $settings.userEmail)
                            .textFieldStyle(.plain)
                    }
                    Menu {
                        if users.isEmpty {
                            Button("Load workspace users") { Task { await loadUsers() } }
                        } else {
                            ForEach(users, id: \.self) { user in
                                Button("\(user.displayName) — \(user.user.email ?? "")") {
                                    settings.userEmail = user.user.email ?? ""
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "person.crop.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 36)
                    .disabled(settings.makeAPI() == nil)
                    .help("Pick from workspace users")
                }
                Text("Time is logged for this user.")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
            }

            field("Base URL") {
                TextField("https://pod00.withmoxie.dev/api/public", text: $settings.baseURL)
                    .textFieldStyle(.plain)
                    .onChange(of: settings.baseURL) { catalog.reset() }
            }

            HStack {
                Button {
                    Task { await testConnection() }
                } label: {
                    HStack(spacing: 6) {
                        if isTesting { ProgressView().controlSize(.small) }
                        Text("Test connection")
                    }
                }
                .buttonStyle(ChipButtonStyle())
                .disabled(settings.makeAPI() == nil || isTesting)

                if let status {
                    Text(status)
                        .font(.system(size: 11))
                        .foregroundStyle(statusIsError ? Theme.danger : Theme.running)
                        .lineLimit(2)
                }
            }

            Divider()

            LiveTimerSettingsSection()
            Text("In Moxie open Custom API and choose Enable, then copy the API key and the workspace base URL shown there. The key is stored in your Mac's Keychain.\n\nUnofficial app — not affiliated with or endorsed by Moxie. Provided as is, without warranty; use at your own risk.")
                .font(.system(size: 10))
                .foregroundStyle(Theme.faint)
                .fixedSize(horizontal: false, vertical: true)
        }

    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            CapsLabel(label)
            FieldBox { content() }
        }
    }

    private func loadUsers() async {
        guard let api = settings.makeAPI() else { return }
        do {
            users = try await api.users()
        } catch {
            setStatus(error.localizedDescription, isError: true)
        }
    }

    private func testConnection() async {
        guard let api = settings.makeAPI() else { return }
        isTesting = true
        defer { isTesting = false }
        do {
            let clients = try await api.clients()
            setStatus("Connected · \(clients.count) clients", isError: false)
            await catalog.loadClients(force: true)
            if users.isEmpty { users = (try? await api.users()) ?? [] }
            if settings.userEmail.isEmpty, users.count == 1, let email = users.first?.user.email {
                settings.userEmail = email
            }
        } catch {
            setStatus(error.localizedDescription, isError: true)
        }
    }

    private func setStatus(_ message: String, isError: Bool) {
        status = message
        statusIsError = isError
    }
}


/// Connects to Moxie's MCP server so the widget runs Moxie's own live timer.
struct LiveTimerSettingsSection: View {
    @Environment(MoxieLiveTimer.self) private var live

    var body: some View {
        @Bindable var live = live
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                CapsLabel("Moxie live timer")
                Text("BETA")
                    .font(.system(size: 8.5, weight: .heavy))
                    .foregroundStyle(Theme.navy)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Theme.navy.opacity(0.1)))
            }
            Text(live.isConnected
                 ? "Connected through Moxie MCP. Timers run only on this Mac unless you turn on the option below. Then one also runs as your timer in Moxie, so the web app, your phone and AI assistants see the same clock."
                 : "Sign in with Moxie (opens your browser) for tickets, sent entries and reports. Timers stay on this Mac unless you choose to run them in Moxie too. Needs a Pro or Teams workspace with MCP turned on.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)

            if live.isConnected {
                Toggle("Also run my timer in Moxie", isOn: $live.enabled)
                    .toggleStyle(.switch)
                    .tint(Theme.navy)
                    .controlSize(.small)
                    .font(.system(size: 12))
                HStack(spacing: 8) {
                    Label((live.enabled ? live.lastSync : nil).map { "In sync · \($0.formatted(date: .omitted, time: .shortened))" } ?? "Connected",
                          systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.running)
                    Spacer()
                    Button("Disconnect") { live.disconnect() }
                        .buttonStyle(ChipButtonStyle())
                }
                if live.needsReconnect {
                    Text("Standalone tasks and client reports need one more permission. Reconnect and allow account access (read only).")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(live.isConnecting ? "Waiting for the browser…" : "Reconnect Moxie MCP") {
                        Task { await live.connect() }
                    }
                    .buttonStyle(ChipButtonStyle())
                    .disabled(live.isConnecting)
                }
            } else {
                Button {
                    Task { await live.connect() }
                } label: {
                    HStack(spacing: 6) {
                        if live.isConnecting { ProgressView().controlSize(.small) }
                        Text(live.isConnecting ? "Waiting for the browser…" : "Connect Moxie MCP")
                    }
                }
                .buttonStyle(ChipButtonStyle())
                .disabled(live.isConnecting)
            }

            if let error = live.lastError {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
