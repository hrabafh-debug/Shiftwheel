import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general
    case wheels
    case quality
    case output
    case tools
    case permissions
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "Obecné"
        case .wheels: "Kolečka"
        case .quality: "Kvalita"
        case .output: "Výstup"
        case .tools: "Nástroje"
        case .permissions: "Oprávnění"
        case .about: "O aplikaci"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .wheels: "circle.circle"
        case .quality: "slider.horizontal.3"
        case .output: "folder"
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
        .frame(minWidth: 700, minHeight: 480)
        .onAppear { NSApp.activate() }
    }

    @ViewBuilder
    private func detail(for pane: SettingsPane) -> some View {
        switch pane {
        case .general: GeneralSettingsPane()
        case .wheels:
            ComingSoonPane(symbol: pane.symbol, title: "Přizpůsobení koleček",
                           message: "Zapínání, vypínání a přeuspořádání dílků pro každý typ souboru.")
        case .quality:
            ComingSoonPane(symbol: pane.symbol, title: "Kvalita podle formátu",
                           message: "Kvalita JPEG/WebP/HEIC, kodek a CRF videa, datový tok zvuku.")
        case .output:
            ComingSoonPane(symbol: pane.symbol, title: "Kam ukládat výsledky",
                           message: "Zatím se vše ukládá vedle originálu (foto.png → foto.webp, při kolizi foto 2.webp).")
        case .tools: ToolsSettingsPane()
        case .permissions: PermissionsSettingsPane()
        case .about: AboutSettingsPane()
        }
    }
}
