import AppKit
import SwiftUI

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, devices, apps, shortcuts, statistics, hearing, updates, about

    /// The sidebar's groups: how FreeAudio behaves, what it has seen, and FreeAudio itself.
    static let groups: [[SettingsPage]] = [[.general, .devices, .apps, .shortcuts], [.statistics, .hearing], [.updates, .about]]

    var id: Self { self }
    var title: String { L("settings.page.\(rawValue)") }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .devices: "hifispeaker.2"
        case .apps: "square.grid.2x2"
        case .shortcuts: "command"
        case .statistics: "chart.bar"
        case .hearing: "ear"
        case .updates: "arrow.down.circle"
        case .about: "info.circle"
        }
    }
}

/// Which page the Settings window shows; also set from outside, e.g. by a hearing alert.
@MainActor
@Observable
final class SettingsNavigation {
    var page: SettingsPage {
        didSet { UserDefaults.standard.set(page.rawValue, forKey: "settings.page") }
    }

    init() {
        page = UserDefaults.standard.string(forKey: "settings.page").flatMap(SettingsPage.init(rawValue:)) ?? .general
    }
}

/// The Settings window, managed directly: SwiftUI's Settings scene doesn't reliably open, or come to the front,
/// from a menu bar app.
@MainActor
final class SettingsWindow {
    static let shared = SettingsWindow()

    struct Models {
        let audio: AudioController
        let language: LanguageSettings
        let updater: Updater
        let shortcuts: Shortcuts
    }

    /// What the window shows; handed over once at launch.
    var models: Models?
    private var window: NSWindow?
    private var closing: NSObjectProtocol?
    private let navigation = SettingsNavigation()

    func show(page: SettingsPage? = nil) {
        guard let models else { return }
        if let page { navigation.page = page }
        let window = self.window ?? makeWindow(models)
        self.window = window
        if !window.isVisible { window.center() }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // Visible even when macOS doesn't hand FreeAudio the focus.
        window.orderFrontRegardless()
    }

    private func makeWindow(_ models: Models) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true
        )
        window.isReleasedWhenClosed = false
        // As the window's own view it also provides the title and the toolbar, which NSHostingController doesn't.
        let content = NSHostingView(rootView: SettingsRoot(models: models, navigation: navigation))
        content.sizingOptions = []
        window.contentView = content
        window.contentMinSize = NSSize(width: 680, height: 460)
        window.setFrameAutosaveName("FreeAudio.settings")
        // A closed window is let go, so its live pages don't keep redrawing behind the scenes.
        closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.closed() }
        }
        return window
    }

    private func closed() {
        window = nil
        if let closing { NotificationCenter.default.removeObserver(closing) }
        closing = nil
        AppCatalog.forget()
    }
}

struct SettingsRoot: View {
    let models: SettingsWindow.Models
    @Bindable var navigation: SettingsNavigation
    @FocusState private var sidebarFocused: Bool

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { navigation.page }, set: { if let page = $0 { navigation.page = page } })) {
                ForEach(SettingsPage.groups, id: \.self) { group in
                    Section {
                        ForEach(group) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 240)
            .focused($sidebarFocused)
        } detail: {
            Group {
                switch navigation.page {
                case .general: GeneralPage()
                case .devices: DevicesPage()
                case .apps: AppsPage()
                case .shortcuts: ShortcutsPage()
                case .statistics: StatisticsPage()
                case .hearing: HearingPage()
                case .updates: UpdatesPage()
                case .about: AboutPage()
                }
            }
            .formStyle(.grouped)
            .navigationTitle(navigation.page.title)
        }
        // The sidebar has the keyboard, as in System Settings, rather than whatever text field comes first.
        .defaultFocus($sidebarFocused, true)
        .environment(models.audio)
        .environment(models.audio.usage)
        .environment(models.audio.hearing)
        .environment(models.language)
        .environment(models.updater)
        .environment(models.shortcuts)
        .environment(\.locale, models.language.language.locale)
        // Rebuilds every string when the language changes.
        .id(models.language.language)
    }
}
