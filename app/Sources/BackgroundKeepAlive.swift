import UIKit

@MainActor
final class BackgroundKeepAliveManager {
    enum Leg: String, CaseIterable {
        case audio, pip, refresh, continued
        var preference: String { "WB2API.keepAlive." + rawValue }
    }

    static let shared = BackgroundKeepAliveManager()
    private let defaults = UserDefaults.standard
    private var statuses: [Leg: String] = [:]
    private var mediaActive = false
    var onChange: (() -> Void)?

    private lazy var scheduled = ScheduledKeepAlive(onState: update, ownsServer: { Gateway.shared.isRunning })
    private lazy var media = MediaKeepAlive(onState: update, onAudioInterrupted: { [weak self] in
        self?.scheduled.audioInterrupted()
    })

    func launch() {
        defaults.register(defaults: Dictionary(uniqueKeysWithValues: Leg.allCases.map { ($0.preference, $0 == .audio) }))
        scheduled.onRefreshWindow = { [weak self] in
            Gateway.shared.start()
            self?.media.refreshAudio()
        }
        scheduled.register()
        scheduled.setRefreshEnabled(enabled(.refresh))
        scheduled.setContinuedEnabled(enabled(.continued))
    }

    func attach(to view: UIView) { media.attach(to: view) }

    func serviceChanged() {
        let running = Gateway.shared.isRunning
        guard mediaActive != running else { return }
        mediaActive = running
        media.setAudioEnabled(running && enabled(.audio))
        media.setPiPEnabled(running && enabled(.pip))
    }

    func foreground() {
        Gateway.shared.start()
        if mediaActive { media.foreground() }
        scheduled.foreground()
    }

    func background() {
        media.background()
        scheduled.background()
    }

    private func update(_ name: String, _ status: String) {
        guard let leg = Leg(rawValue: name), statuses[leg] != status else { return }
        statuses[leg] = status
        onChange?()
    }

    func enabled(_ leg: Leg) -> Bool { defaults.bool(forKey: leg.preference) }

    func set(_ leg: Leg, enabled value: Bool) {
        defaults.set(value, forKey: leg.preference)
        switch leg {
        case .audio: media.setAudioEnabled(mediaActive && value)
        case .pip: media.setPiPEnabled(mediaActive && value, userInitiated: true)
        case .refresh: scheduled.setRefreshEnabled(value)
        case .continued: scheduled.setContinuedEnabled(value, userInitiated: true)
        }
        onChange?()
    }

    func startContinuedSession() {
        if enabled(.continued) { scheduled.startContinuedSession() }
    }

    var panelState: [String: Any] {
        var result: [String: Any] = [:]
        for leg in Leg.allCases {
            result[leg.rawValue] = ["enabled": enabled(leg), "status": statuses[leg] ?? "已停止"]
        }
        return result
    }
}
