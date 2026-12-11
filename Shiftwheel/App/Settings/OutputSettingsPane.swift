import AppKit
import SwiftUI

/// „Výstup“: where results are saved, how they are named, and what happens when a batch is done.
struct OutputSettingsPane: View {
    private let model = PreferencesModel.shared

    private var output: OutputSettings { model.value.output }

    var body: some View {
        Form {
            Section {
                Picker("Ukládat", selection: model.binding(\.output.mode)) {
                    ForEach(OutputMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.radioGroup)

                if output.mode == .fixedFolder {
                    LabeledContent("Složka") {
                        HStack {
                            Text(folderTitle)
                                .foregroundStyle(folderIsUsable ? Color.primary : Color.orange)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Button("Vybrat…", action: chooseFolder)
                        }
                    }
                    if !folderIsUsable {
                        note(output.fixedFolderPath.isEmpty
                            ? "Zatím není vybraná žádná složka – výsledky půjdou vedle originálu."
                            : "Tahle složka neexistuje nebo do ní nejde ukládat – výsledky půjdou vedle originálu.")
                    }
                }
            } header: {
                Text("Kam ukládat")
            } footer: {
                note(modeNote)
            }

            Section {
                LabeledContent("Přípona názvu") {
                    TextField("", text: model.binding(\.output.suffix), prompt: Text("žádná, např. _web"))
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 200)
                }
                Picker("Když název už existuje", selection: model.binding(\.output.collisionStyle)) {
                    ForEach(CollisionStyle.allCases) { Text($0.title).tag($0) }
                }
                LabeledContent("Ukázka") {
                    Text(examples)
                        .font(.body.monospaced())
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Pojmenování")
            } footer: {
                note("Přípona se přidá k převodům (foto.png → foto_web.webp). Nástroje už název popisují samy (foto komprimováno.jpg). Originál se nikdy nepřepíše.")
            }

            Section("Po dokončení") {
                Toggle("Ukázat výsledek ve Finderu", isOn: model.binding(\.output.revealInFinder))
            }

            Section {
                Stepper(
                    "Souběžné úlohy: \(output.maxParallelJobs)",
                    value: model.binding(\.output.maxParallelJobs), in: OutputSettings.parallelJobsRange
                )
            } header: {
                Text("Zpracování")
            } footer: {
                note("Kolik souborů se zpracovává najednou. Víc úloh = rychlejší dávka, ale větší zátěž procesoru a disku.")
            }

            Section {
                HStack {
                    Spacer()
                    Button("Obnovit výchozí výstup") {
                        model.update { $0.output = OutputSettings() }
                    }
                    .disabled(output == OutputSettings())
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Helpers

    private var modeNote: String {
        switch output.mode {
        case .nextToOriginal: "Výsledek vznikne ve stejné složce jako originál (foto.png → foto.webp). Do složky jen pro čtení se zeptám."
        case .fixedFolder: "Všechny výsledky půjdou do jedné složky."
        case .ask: "Před každou dávkou se zeptám na složku (jednou pro všechny soubory najednou)."
        }
    }

    private var folderIsUsable: Bool {
        output.fixedFolder.map(OutputFolderResolver.isWritableFolder) ?? false
    }

    private var folderTitle: String {
        output.fixedFolder.map { FileManager.default.displayName(atPath: $0.path(percentEncoded: false)) } ?? "Nevybráno"
    }

    private var examples: String {
        let suffix = output.suffix
        let first = OutputNamer.candidateName(stem: "foto", extension: "webp", attempt: 1, suffix: suffix, collision: output.collisionStyle)
        let second = OutputNamer.candidateName(stem: "foto", extension: "webp", attempt: 2, suffix: suffix, collision: output.collisionStyle)
        return "\(first)  →  \(second)"
    }

    private func chooseFolder() {
        guard let folder = FolderPicker.choose(prompt: "Ukládat sem", message: "Vyber složku pro výsledky.") else { return }
        model.update { $0.output.fixedFolderPath = folder.standardizedFileURL.path(percentEncoded: false) }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }
}

/// „Akce“: favourite destination folders and the terminal the „Terminál“ petal opens.
struct ActionsSettingsPane: View {
    private let model = PreferencesModel.shared

    @State private var installed = TerminalAction.installedChoices

    private var favorites: [String] { model.value.actions.favoriteFolders }

    var body: some View {
        Form {
            Section {
                if favorites.isEmpty {
                    Text("Žádné oblíbené složky.")
                        .foregroundStyle(.secondary)
                }
                ForEach(favorites, id: \.self) { path in
                    HStack {
                        Image(systemName: "star.fill").foregroundStyle(Theme.accent)
                        VStack(alignment: .leading) {
                            Text(FileManager.default.displayName(atPath: path))
                            Text(path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Button {
                            remove(path)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Odebrat \(FileManager.default.displayName(atPath: path))")
                    }
                }
                .onMove { source, destination in
                    model.update { $0.actions.favoriteFolders.move(fromOffsets: source, toOffset: destination) }
                }
                HStack {
                    Button("Přidat složku…", action: addFolder)
                        .disabled(favorites.count >= ActionSettings.maxFavorites)
                    Spacer()
                }
            } header: {
                Text("Oblíbené složky")
            } footer: {
                note("Ukážou se jako první v nabídce po puštění na KOPÍROVAT a PŘESUNOUT. Pořadí změníš přetažením.")
            }

            Section {
                Picker("Otevřít v", selection: model.binding(\.actions.terminal)) {
                    ForEach(TerminalChoice.allCases) { choice in
                        Text(installed.contains(choice) ? choice.title : "\(choice.title) (není nainstalovaný)").tag(choice)
                    }
                }
                if !installed.contains(model.value.actions.terminal) {
                    note("Vybraný terminál tu není – otevře se Terminál.")
                }
            } header: {
                Text("Terminál")
            } footer: {
                HStack {
                    note("Nabízí se Terminál, iTerm a Ghostty.")
                    Spacer()
                    Button("Zkontrolovat znovu") { installed = TerminalAction.installedChoices }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { installed = TerminalAction.installedChoices }
    }

    private func addFolder() {
        guard let folder = FolderPicker.choose(prompt: "Přidat", message: "Vyber složku, kterou chceš mít po ruce.") else { return }
        let path = RecentDestinations.normalizedPath(folder)
        model.update { preferences in
            guard !preferences.actions.favoriteFolders.contains(path) else { return }
            preferences.actions.favoriteFolders.append(path)
        }
    }

    private func remove(_ path: String) {
        model.update { $0.actions.favoriteFolders.removeAll { $0 == path } }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }
}
