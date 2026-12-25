import ServiceManagement
import SwiftUI

struct GeneralPage: View {
    @Environment(AudioController.self) private var audio
    @Environment(LanguageSettings.self) private var language
    @State private var launchAtLogin = false
    @State private var loginMessage: String?

    var body: some View {
        let needsLogin = audio.state.remembersSound && !launchAtLogin
        Form {
            Section(L("settings.startup")) {
                // A closure rather than the method itself: the Swift 6.3 compiler in Xcode 26.6 crashes turning
                // a method into the setter SwiftUI takes.
                Toggle(isOn: Binding(get: { launchAtLogin }, set: { setLaunchAtLogin($0) })) {
                    Text(L("settings.launch_at_login"))
                    Text(loginMessage ?? L("settings.launch_at_login_hint"))
                        .foregroundStyle(loginMessage == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                }
                Toggle(isOn: Binding(get: { audio.state.remembersSound }, set: { audio.setRemembersSound($0) })) {
                    Text(L("settings.remember_sound"))
                    Text(L(needsLogin ? "settings.remember_sound_needs_login" : "settings.remember_sound_hint"))
                        .foregroundStyle(needsLogin ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                }
            }

            Section {
                Picker(L("language.title"), selection: Bindable(language).language) {
                    ForEach(AppLanguage.allCases) { Text($0.displayName).tag($0) }
                }
            }

            Section(L("settings.live")) {
                Toggle(isOn: Binding(get: { audio.state.showsSpectrum }, set: { audio.setShowsSpectrum($0) })) {
                    Text(L("settings.spectrum"))
                    Text(L("settings.spectrum_hint"))
                }
                LabeledContent {
                    Button(L("settings.visualizer_open")) { VisualizerWindow.shared.show() }
                } label: {
                    Text(L("settings.visualizer"))
                    Text(L("settings.visualizer_hint"))
                }
            }

            Section(L("settings.permission")) {
                LabeledContent {
                    PermissionStatus(permission: audio.permission)
                } label: {
                    Text(L("settings.audio_capture"))
                    Text(L("settings.permission_hint"))
                }
                if let guidance = permissionGuidance {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(guidance).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            if audio.permission == .notDetermined || audio.permission == .unknown {
                                Button(L("permission.request")) { audio.requestPermission() }
                                    .buttonStyle(.borderedProminent)
                            }
                            Button(L("permission.open_settings")) { audio.openPrivacySettings() }
                        }
                    }
                }
            }

            Section {
                LabeledContent {
                    Button(L("action.rescan")) { audio.rescan() }
                } label: {
                    Text(L("settings.rescan"))
                    Text(L("settings.rescan_hint"))
                }
                LabeledContent {
                    Button(L("settings.logs_open")) { openLogs() }
                        .disabled(Log.folder == nil)
                } label: {
                    Text(L("settings.logs"))
                    Text(L("settings.logs_hint"))
                }
            }
        }
        .onAppear(perform: refreshLoginState)
    }

    private var permissionGuidance: String? {
        switch audio.permission {
        case .authorized: nil
        case .denied: L("permission.denied")
        case .notDetermined, .unknown: L("permission.request_hint")
        }
    }

    private func openLogs() {
        guard let folder = Log.folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginMessage = nil
        } catch {
            loginMessage = error.localizedDescription
        }
        refreshLoginState()
    }

    private func refreshLoginState() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled || status == .requiresApproval
        if status == .requiresApproval { loginMessage = L("settings.login_needs_approval") }
    }
}

struct DevicesPage: View {
    @Environment(AudioController.self) private var audio

    var body: some View {
        Form {
            Section(L("settings.switching")) {
                Toggle(isOn: Binding(get: { audio.state.locksDevices }, set: { audio.setLocksDevices($0) })) {
                    Text(L("settings.lock_devices"))
                    Text(L("settings.lock_devices_hint"))
                }
                Toggle(isOn: Binding(get: { audio.state.inputFollowsOutput }, set: { audio.setInputFollowsOutput($0) })) {
                    Text(L("settings.input_follows_output"))
                    Text(L("settings.input_follows_output_hint"))
                }
            }

            Section(L("settings.new_devices")) {
                Toggle(isOn: Binding(get: { audio.state.newDevicesSilent }, set: { audio.setNewDevicesSilent($0) })) {
                    Text(L("settings.new_devices_silent"))
                    Text(L("settings.new_devices_silent_hint"))
                }
            }

            Section {
                if savedDevices.isEmpty {
                    Text(L("settings.no_saved_devices")).foregroundStyle(.secondary)
                }
                ForEach(savedDevices, id: \.self) { uid in
                    LabeledContent {
                        Button(L("action.reset")) { audio.resetDeviceSettings(uid: uid) }
                    } label: {
                        Label {
                            Text(audio.deviceName(uid: uid))
                            Text(summary(uid))
                        } icon: {
                            Image(systemName: audio.outputDevices.first { $0.uid == uid }?.symbol ?? "hifispeaker")
                        }
                    }
                }
            } header: {
                Text(L("settings.saved_devices"))
            } footer: {
                Text(L("settings.saved_devices_hint")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var savedDevices: [String] {
        audio.state.devices.keys.sorted { audio.deviceName(uid: $0).localizedStandardCompare(audio.deviceName(uid: $1)) == .orderedAscending }
    }

    private func summary(_ uid: String) -> String {
        let settings = audio.deviceSettings(for: uid)
        return [levelSummary(volume: settings.volume, muted: settings.muted), settings.summary].compactMap(\.self).joined(separator: " · ")
    }
}

struct AppsPage: View {
    @Environment(AudioController.self) private var audio
    @State private var path: [String] = []

    var body: some View {
        let apps = audio.knownApps
        let shown = apps.filter { !audio.isHidden($0.id) }, hidden = apps.filter { audio.isHidden($0.id) }
        NavigationStack(path: $path) {
            Form {
                Section {
                    Toggle(isOn: Binding(get: { audio.state.perAppEnabled }, set: { audio.setPerAppEnabled($0) })) {
                        Text(L("settings.per_app"))
                        Text(L("settings.per_app_hint"))
                    }
                }

                Section {
                    if shown.isEmpty { Text(L("settings.no_apps")).foregroundStyle(.secondary) }
                    ForEach(shown) { AppLink(app: $0) }
                } footer: {
                    Text(L("settings.apps_hint")).font(.caption).foregroundStyle(.secondary)
                }

                Section {
                    if hidden.isEmpty { Text(L("settings.no_hidden_apps")).foregroundStyle(.secondary) }
                    ForEach(hidden) { AppLink(app: $0) }
                } header: {
                    Text(L("settings.hidden_apps"))
                } footer: {
                    Text(L("settings.hidden_apps_hint")).font(.caption).foregroundStyle(.secondary)
                }

                if !audio.state.apps.isEmpty {
                    Section {
                        Button(L("settings.reset_all_apps"), role: .destructive) { audio.resetAllAppSettings() }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationDestination(for: String.self) { id in
                AppSettingsPage(id: id)
            }
        }
    }
}

/// An app in Settings' list, opening its settings.
private struct AppLink: View {
    @Environment(AudioController.self) private var audio
    let app: AudioApp

    var body: some View {
        let settings = audio.settings(for: app)
        NavigationLink(value: app.id) {
            HStack(spacing: 10) {
                AppIcon(icon: app.icon)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name)
                    Text(detail(settings)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }

    private func detail(_ settings: AppAudioSettings) -> String {
        let state = L(app.isPlaying ? "app.playing" : app.processes.isEmpty ? "app.not_running" : "app.not_playing")
        let level = levelSummary(volume: settings.volume, muted: settings.muted)
        return [state, level, settings.summary(deviceName: audio.deviceName(uid:))].compactMap(\.self).joined(separator: " · ")
    }
}

/// One app's settings, pushed from the list.
private struct AppSettingsPage: View {
    @Environment(AudioController.self) private var audio
    let id: String

    var body: some View {
        if let app = audio.knownApp(id) {
            Form { AppSections(app: app) }
                .formStyle(.grouped)
                .navigationTitle(app.name)
                .toolbar {
                    Button(L("action.reset")) { audio.resetSettings(forApp: id) }
                        .help(L("app.reset"))
                        .disabled(audio.state.apps[id] == nil)
                }
        }
    }
}

struct UpdatesPage: View {
    @Environment(Updater.self) private var updater
    @Environment(LanguageSettings.self) private var language

    var body: some View {
        Form {
            Section {
                LabeledContent(L("update.current")) {
                    Text("\(updater.build.label) · \(updater.build.kind)").monospacedDigit().textSelection(.enabled)
                }
                HStack(spacing: 8) {
                    status
                    Spacer(minLength: 8)
                    if updater.available != nil, !updater.isBusy {
                        Button(L("update.view_changes")) { updater.openReleasePage() }
                        Button(L("update.install")) { updater.install() }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button(L("update.check_now")) { updater.check() }
                            .disabled(updater.isBusy || updater.unavailableReason != nil)
                    }
                }
            } footer: {
                if let last = updater.preferences.lastCheck, updater.unavailableReason == nil {
                    Text(LF("update.last_checked", last.formatted(.dateTime.month().day().hour().minute().locale(language.language.locale))))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if updater.unavailableReason == nil {
                Section {
                    Toggle(isOn: Binding(get: { updater.preferences.checksAutomatically }, set: { updater.setChecksAutomatically($0) })) {
                        Text(L("update.automatic"))
                        Text(L("update.automatic_hint"))
                    }
                    Toggle(isOn: Binding(get: { updater.channel == .prerelease }, set: { updater.setReceivesPrereleases($0) })) {
                        Text(L("update.prerelease"))
                        Text(L("update.prerelease_hint"))
                    }
                }
            }
        }
    }

    @ViewBuilder private var status: some View {
        if let reason = updater.unavailableReason {
            Text(reason).foregroundStyle(.secondary)
        } else {
            switch updater.phase {
            case .idle:
                if let release = updater.available { Text(LF("update.available", release.label)) }
            case .checking:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(L("update.checking")).foregroundStyle(.secondary)
                }
            case .upToDate:
                Label(L("update.up_to_date"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
            case .downloading(let percent):
                VStack(alignment: .leading, spacing: 4) {
                    Text(LF("update.downloading", "\(percent)%")).foregroundStyle(.secondary)
                    ProgressView(value: Double(percent), total: 100)
                }
            case .installing:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(L("update.installing")).foregroundStyle(.secondary)
                }
            case .failed(let failure):
                Text(failure.message)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct AboutPage: View {
    @Environment(Updater.self) private var updater

    var body: some View {
        Form {
            Section {
                VStack(spacing: 4) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 84, height: 84)
                        .accessibilityHidden(true)
                    Text("FreeAudio").font(.title2.weight(.semibold))
                    Text(updater.build.title).foregroundStyle(.secondary).monospacedDigit().textSelection(.enabled)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            Section(L("about.links")) {
                link(L("about.github"), symbol: "chevron.left.forwardslash.chevron.right", path: "")
                link(L("about.changelog"), symbol: "doc.text", path: "/releases")
                link(L("about.issues"), symbol: "exclamationmark.bubble", path: "/issues")
            }

            Section(L("about.license")) {
                Text(L("about.license_summary")).fixedSize(horizontal: false, vertical: true)
                link(L("about.read_license"), symbol: "doc.plaintext", path: "/blob/main/LICENSE")
            }
        }
    }

    private func link(_ title: String, symbol: String, path: String) -> some View {
        let repository = updater.build.repository ?? "ExpTechTW/FreeAudio"
        return Link(destination: URL(string: "https://github.com/\(repository)\(path)")!) {
            LabeledContent {
                Image(systemName: "arrow.up.forward.square").foregroundStyle(.secondary)
            } label: {
                Label(title, systemImage: symbol)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Whether macOS lets FreeAudio hear other apps.
private struct PermissionStatus: View {
    let permission: AudioCapturePermission.Status

    var body: some View {
        let (text, symbol, color): (String, String, Color) = switch permission {
        case .authorized: ("permission.status_authorized", "checkmark.circle.fill", .green)
        case .denied: ("permission.status_denied", "xmark.circle.fill", .red)
        case .notDetermined: ("permission.status_not_determined", "questionmark.circle.fill", .orange)
        case .unknown: ("permission.status_unknown", "exclamationmark.circle.fill", .orange)
        }
        HStack(spacing: 5) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(L(text))
        }
    }
}

/// A saved mute and volume, in a few words; `nil` when neither was changed.
@MainActor
private func levelSummary(volume: Double, muted: Bool) -> String? {
    let parts = [muted ? L("summary.muted") : nil, volume != 1 ? LF("summary.volume", percent(volume)) : nil].compactMap(\.self)
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
}
