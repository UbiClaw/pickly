import SwiftUI

enum AppBrand {
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Pickly"
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
}

enum GalleryPreferences {
    static let resolutions = [144, 240, 360, 480, 720, 1080]
    static let photosPixels = "Gallery.settings.photosPixels"
    static let folderPixels = "Gallery.settings.folderPixels"
    static let photosNetwork = "Gallery.settings.photosNetwork"
    static let showInspector = "Gallery.settings.showInspector"
    static let defaultCardSize = 230.0
    // Reuse the saved photo-list choice for the application appearance.
    static let darkMode = "Gallery.settings.darkSheet"
    static let cardSize = "Gallery.settings.cardSize"
    static let videoSkipSecondsKey = "Gallery.settings.videoSkipSeconds"
    static let videoVolumeKey = "Gallery.settings.videoVolume"
    static let videoMutedKey = "Gallery.settings.videoMuted"
    static let defaultVideoSkipSeconds = 5
    static let videoSkipRange = 1...3600

    static func validVideoSkipSeconds(_ value: Int) -> Int {
        videoSkipRange.contains(value) ? value : defaultVideoSkipSeconds
    }
    static func videoSkipSeconds(in defaults: UserDefaults) -> Int {
        validVideoSkipSeconds(defaults.integer(forKey: videoSkipSecondsKey))
    }
    static let defaultPixels = 360

    static func pixels(_ value: Int) -> Int {
        resolutions.contains(value) ? value : defaultPixels
    }
}

enum GalleryTheme {
    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    static let canvas = adaptive(light: 0xF6F5EE, dark: 0x101312)
    static let panel = adaptive(light: 0xF6F5EE, dark: 0x181C1A)
    static let mount = adaptive(light: 0xFFFFFF, dark: 0x232825)
    static let ink = adaptive(light: 0x1D2A23, dark: 0xEFF1EF)
    static let accent = adaptive(light: 0x2B593F, dark: 0xA8C8AF)
    static let onAccent = adaptive(light: 0xFFFFFF, dark: 0x17201A)
}
