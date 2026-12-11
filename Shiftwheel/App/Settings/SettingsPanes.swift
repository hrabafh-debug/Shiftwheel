import SwiftUI

struct GeneralSettingsPane: View {
    @AppStorage(SettingsKey.soundsEnabled.rawValue) private var soundsEnabled = true
    @AppStorage(SettingsKey.hapticsEnabled.rawValue) private var hapticsEnabled = true
    @AppStorage(SettingsKey.wheelScale.rawValue) private var wheelScale = 1.0
    @AppStorage(SettingsKey.openingPage.rawValue) private var openingPage = OpeningPage.convert
    @AppStorage(SettingsKey.keepWheelOnShiftRelease.rawValue) private var keepWheelOnShiftRelease = true

    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var launchError: String?

    var body: some View {
        Form {
            Section("Spuštění") {
                Toggle("Spouštět po přihlášení", isOn: Binding(
                    get: { launchAtLogin },
                    set: { setLaunchAtLogin($0) }
                ))
                if let launchError {
                    Text(launchError)
                        .font(.caption)
                        .foregroundStyle(.red)
                } else if let hint = LaunchAtLogin.hint {
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Kolečko") {
                Picker("Shift otevře", selection: $openingPage) {
                    ForEach(OpeningPage.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Po puštění Shiftu nechat kolečko otevřené", isOn: $keepWheelOnShiftRelease)
                LabeledContent("Velikost") {
                    HStack {
                        Slider(value: $wheelScale, in: AppSettings.wheelScaleRange, step: 0.05)
                            .frame(maxWidth: 220)
                        Text("\(Int((wheelScale * 100).rounded())) %")
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                }
                HStack {
                    Spacer()
                    WheelDiscView(
                        items: WheelDemoData.pages[0].items,
                        highlightedIndex: 1,
                        centerText: "2,4 MB",
                        scale: wheelScale * 0.62
                    )
                    .padding(.vertical, 8)
                    Spacer()
                }
                .animation(.spring(duration: 0.25), value: wheelScale)
            }

            Section("Zpětná vazba") {
                Toggle("Zvuk po dokončení", isOn: $soundsEnabled)
                Toggle("Haptika trackpadu", isOn: $hapticsEnabled)
            }
        }
        .formStyle(.grouped)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.setEnabled(enabled)
            launchError = nil
        } catch {
            Log.app.error("Launch at login change failed: \(error.localizedDescription, privacy: .public)")
            launchError = "Nepodařilo se změnit spouštění po přihlášení. Zkus to znovu z aplikace v /Applications."
        }
        launchAtLogin = LaunchAtLogin.isEnabled
    }
}

struct ToolsSettingsPane: View {
    @Environment(ToolLocatorModel.self) private var tools

    var body: some View {
        Form {
            Section {
                ForEach(ExternalTool.allCases) { tool in
                    LabeledContent {
                        if let url = tools.url(for: tool) {
                            Label(url.path(percentEncoded: false), systemImage: "checkmark.circle.fill")
                                .labelStyle(StatusLabelStyle(color: .green))
                        } else {
                            Label("Chybí – \(tool.brewInstallCommand)", systemImage: "xmark.circle")
                                .labelStyle(StatusLabelStyle(color: tool.isRequired ? .orange : .secondary))
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tool.executableName).font(.body.monospaced())
                            Text(tool.purpose).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                HStack {
                    Text("Hledám v /opt/homebrew/bin, /usr/local/bin, /usr/bin a v Aplikacích (LibreOffice). Nic se neinstaluje bez tvého souhlasu.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Zkontrolovat znovu") { tools.refresh() }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct StatusLabelStyle: LabelStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.title
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            configuration.icon.foregroundStyle(color)
        }
    }
}

struct PermissionsSettingsPane: View {
    @Environment(AccessibilityPermission.self) private var permission
    @Environment(NotificationPermission.self) private var notifications

    var body: some View {
        Form {
            Section {
                LabeledContent("Zpřístupnění") {
                    if permission.isTrusted {
                        Label("Povoleno", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button("Povolit…") { permission.requestAccess() }
                    }
                }
            } footer: {
                Text("Potřebné pro zachycení kláves Shift, Q, E a Esc během tažení souboru v jiné aplikaci. Shiftwheel nic nenahrává ani neodesílá.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Oznámení") {
                    HStack {
                        switch notifications.state {
                        case .authorized:
                            Label("Povoleno", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Button("Zkušební oznámení") { Task { await notifications.sendTest() } }
                        case .notDetermined:
                            Button("Povolit…") { Task { await notifications.requestIfNeeded() } }
                        case .denied:
                            Label(notifications.state.summary, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Button("Otevřít Nastavení systému") { notifications.openSystemSettings() }
                        case .unknown:
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            } footer: {
                Text("Oznámení po dokončení úlohy s tlačítkem „Zobrazit ve Finderu“. Bez povolení ti zbývá okno s průběhem u kurzoru, které se ukáže vždy.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task {
            while !Task.isCancelled {
                await notifications.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

struct AboutSettingsPane: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Verze \(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("Shiftwheel")
                .font(.title.bold())
            Text(version)
                .foregroundStyle(.secondary)
            Text("Převod a úpravy souborů jedním gestem.\nVše běží lokálně – žádné účty, žádná analytika.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ComingSoonPane: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(message)
        }
    }
}
