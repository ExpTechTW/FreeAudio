import CoreAudio
import Foundation

/// Keeps the running routes matched to the ones the settings call for.
@MainActor
final class RouteEngine {
    /// What an app's or a device's stage does, asked for when its route is first built.
    var appStage: (String) -> StageSetup = { _ in StageSetup() }
    var deviceStage: (String) -> StageSetup = { _ in StageSetup() }
    /// A route has to be built again, e.g. for a new sample rate.
    var onStale: () -> Void = {}

    /// Processes whose own output FreeAudio mutes because it renders them itself.
    private(set) var takenOver: Set<AudioObjectID> = []
    /// Why the last route couldn't be built, until one can.
    private(set) var lastError: String?
    /// What the meter hears, while something draws it.
    let ring = SampleRing()

    private var routes: [RouteKey: AudioRoute] = [:]
    private var lingering: [RouteKey: Date] = [:]
    private var retryAfter: [RouteKey: Date] = [:]
    private var rendering = false
    private var appControls: [String: StageControl] = [:]
    private var deviceControls: [String: StageControl] = [:]
    private var sampleRates: [String: (rate: Float64, listener: PropertyListener?)] = [:]

    /// Whether nothing is being rendered, waited for, or tried again.
    var isQuiet: Bool { !rendering && lingering.isEmpty && retryAfter.isEmpty }

    /// Builds what's missing from `desired` and takes down what isn't in it. An app that's still in `running` keeps a
    /// route it just stopped needing for a moment.
    func reconcile(_ desired: [RouteKey: RouteSpec], running: Set<String>) {
        let now = Date()
        var failure: String?
        for (key, spec) in desired {
            lingering[key] = nil
            if let route = routes[key] {
                if route.spec == spec { continue }
                if route.spec.canUpdateInPlace(to: spec), route.updateProcesses(spec.processes) { continue }
                remove(key)
            }
            if let retry = retryAfter[key], retry > now { continue }
            do {
                routes[key] = try AudioRoute(spec: spec, appControl: appControl(for: key), deviceControl: deviceControl(for: key.deviceUID), ring: ring)
                retryAfter[key] = nil
            } catch {
                retryAfter[key] = now.addingTimeInterval(5)
                failure = error.localizedDescription
            }
        }

        // Old routes go only after the new ones are up, so audio is never left unprocessed in between.
        let appsWithRoutes = Set(desired.keys.compactMap(\.appID))
        for key in routes.keys where desired[key] == nil {
            if let id = key.appID, running.contains(id), !appsWithRoutes.contains(id), lingers(key, now: now) { continue }
            remove(key)
        }
        retryAfter = retryAfter.filter { desired[$0.key] != nil }
        takenOver = Set(desired.values.filter { $0.key.appID != nil && $0.mute == .muted }.flatMap(\.processes))
        if let failure, failure != lastError { Log.error("route", failure) }
        if failure != nil || retryAfter.isEmpty { lastError = failure }
        followSampleRates()
    }

    /// Once a second: lets idle routes stop, and builds stuck ones again. `lastActive` tells when a source last played.
    func poll(now: Date, lastActive: (RouteKey.Source) -> Date) {
        rendering = false
        for (key, route) in routes {
            let activity = route.poll()
            guard activity.rendering else { continue }
            rendering = true
            let quiet = now.timeIntervalSince(lastActive(key.source))
            if quiet > 15 {
                // Let idle routes stop so output devices can sleep; they restart with the next audio.
                route.rearm()
            } else if quiet < 2, let silence = activity.silentFor, silence > 8 {
                // A tap can stop delivering audio until it's rebuilt, which would leave its app muted.
                // A fresh route only re-arms this check once it hears sound, so real silence costs one rebuild.
                remove(key)
            }
        }
    }

    /// What the meter measured since it was last asked.
    func takeMeasurement() -> (meanSquare: Double, seconds: Double)? {
        routes.first { $0.key.isMeter }?.value.takeMeasurement()
    }

    /// Has the meter pass on its sound for a live picture, often enough to look smooth.
    func setLive(_ live: Bool) {
        ring.isOpen = live
        for (key, route) in routes where key.isMeter { route.setLive(live) }
    }

    /// Stops every route; the next `reconcile` builds them again.
    func removeAll() {
        routes.values.forEach { $0.stop() }
        routes.removeAll()
        lingering.removeAll()
        retryAfter.removeAll()
        lastError = nil
    }

    // MARK: - Stages

    func configureApp(_ id: String) { appControls[id]?.update(appStage(id)) }
    func configureDevice(_ uid: String) { deviceControls[uid]?.update(deviceStage(uid)) }

    private func appControl(for key: RouteKey) -> StageControl? {
        guard let id = key.appID else { return nil }
        if let control = appControls[id] { return control }
        appControls[id] = StageControl()
        configureApp(id)
        return appControls[id]
    }

    private func deviceControl(for uid: String) -> StageControl? {
        if let control = deviceControls[uid] { return control }
        deviceControls[uid] = StageControl()
        configureDevice(uid)
        return deviceControls[uid]
    }

    // MARK: - Lifetime

    private func remove(_ key: RouteKey) {
        routes.removeValue(forKey: key)?.stop()
        lingering[key] = nil
    }

    /// A route whose app just went back to default settings stays briefly,
    /// so dragging a slider across 100% doesn't tear it down and rebuild it.
    private func lingers(_ key: RouteKey, now: Date) -> Bool {
        let deadline = lingering[key] ?? now.addingTimeInterval(1.5)
        lingering[key] = deadline
        return deadline > now
    }

    /// Routes are built for the device's sample rate, so they're rebuilt when it changes.
    private func followSampleRates() {
        let uids = Set(routes.keys.map(\.deviceUID))
        guard uids != Set(sampleRates.keys) else { return }
        sampleRates = sampleRates.filter { uids.contains($0.key) }
        let address = CA.address(kAudioDevicePropertyNominalSampleRate)
        for uid in uids where sampleRates[uid] == nil {
            guard let device = CA.device(uid: uid) else { continue }
            let listener = PropertyListener(device, address) { [weak self] in
                self?.sampleRateChanged(uid, to: CA.value(device, address, fallback: 0))
            }
            sampleRates[uid] = (CA.value(device, address, fallback: 0), listener)
        }
    }

    private func sampleRateChanged(_ uid: String, to rate: Float64) {
        guard let known = sampleRates[uid]?.rate, known != rate else { return }
        sampleRates[uid]?.rate = rate
        for key in routes.keys where key.deviceUID == uid { remove(key) }
        onStale()
    }
}
