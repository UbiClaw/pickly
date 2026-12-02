import AppUpdates
import SwiftUI
import AppKit

extension Notification.Name {
    static let galleryPreview = Notification.Name("Gallery.preview")
    static let galleryShortcuts = Notification.Name("Gallery.shortcuts")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        VideoCompatibility.cleanup()
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        GalleryUpdateController.shared.checkAutomaticallyIfNeeded()
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        GalleryUpdateController.shared.checkAutomaticallyIfNeeded()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct GalleryApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @AppStorage(GalleryPreferences.darkMode) private var darkMode: Bool?
    @StateObject private var store = GalleryStore()
    var body: some Scene {
        Window(AppBrand.name, id: "gallery") {
            GalleryView().environmentObject(store)
                .onChange(of: darkMode, initial: true) { _, dark in
                    NSApp.appearance = ProductAppearance(dark: dark).appKitAppearance
                }
        }
        .defaultSize(width: 1280, height: 840)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
        .defaultLaunchBehavior(.presented)
        .commands {
            GalleryEditCommands()
            ProductCommands(slug: "pickly",
                            settings: { GallerySettingsView.show(for: store) },
                            check: GalleryUpdateController.shared.showAndCheck)
            CommandGroup(replacing: .help) {
                Button("\(AppBrand.name) 단축키") { NotificationCenter.default.post(name: .galleryShortcuts, object: nil) }
                    .keyboardShortcut("/", modifiers: .command)
            }
            CommandGroup(replacing: .newItem) {
                Button("라이브러리 열기…", action: store.chooseLibrary).keyboardShortcut("o")
                Button("Apple 사진 보관함", action: store.choosePhotosSource).keyboardShortcut("p", modifiers: [.command, .shift])
                Button("현재 폴더 열기", action: store.showFiles).keyboardShortcut("o", modifiers: [.command, .shift]).disabled(!store.hasLibrary)
                Button("새로고침", action: store.rescan).keyboardShortcut("r").disabled(!store.hasLibrary)
                Divider()
                Button("CSV 내보내기…", action: store.exportCSV).keyboardShortcut("e", modifiers: [.command, .shift]).disabled(!store.hasLibrary)
            }
            GalleryMediaCommands(store: store)
        }
    }
}
