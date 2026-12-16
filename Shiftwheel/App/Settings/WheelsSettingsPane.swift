import SwiftUI

/// „Kolečka“: for each file type and page, which petals the wheel shows and in what order.
struct WheelsSettingsPane: View {
    private let model = PreferencesModel.shared

    @State private var category = WheelFileCategory.image
    @State private var page = PageKind.convert
    @State private var entries: [WheelConfigEntry] = []
    @AppStorage(SettingsKey.wheelScale.rawValue) private var wheelScale = 1.0

    private var slots: [WheelSlot] {
        model.value.wheels.merged(defaultIDs: entries.map(\.id), category: category, page: page)
    }

    private var entriesByID: [String: WheelConfigEntry] {
        Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            list
            Divider()
            footer
        }
        .onAppear(perform: reloadEntries)
        .onChange(of: category) { reloadEntries() }
        .onChange(of: page) { reloadEntries() }
    }

    // MARK: Parts

    private var header: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Typ souboru", selection: $category) {
                    ForEach(WheelFileCategory.allCases) { category in
                        Label(category.title, systemImage: category.symbol).tag(category)
                    }
                }
                Picker("Stránka", selection: $page) {
                    ForEach(PageKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text("Přetažením změníš pořadí, přepínačem dílek skryješ. Kolečko ukáže nejvýš 8 dílků, zbytek je pod „DALŠÍ…“.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            preview
                .frame(width: 190, height: 190)
        }
        .padding(16)
    }

    @ViewBuilder
    private var preview: some View {
        let items = WheelConfigurationCatalog.previewItems(entries: entries, slots: slots)
        if items.isEmpty {
            Text("Žádné dílky – tuhle stránku kolečko vynechá.")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        } else {
            WheelDiscView(
                items: items, highlightedIndex: nil, centerText: page.title,
                scale: min(wheelScale, 1) * 0.6, pageID: page.rawValue * 100 + (WheelFileCategory.allCases.firstIndex(of: category) ?? 0),
                appearance: model.value.appearance, page: page, blursBehindWindow: false
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(true)
        }
    }

    private var list: some View {
        List {
            ForEach(slots) { slot in
                if let entry = entriesByID[slot.id] {
                    row(entry: entry, slot: slot)
                }
            }
            .onMove { source, destination in
                var moved = slots
                moved.move(fromOffsets: source, toOffset: destination)
                store(moved)
            }
        }
        .listStyle(.inset)
        .frame(minHeight: 180)
    }

    private func row(entry: WheelConfigEntry, slot: WheelSlot) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Image(systemName: entry.symbol ?? "textformat")
                .frame(width: 20)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.label).font(.body.weight(.medium))
                Text(entry.hint).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Zobrazit \(entry.label)", isOn: Binding(
                get: { !slot.hidden },
                set: { setHidden(!$0, id: slot.id) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
        }
        .opacity(slot.hidden ? 0.5 : 1)
        .padding(.vertical, 2)
    }

    private var footer: some View {
        HStack {
            Button("Obnovit tuhle stránku") {
                model.update { $0.wheels.reset(category: category, page: page) }
            }
            .disabled(!model.value.wheels.isCustomized(category: category, page: page))
            Button("Obnovit celý typ") {
                model.update { $0.wheels.reset(category: category) }
            }
            Spacer()
            Button("Obnovit všechna kolečka", role: .destructive) {
                model.update { $0.wheels.resetAll() }
            }
            .disabled(!model.value.wheels.isCustomized)
        }
        .padding(12)
    }

    // MARK: Editing

    private func reloadEntries() {
        entries = WheelConfigurationCatalog.entries(category: category, page: page)
    }

    private func setHidden(_ hidden: Bool, id: String) {
        var updated = slots
        guard let index = updated.firstIndex(where: { $0.id == id }) else { return }
        updated[index].hidden = hidden
        store(updated)
    }

    private func store(_ updated: [WheelSlot]) {
        let defaults = entries.map(\.id)
        model.update { $0.wheels.setSlots(updated, category: category, page: page, defaultIDs: defaults) }
    }
}
