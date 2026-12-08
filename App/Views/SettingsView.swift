import ConverterCore
import SwiftUI

/// The Settings window (Converter › Settings…, or ⌘,).
///
/// `@AppStorage` saves each value as soon as it changes, under the same names
/// `AppSettings.options()` reads, so the next conversion uses it.
struct SettingsView: View {
    private static let defaults = ConversionOptions()

    @AppStorage(SettingsKey.imageQuality) private var imageQuality = defaults.imageQuality
    @AppStorage(SettingsKey.videoCodec) private var videoCodec = defaults.videoCodec
    @AppStorage(SettingsKey.audioBitRate) private var audioBitRate = defaults.audioBitRate
    @AppStorage(SettingsKey.keepMetadata) private var keepMetadata = defaults.keepMetadata
    @AppStorage(SettingsKey.paperSize) private var paperSize = defaults.paperSize
    @AppStorage(SettingsKey.pageResolution) private var pageResolution = defaults.pageResolution
    @AppStorage(SettingsKey.wheelEnabled) private var wheelEnabled = true
    @AppStorage(SettingsKey.wheelKey) private var wheelKey = TriggerKey.shift
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginProblem: String?

    var body: some View {
        Form {
            Section("Convert Wheel") {
                Toggle("Open the wheel while dragging files", isOn: $wheelEnabled)
                Picker("Key to tap", selection: $wheelKey) {
                    ForEach(TriggerKey.allCases) { key in
                        Text(key.name).tag(key)
                    }
                }
                .disabled(!wheelEnabled)
                Text(
                    "Start dragging files in Finder, then tap the key to choose a format. A key already held "
                        + "when the drag starts doesn't count, so ordinary drags work as before."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
                Toggle("Launch Converter at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        loginProblem = LoginItem.set(enabled)
                        launchAtLogin = LoginItem.isEnabled
                    }
                if let loginProblem {
                    Text(loginProblem)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section("Images") {
                LabeledContent("Quality") {
                    HStack {
                        Slider(value: $imageQuality, in: ConversionOptions.imageQualityRange, step: 0.05)
                            .accessibilityValue("\(Int(imageQuality * 100)) percent")
                        Text("\(Int(imageQuality * 100))%")
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                Text("For JPEG, HEIC and AVIF. Lower quality makes smaller files.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Video") {
                Picker("Codec", selection: $videoCodec) {
                    Text("H.264 (plays everywhere)").tag(VideoCodec.h264)
                    Text("HEVC (smaller files)").tag(VideoCodec.hevc)
                }
                Text("Used for MOV and M4V when the video has to be re-encoded.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Audio") {
                Picker("AAC bit rate", selection: $audioBitRate) {
                    ForEach([96_000, 128_000, 192_000, 256_000, 320_000], id: \.self) { rate in
                        Text("\(rate / 1000) kbps").tag(rate)
                    }
                }
            }

            Section("Documents and PDFs") {
                Picker("Paper size", selection: $paperSize) {
                    Text("Automatic (the document's own)").tag(PaperSize.automatic)
                    Text("A4").tag(PaperSize.a4)
                    Text("US Letter").tag(PaperSize.letter)
                }
                Picker("PDF page images", selection: $pageResolution) {
                    Text("72 dpi (small)").tag(72)
                    Text("150 dpi (screen)").tag(150)
                    Text("300 dpi (print)").tag(300)
                    Text("600 dpi (high detail)").tag(600)
                }
            }

            Section("Privacy") {
                Toggle("Keep details such as date, camera and location", isOn: $keepMetadata)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}

#Preview {
    SettingsView()
}
