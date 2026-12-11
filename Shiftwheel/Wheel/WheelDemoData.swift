/// Static sample pages used by the onboarding demo and the settings preview.
enum WheelDemoData {
    struct Page: Sendable {
        let title: String
        let items: [WheelDisplayItem]
    }

    static let pages: [Page] = [
        Page(title: "Převést", items: [
            WheelDisplayItem("PNG"), WheelDisplayItem("WEBP"), WheelDisplayItem("HEIC"),
            WheelDisplayItem("TIFF"), WheelDisplayItem("AVIF"), WheelDisplayItem("BMP"),
            WheelDisplayItem("PDF"),
        ]),
        Page(title: "Nástroje", items: [
            WheelDisplayItem("ZMENŠIT", symbol: "arrow.down.right.and.arrow.up.left"),
            WheelDisplayItem("METADATA", symbol: "info.circle"),
            WheelDisplayItem("OŘEZ", symbol: "crop"),
            WheelDisplayItem("VELIKOST", symbol: "arrow.up.left.and.arrow.down.right"),
            WheelDisplayItem("POZADÍ", symbol: "wand.and.stars"),
            WheelDisplayItem("ANOTACE", symbol: "pencil.tip"),
            WheelDisplayItem("ZAČERNIT", symbol: "eye.slash"),
        ]),
        Page(title: "Akce", items: [
            WheelDisplayItem("AIRDROP", symbol: "dot.radiowaves.left.and.right", id: FileAction.airDrop.rawValue),
            WheelDisplayItem("PŘIPNOUT", symbol: "pin", id: FileAction.pin.rawValue),
            WheelDisplayItem("KOPÍROVAT", symbol: "doc.on.doc", id: FileAction.copyTo.rawValue),
            WheelDisplayItem("PŘESUNOUT", symbol: "folder", id: FileAction.moveTo.rawValue),
            WheelDisplayItem("CESTA", symbol: "link", id: WheelAction.copyPathID),
            WheelDisplayItem("TERMINÁL", symbol: "terminal", id: FileAction.terminal.rawValue),
        ]),
    ]
}
