import BackgroundTasks
import Foundation
import UIKit

// All switches, scheduler deliveries, expirations and progress updates converge on
// the main actor. Each granted window has exactly one completion path.
@MainActor
final class ScheduledKeepAlive {
    private enum Leg: String { case refresh, continued }

    private final class Window {
        let task: BGTask?
        var assertion = UIBackgroundTaskIdentifier.invalid
        var worker: Task<Void, Never>?

        init(_ task: BGTask?) { self.task = task }
    }

    private enum Sample { case ready, poolUnavailable, offline }

    private struct Samples {
        var ready = 0
        var poolUnavailable = 0
        var offline = 0

        mutating func add(_ sample: Sample) {
            switch sample {
            case .ready: ready += 1
            case .poolUnavailable: poolUnavailable += 1
            case .offline: offline += 1
            }
        }

        var description: String { "可接单 \(ready)，池暂不可用 \(poolUnavailable)，不可达 \(offline)" }
    }

    private final class LocalOnly: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private let onState: (String, String) -> Void
    private let ownsServer: () -> Bool
    var onRefreshWindow: (() -> Void)?

    private let bundleID = Bundle.main.bundleIdentifier ?? ""
    private var refreshID: String { bundleID + ".refresh" }
    private var continuedPrefix: String { bundleID + ".continued." }
    private var continuedID: String { continuedPrefix + "monitor" }
    private let scheduler = BGTaskScheduler.shared
    private let localOnly = LocalOnly()
    private let session = URLSession(configuration: .ephemeral)
    private let healthURL = URL(string: "http://127.0.0.1:7863/healthz")!

    private var registered = false
    private var refreshAvailable = false
    private var continuedAvailable = false
    private var refreshEnabled = false
    private var continuedEnabled = false
    private var refreshQueued = false
    private var continuedDelivery: Task<Void, Never>?
    private var windows: [Leg: Window] = [:]
    private var refreshQueueState = ""
    private let registrationError = "失败 · 请核对重签后的 Bundle ID 和 Info.plist 允许的后台任务标识"

    init(onState: @escaping (String, String) -> Void, ownsServer: @escaping () -> Bool) {
        self.onState = onState
        self.ownsServer = ownsServer
    }

    // Called once before application(_:didFinishLaunchingWithOptions:) returns.
    func register() {
        guard !registered else { return }
        registered = true
        let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
        if !bundleID.isEmpty && permitted.contains(refreshID) {
            refreshAvailable = scheduler.register(forTaskWithIdentifier: refreshID, using: .main) { [weak self] task in
                Task { @MainActor in
                    guard let self, task is BGAppRefreshTask else {
                        task.setTaskCompleted(success: false)
                        return
                    }
                    self.handleRefresh(task)
                }
            }
        }

        if #available(iOS 26.0, *), !bundleID.isEmpty, permitted.contains(continuedPrefix + "*") {
            // Register the same concrete identifier that the request submits.
            // The wildcard belongs in Info.plist. Only one monitoring session runs at a time.
            continuedAvailable = scheduler.register(forTaskWithIdentifier: continuedID, using: .main) { [weak self] task in
                Task { @MainActor in
                    guard let self, let continued = task as? BGContinuedProcessingTask else {
                        task.setTaskCompleted(success: false)
                        return
                    }
                    self.handleContinued(continued)
                }
            }
        }
    }

    func setRefreshEnabled(_ enabled: Bool) {
        refreshEnabled = enabled
        if enabled {
            if !refreshQueued { queueRefresh(urgent: false) }
        } else {
            if refreshAvailable { scheduler.cancel(taskRequestWithIdentifier: refreshID) }
            refreshQueued = false
            cancelWindow(.refresh)
            onState("refresh", "已停止")
        }
    }

    func setContinuedEnabled(_ enabled: Bool, userInitiated: Bool = false) {
        continuedEnabled = enabled
        guard enabled else {
            if continuedAvailable { scheduler.cancel(taskRequestWithIdentifier: continuedID) }
            clearContinuedDelivery()
            cancelWindow(.continued)
            onState("continued", "已停止")
            return
        }

        guard #available(iOS 26.0, *) else {
            onState("continued", "失败 · 需要 iOS 26 或更高版本")
            return
        }
        guard continuedAvailable else {
            onState("continued", registrationError)
            return
        }
        if userInitiated {
            startContinuedSession()
        } else if windows[.continued] == nil && continuedDelivery == nil {
            onState("continued", "等待 · 请在前台开始一次约两分钟的可达性监测")
        }
    }

    // Also called by the user's explicit "start again" action. Restoring a
    // saved preference or entering the foreground never submits this request.
    func startContinuedSession() {
        guard #available(iOS 26.0, *), continuedEnabled, continuedAvailable,
              continuedDelivery == nil, windows[.continued] == nil else { return }
        guard UIApplication.shared.applicationState == .active else {
            onState("continued", "失败 · 请回到前台开始监测")
            return
        }
        let request = BGContinuedProcessingTaskRequest(identifier: continuedID,
            title: "网关可达性监测", subtitle: "约两分钟内检查本机网关 12 次")
        request.strategy = .fail
        do {
            try scheduler.submit(request)
            // With .fail, only immediate execution is useful. A successful
            // submit without a launch callback must not lock out manual retry.
            continuedDelivery = Task { @MainActor [weak self] in
                do { try await Task.sleep(nanoseconds: 30_000_000_000) }
                catch { return }
                guard let self else { return }
                self.continuedDelivery = nil
                self.scheduler.cancel(taskRequestWithIdentifier: self.continuedID)
                self.onState("continued", "失败 · 30 秒内未收到系统执行回调，可在前台重试")
            }
            onState("continued", "等待 · 已请求系统开始监测")
        } catch {
            onState("continued", "失败 · 系统拒绝监测请求（\(error.localizedDescription)）")
        }
    }

    private func clearContinuedDelivery() {
        continuedDelivery?.cancel()
        continuedDelivery = nil
    }

    func foreground() {
        guard refreshEnabled else { return }
        if UIApplication.shared.backgroundRefreshStatus != .available || !refreshQueued {
            queueRefresh(urgent: false)
        }
    }

    func background() {
        if refreshEnabled && !refreshQueued { queueRefresh(urgent: false) }
    }

    private func queueRefresh(urgent: Bool) {
        refreshQueued = false
        if !refreshAvailable {
            refreshQueueState = registrationError
        } else if UIApplication.shared.backgroundRefreshStatus != .available {
            refreshQueueState = "失败 · 系统后台 App 刷新当前不可用"
        } else {
            let request = BGAppRefreshTaskRequest(identifier: refreshID)
            // A new request replaces this identifier's previous earliest date.
            if !urgent { request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60) }
            do {
                try scheduler.submit(request)
                refreshQueued = true
                refreshQueueState = urgent ? "等待 · 已请求系统尽早刷新" : "等待 · 已登记后台刷新"
            } catch {
                refreshQueueState = "失败 · 后台刷新请求未获接受（\(error.localizedDescription)）"
            }
        }
        if windows[.refresh] == nil { onState("refresh", refreshQueueState) }
    }

    func audioInterrupted() {
        guard refreshEnabled else { return }
        queueRefresh(urgent: true)
        guard refreshAvailable, windows[.refresh] == nil else { return }

        // A refresh request has no immediate-delivery guarantee. Finish a
        // short interruption check under a UIKit allowance if one is granted.
        let window = Window(nil)
        window.assertion = UIApplication.shared.beginBackgroundTask(withName: "音频中断后检查网关") { [weak self, weak window] in
            Task { @MainActor in
                guard let self, let window else { return }
                self.finish(.refresh, window, success: false, message: "失败 · 音频中断保护窗口已到期")
            }
        }
        guard window.assertion != .invalid else {
            onState("refresh", refreshQueueState + "（即时保护窗口未获准）")
            return
        }
        monitor(.refresh, window: window, count: 3, interval: 3)
    }

    private func handleRefresh(_ task: BGTask) {
        guard refreshEnabled else {
            task.setTaskCompleted(success: false)
            return
        }
        cancelWindow(.refresh)
        refreshQueued = false
        queueRefresh(urgent: false)
        onRefreshWindow?()
        monitor(.refresh, window: Window(task), count: 3, interval: 3)
    }

    @available(iOS 26.0, *)
    private func handleContinued(_ task: BGContinuedProcessingTask) {
        guard continuedEnabled, continuedDelivery != nil, windows[.continued] == nil else {
            task.setTaskCompleted(success: false)
            return
        }
        clearContinuedDelivery()
        task.progress.totalUnitCount = 12
        task.progress.completedUnitCount = 0
        monitor(.continued, window: Window(task), count: 12, interval: 10)
    }

    private func monitor(_ leg: Leg, window: Window, count: Int, interval: UInt64) {
        windows[leg] = window
        window.task?.expirationHandler = { [weak self, weak window] in
            Task { @MainActor in
                guard let self, let window else { return }
                self.finish(leg, window, success: false, message: "失败 · 系统已结束本次窗口或用户已取消")
            }
        }
        onState(leg.rawValue, "运行中 · 正在检查本机网关")
        window.worker = Task { @MainActor in
            var samples = Samples()
            for index in 1...count {
                if index > 1 {
                    do { try await Task.sleep(nanoseconds: interval * 1_000_000_000) }
                    catch { return }
                }
                let result = await self.sampleGateway()
                guard !Task.isCancelled, self.windows[leg] === window else { return }
                samples.add(result)
                let detail = "\(index)/\(count) · " + samples.description
                if #available(iOS 26.0, *), let task = window.task as? BGContinuedProcessingTask {
                    task.progress.completedUnitCount = Int64(index)
                    task.updateTitle("网关可达性监测", subtitle: detail)
                }

                if index == count {
                    let reachable = result != .offline
                    let prefix = reachable ? "已停止 · 本次完成" : "失败 · 本次结束时网关不可达"
                    self.finish(leg, window, success: reachable, message: prefix + "，" + detail)
                } else {
                    self.onState(leg.rawValue, "运行中 · " + detail)
                }
            }
        }
    }

    private func sampleGateway() async -> Sample {
        // On a cold refresh launch WBStart may still be starting. Later samples
        // retry. Do not mistake an old injected host on port 7863 for this app.
        guard ownsServer() else { return .offline }
        var request = URLRequest(url: healthURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 2)
        request.httpShouldHandleCookies = false
        do {
            let (_, response) = try await session.data(for: request, delegate: localOnly)
            guard let http = response as? HTTPURLResponse, http.url == healthURL,
                  http.value(forHTTPHeaderField: "X-Service") == "workbuddy2api" else { return .offline }
            switch http.statusCode {
            case 200: return .ready
            case 503: return .poolUnavailable
            default: return .offline
            }
        } catch {
            return .offline
        }
    }

    private func cancelWindow(_ leg: Leg) {
        if let window = windows[leg] { finish(leg, window, success: false, message: nil) }
    }

    private func finish(_ leg: Leg, _ window: Window, success: Bool, message: String?) {
        guard windows[leg] === window else { return }
        windows[leg] = nil
        window.worker?.cancel()
        window.worker = nil
        window.task?.expirationHandler = nil
        window.task?.setTaskCompleted(success: success)
        if window.assertion != .invalid {
            UIApplication.shared.endBackgroundTask(window.assertion)
            window.assertion = .invalid
        }
        if let message {
            if leg == .refresh && refreshEnabled {
                onState("refresh", message + "。" + refreshQueueState)
            } else {
                onState(leg.rawValue, message)
            }
        }
    }
}
