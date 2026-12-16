import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general
    case wheels
    case appearance
    case quality
    case output
    case actions
    case tools
    case permissions
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "Obecné"
        case .wheels: "Kolečka"
        case .appearance: "Vzhled kolečka"
        case .quality: "Kvalita"
        case .output: "Výstup"
        case .actions: "Akce"
        case .tools: "Nástroje"
        case .permissions: "Oprávnění"
        case .about: "O aplikaci"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .wheels: "circle.circle"
        case .appearance: "paintpalette"
        case .quality: "slider.horizontal.3"
        case .output: "folder"
        case .actions: "bolt"
        case .tools: "wrench.and.screwdriver"
        case .permissions: "hand.raised"
        case .about: "info.circle"
        }
    }
}

struct SettingsView: View {
    @State private var selection: SettingsPane? = .general

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: $selection) { pane in
                Label(pane.title, systemImage: pane.symbol)
                    .tag(pane)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 180, max: 220)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            let pane = selection ?? .general
            detail(for: pane)
                .navigationTitle(pane.title)
        }
        .frame(minWidth: 720, minHeight: 600)
        .onAppear { NSApp.activate() }
    }

    @ViewBuilder
    private func detail(for pane: SettingsPane) -> some View {
        switch pane {
        case .general: GeneralSettingsPane()
        case .wheels: WheelsSettingsPane()
        case .appearance: AppearanceSettingsPane()
        case .quality: QualitySettingsPane()
        case .output: OutputSettingsPane()
        case .actions: ActionsSettingsPane()
        case .tools: ToolsSettingsPane()
        case .permissions: PermissionsSettingsPane()
        case .about: AboutSettingsPane()
        }
    }
}
