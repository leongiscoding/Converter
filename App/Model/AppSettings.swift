import ConverterCore
import Foundation

/// The names settings are saved under. The Settings window and the conversions read the same
/// saved values.
enum SettingsKey {
    static let imageQuality = "imageQuality"
    static let videoCodec = "videoCodec"
    static let audioBitRate = "audioBitRate"
    static let keepMetadata = "keepMetadata"
    static let paperSize = "paperSize"
    static let pageResolution = "pageResolution"
    static let wheelEnabled = "wheelEnabled"
    static let wheelKey = "wheelKey"
}

/// Turns the saved settings into the engine's `ConversionOptions`.
enum AppSettings {
    /// The options from `defaults`. A setting never changed falls back to the engine's default.
    static func options(from defaults: UserDefaults = .standard) -> ConversionOptions {
        let base = ConversionOptions()
        return ConversionOptions(
            imageQuality: defaults.object(forKey: SettingsKey.imageQuality) as? Double ?? base.imageQuality,
            videoCodec: defaults.string(forKey: SettingsKey.videoCodec).flatMap(VideoCodec.init) ?? base.videoCodec,
            audioBitRate: defaults.object(forKey: SettingsKey.audioBitRate) as? Int ?? base.audioBitRate,
            keepMetadata: defaults.object(forKey: SettingsKey.keepMetadata) as? Bool ?? base.keepMetadata,
            paperSize: defaults.string(forKey: SettingsKey.paperSize).flatMap(PaperSize.init) ?? base.paperSize,
            pageResolution: defaults.object(forKey: SettingsKey.pageResolution) as? Int ?? base.pageResolution)
    }

    /// The key that opens the convert wheel, or `nil` if the wheel is turned off.
    static func wheelKey(from defaults: UserDefaults = .standard) -> TriggerKey? {
        let enabled = defaults.object(forKey: SettingsKey.wheelEnabled) as? Bool ?? true
        guard enabled else { return nil }
        return defaults.string(forKey: SettingsKey.wheelKey).flatMap(TriggerKey.init) ?? .shift
    }
}
