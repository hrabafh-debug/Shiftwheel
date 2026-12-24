import SwiftUI

/// „Kolečka“: the wheel of each file type, put together freely – which pages it has, what is on them and where.
struct WheelsSettingsPane: View {
    private let model = PreferencesModel.shared

    @State private var category = WheelFileCategory.image
    @State private var pageIndex = 0
    @State private var selectedID: String?
    @State private var dropTarget: Int?
    @State private var defaultPages: [WheelCustomPage] = []
    @State private var groups: [WheelPetalGroup] = []
    @State private var confirmsResetAll = false

    private static let wheelScale: CGFloat = 1

    private var pages: [WheelCustomPage] {
        model.value.wheels.customPages(for: category) ?? defaultPages
    }

    private var page: WheelCustomPage {
        pages.indices.contains(pageIndex) ? pages[pageIndex] : WheelCustomPage(title: "")
    }

    private var selectedIndex: Int? {
        selectedID.flatMap { id in page.petals.firstIndex { $0.id == id } }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                wheel
                    .frame(width: 300)
                    .frame(maxHeight: .infinity)
                Divider()
                VStack(spacing: 0) {
                    petalList
                    Divider()
                    inspector
                }
            }
            Divider()
            footer
        }
        .onAppear(perform: load)
        .onChange(of: category) {
            pageIndex = 0
            selectedID = nil
            load()
        }
        .onChange(of: pageIndex) { selectedID = nil }
        .confirmationDialog("Obnovit všechna kolečka?", isPresented: $confirmsResetAll) {
            Button("Obnovit všechna kolečka", role: .destructive) {
                pageIndex = 0
                selectedID = nil
                model.update { $0.wheels.resetAll() }
                load()
            }
            Button("Zrušit", role: .cancel) {}
        } message: {
            Text("Vlastní rozložení všech typů souborů se smažou.")
        }
    }

    // MARK: Header – file type and pages

    private var header: some View {
        VStack(spacing: 10) {
            HStack {
                Picker("Typ souboru", selection: $category) {
                    ForEach(WheelFileCategory.allCases) { category in
                        Label(category.title, systemImage: category.symbol).tag(category)
                    }
                }
                .fixedSize()
                Spacer()
                Toggle("Skrýt dílky, které zrovna nejdou použít", isOn: model.binding(\.wheels.hidesUnavailable))
                    .toggleStyle(.checkbox)
                    .help("Vypnuté: dílek zůstane na svém místě a jen zešedne.")
            }
            HStack(spacing: 8) {
                Picker("Stránka", selection: $pageIndex) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { index, page in
                        Text(page.title.isEmpty ? "Stránka \(index + 1)" : page.title).tag(index)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Button("Přidat stránku", systemImage: "plus", action: addPage)
                    .labelStyle(.iconOnly)
                    .help("Přidat stránku")
                    .disabled(pages.count >= WheelConfiguration.maxPages)
            }
        }
        .padding(12)
    }

    // MARK: The wheel

    private var wheel: some View {
        VStack(spacing: 12) {
            let items = WheelPetalCatalog.previewItems(page)
            let appearance = model.value.appearance
            let layout = appearance.layout(segmentCount: max(items.count, 1), scale: Self.wheelScale)
            ZStack {
                WheelDiscView(
                    items: items, highlightedIndex: dropTarget ?? selectedIndex,
                    centerText: items.isEmpty ? "Prázdná stránka" : nil,
                    scale: Self.wheelScale, pageID: pageIndex, appearance: appearance,
                    page: PageKind(rawValue: pageIndex) ?? .actions, blursBehindWindow: false
                )
            }
            .contentShape(Circle())
            .gesture(petalGesture(layout: layout))
            .accessibilityLabel("Náhled kolečka")

            Text("Klikni na dílek a vyber, co má dělat. Přetažením na jiný dílek je prohodíš.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(width: 260)
        }
        .padding(12)
    }

    /// A click selects the petal; dragging one onto another swaps them.
    private func petalGesture(layout: WheelLayout) -> some Gesture {
        func index(at point: CGPoint) -> Int? {
            let index = layout.segmentIndex(at: CGVector(dx: point.x - layout.discRadius, dy: point.y - layout.discRadius))
            return index.flatMap { page.petals.indices.contains($0) ? $0 : nil }
        }
        return DragGesture(minimumDistance: 0)
            .onChanged { value in dropTarget = index(at: value.location) }
            .onEnded { value in
                dropTarget = nil
                guard let source = index(at: value.startLocation), let target = index(at: value.location) else { return }
                selectedID = page.petals[source].id
                if source != target { edit { $0.petals.swapAt(source, target) } }
            }
    }

    // MARK: The list of petals

    private var petalList: some View {
        List(selection: $selectedID) {
            ForEach(Array(page.petals.enumerated()), id: \.element.id) { index, petal in
                row(petal, number: index + 1).tag(petal.id)
            }
            .onMove { source, destination in
                edit { $0.petals.move(fromOffsets: source, toOffset: destination) }
            }
        }
        .listStyle(.inset)
        .overlay {
            if page.petals.isEmpty {
                Text("Stránka je prázdná.\nPřidej na ni první dílek.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
        }
        .onDeleteCommand { if let selectedID { remove(selectedID) } }
    }

    private func row(_ petal: WheelPetal, number: Int) -> some View {
        let entry = WheelPetalCatalog.entry(id: petal.id)
        return HStack(spacing: 8) {
            Text("\(number)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 18, alignment: .trailing)
            Image(systemName: entry?.symbol ?? "textformat")
                .frame(width: 20)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(petal.label.isEmpty ? entry?.label ?? petal.id : petal.label).lineLimit(1)
                Text(entry?.hint ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                remove(petal.id)
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help("Odebrat z kolečka")
            .accessibilityLabel("Odebrat \(entry?.label ?? "dílek")")
        }
        .padding(.vertical, 1)
    }

    // MARK: Inspector – the selected petal and the page

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                petalMenu("Přidat dílek", symbol: "plus") { id in
                    edit { $0.petals.append(WheelPetal(id: id)) }
                    selectedID = id
                }
                .disabled(page.petals.count >= WheelCustomPage.maxPetals || pages.isEmpty)
                if let index = selectedIndex {
                    petalMenu("Změnit dílek \(index + 1)", symbol: "arrow.triangle.2.circlepath") { id in
                        edit { $0.petals[index] = WheelPetal(id: id) }
                        selectedID = id
                    }
                }
                Spacer(minLength: 0)
                Text("\(page.petals.count) z \(WheelCustomPage.maxPetals)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            LabeledContent("Popisek dílku") {
                TextField("Popisek dílku", text: labelBinding, prompt: Text(labelPrompt))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .disabled(selectedIndex == nil)
            }
            LabeledContent("Název stránky") {
                HStack(spacing: 4) {
                    TextField("Název stránky", text: titleBinding, prompt: Text("Stránka \(pageIndex + 1)"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                    Button("Posunout stránku doleva", systemImage: "chevron.left") { movePage(by: -1) }
                        .disabled(pageIndex == 0)
                    Button("Posunout stránku doprava", systemImage: "chevron.right") { movePage(by: 1) }
                        .disabled(pageIndex >= pages.count - 1)
                    Button("Smazat stránku", systemImage: "trash", action: removePage)
                        .disabled(pages.count <= 1)
                }
                .labelStyle(.iconOnly)
            }
        }
        .padding(12)
    }

    /// Everything a petal can do. What already is on the page is ticked and cannot be added twice.
    private func petalMenu(_ title: String, symbol: String, pick: @escaping (String) -> Void) -> some View {
        let used = Set(page.petals.map(\.id))
        return Menu {
            ForEach(groups) { group in
                Menu(group.title) {
                    ForEach(group.entries) { entry in
                        Button {
                            pick(entry.id)
                        } label: {
                            let name = "\(entry.label)  \(entry.hint)"
                            if used.contains(entry.id) { Label(name, systemImage: "checkmark") } else { Text(name) }
                        }
                        .disabled(used.contains(entry.id))
                    }
                }
            }
        } label: {
            Label(title, systemImage: symbol)
        }
        .fixedSize()
    }

    private var labelPrompt: String {
        guard let index = selectedIndex else { return "nejdřív vyber dílek" }
        return WheelPetalCatalog.entry(id: page.petals[index].id)?.label ?? ""
    }

    private var labelBinding: Binding<String> {
        Binding(
            get: { selectedIndex.map { page.petals[$0].label } ?? "" },
            set: { text in
                guard let index = selectedIndex, page.petals[index].label != text else { return }
                edit { $0.petals[index].label = text }
            }
        )
    }

    private var titleBinding: Binding<String> {
        Binding(
            get: { page.title },
            set: { text in
                guard page.title != text else { return }
                edit { $0.title = text }
            }
        )
    }

    private var footer: some View {
        HStack {
            Text("Víc typů souborů naráz = výchozí kolečko.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Obnovit výchozí pro \(category.title)") {
                pageIndex = 0
                selectedID = nil
                model.update { $0.wheels.reset(category: category) }
                load()
            }
            .disabled(!model.value.wheels.isCustomized(category: category))
            Button("Obnovit všechna…", role: .destructive) { confirmsResetAll = true }
                .disabled(!model.value.wheels.isCustomized)
        }
        .padding(12)
    }

    // MARK: Editing

    private func load() {
        defaultPages = WheelPetalCatalog.defaultPages(for: category, configuration: model.value.wheels)
        groups = WheelPetalCatalog.groups(for: category)
    }

    private func edit(_ change: (inout WheelCustomPage) -> Void) {
        var updated = pages
        guard updated.indices.contains(pageIndex) else { return }
        change(&updated[pageIndex])
        store(updated)
    }

    private func store(_ updated: [WheelCustomPage]) {
        model.update { $0.wheels.setCustomPages(updated, for: category) }
    }

    private func remove(_ id: String) {
        if selectedID == id { selectedID = nil }
        edit { $0.petals.removeAll { $0.id == id } }
    }

    private func addPage() {
        store(pages + [WheelCustomPage(title: "Stránka \(pages.count + 1)")])
        pageIndex = pages.count - 1
    }

    private func removePage() {
        var updated = pages
        guard updated.count > 1, updated.indices.contains(pageIndex) else { return }
        updated.remove(at: pageIndex)
        pageIndex = min(pageIndex, updated.count - 1)
        selectedID = nil
        store(updated)
    }

    private func movePage(by step: Int) {
        var updated = pages
        let target = pageIndex + step
        guard updated.indices.contains(pageIndex), updated.indices.contains(target) else { return }
        updated.swapAt(pageIndex, target)
        store(updated)
        pageIndex = target
    }
}
