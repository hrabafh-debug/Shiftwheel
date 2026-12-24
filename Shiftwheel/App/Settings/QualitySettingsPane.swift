import SwiftUI

/// „Kvalita“: per format quality, video encoder, audio bitrates, GIF limits, PDF rendering and the compression presets.
struct QualitySettingsPane: View {
    private let model = PreferencesModel.shared

    var body: some View {
        Form {
            Section("Obrázky") {
                percentRow("JPEG", \.quality.jpegQuality)
                percentRow("HEIC", \.quality.heicQuality)
                percentRow("AVIF", \.quality.avifQuality)
                intRow("WebP", \.quality.webpQuality, range: 1...100, step: 1) { "\($0)" }
            }

            Section {
                intRow("H.264 (MP4, MOV, MKV) – CRF", \.quality.h264CRF, range: QualitySettings.crfRange, step: 1) { "\($0)" }
                intRow("HEVC (MP4) – CRF", \.quality.hevcCRF, range: QualitySettings.crfRange, step: 1) { "\($0)" }
                intRow("WebM (VP9) – CRF", \.quality.vp9CRF, range: QualitySettings.vp9CRFRange, step: 1) { "\($0)" }
                Picker("Rychlost kódování", selection: model.binding(\.quality.videoPreset)) {
                    ForEach(VideoEncoderPreset.allCases) { Text($0.title).tag($0) }
                }
            } header: {
                Text("Video")
            } footer: {
                note("CRF: nižší číslo = lepší obraz a větší soubor. Rychlost se týká H.264 a HEVC.")
            }

            Section("Zvuk") {
                intRow("AAC / M4A (kb/s)", \.quality.audioBitrateKbps, range: QualitySettings.audioKbpsRange, step: 16) { "\($0)" }
                intRow("Opus (kb/s)", \.quality.opusBitrateKbps, range: QualitySettings.opusKbpsRange, step: 8) { "\($0)" }
                intRow("MP3 – VBR třída", \.quality.mp3VBRQuality, range: 0...9, step: 1) { "V\($0)" }
            }

            Section {
                intRow("Snímků za sekundu", \.quality.gifFPS, range: QualitySettings.gifFPSRange, step: 1) { "\($0)" }
                intRow("Největší šířka (px)", \.quality.gifMaxWidth, range: QualitySettings.gifWidthRange, step: 20) { "\($0)" }
                intRow("Nejdelší záznam (s)", \.quality.gifMaxSeconds, range: QualitySettings.gifSecondsRange, step: 5) { "\($0)" }
            } header: {
                Text("GIF z videa")
            } footer: {
                note("Delší video se ořízne, aby GIF nezabral celý disk.")
            }

            Section {
                Picker("Velikost stránky", selection: model.binding(\.quality.pdfPage)) {
                    ForEach(PDFPageStyle.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Zachovat průhledné pozadí", isOn: model.binding(\.quality.pdfKeepsTransparency))
            } header: {
                Text("Obrázky → PDF")
            } footer: {
                note("Platí i pro JEDNO PDF. Průhledné místo se v prohlížečích PDF ukáže jako bílý papír, ale při vložení jinam zůstane průhledné.")
            }

            Section {
                intRow("Rozlišení stránek (dpi)", \.quality.pdfRenderDPI, range: QualitySettings.dpiRange, step: 12) { "\($0)" }
            } header: {
                Text("PDF → obrázky")
            } footer: {
                note("Delší strana obrázku je nejvýš 8192 px, takže velké stránky se při vysokém dpi zmenší.")
            }

            Section {
                ForEach(CompressPreset.allCases, id: \.self) { preset in
                    DisclosureGroup(preset.label) {
                        presetRows(preset)
                    }
                }
            } header: {
                Text("Komprimovat – předvolby")
            } footer: {
                note("Hodnoty tří úrovní z nabídky KOMPRESE na stránce Nástroje. PDF má pevné úrovně.")
            }

            Section {
                HStack {
                    Spacer()
                    Button("Obnovit výchozí kvalitu") {
                        model.update { $0.quality = QualitySettings() }
                    }
                    .disabled(model.value.quality == QualitySettings())
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Rows

    @ViewBuilder
    private func presetRows(_ preset: CompressPreset) -> some View {
        percentRow("JPEG", path(preset, \.jpegQuality))
        percentRow("HEIC", path(preset, \.heicQuality))
        percentRow("AVIF", path(preset, \.avifQuality))
        intRow("WebP", path(preset, \.webpQuality), range: 1...100, step: 1) { "\($0)" }
        intRow("Video – CRF", path(preset, \.videoCRF), range: 14...45, step: 1) { "\($0)" }
        intRow("Zvuk (kb/s)", path(preset, \.audioKbps), range: 32...320, step: 8) { "\($0)" }
    }

    /// Key path to one value of one compression level.
    private func path<T>(
        _ preset: CompressPreset, _ field: WritableKeyPath<CompressionPresetValues, T>
    ) -> WritableKeyPath<Preferences, T> {
        let compression: WritableKeyPath<Preferences, CompressionSettings> = \.quality.compression
        let level: WritableKeyPath<CompressionSettings, CompressionPresetValues> = \.[preset]
        let levelPath: WritableKeyPath<Preferences, CompressionPresetValues> = compression.appending(path: level)
        return levelPath.appending(path: field)
    }

    private func percentRow(_ title: String, _ keyPath: WritableKeyPath<Preferences, Double>) -> some View {
        let binding = model.binding(keyPath)
        return LabeledContent(title) {
            HStack {
                Slider(value: binding, in: QualitySettings.imageQualityRange, step: 0.01)
                    .frame(maxWidth: 220)
                Text("\(Int((binding.wrappedValue * 100).rounded())) %")
                    .monospacedDigit()
                    .frame(width: 56, alignment: .trailing)
            }
        }
    }

    private func intRow(
        _ title: String, _ keyPath: WritableKeyPath<Preferences, Int>, range: ClosedRange<Int>, step: Int,
        format: @escaping (Int) -> String
    ) -> some View {
        let binding = model.doubleBinding(keyPath)
        return LabeledContent(title) {
            HStack {
                Slider(value: binding, in: Double(range.lowerBound)...Double(range.upperBound), step: Double(step))
                    .frame(maxWidth: 220)
                Text(format(Int(binding.wrappedValue.rounded())))
                    .monospacedDigit()
                    .frame(width: 56, alignment: .trailing)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }
}
