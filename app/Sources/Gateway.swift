import Foundation

/// WBStart and WBStop can wait on I/O. Only the worker serializes those operations.
@MainActor
final class Gateway {
    enum State: Equatable {
        case starting
        case ready
        case failed(String)
    }

    static let shared = Gateway()
    private let worker = DispatchQueue(label: "com.wb2api.gateway", qos: .userInitiated)
    private var starting = false
    private(set) var state = State.starting {
        didSet { if oldValue != state { onChange?() } }
    }
    var onChange: (() -> Void)?

    nonisolated private static func take(_ pointer: UnsafeMutablePointer<CChar>?) -> String {
        guard let pointer else { return "" }
        defer { WBFree(pointer) }
        return String(validatingUTF8: pointer) ?? ""
    }

    nonisolated private static func status() -> (running: Bool, error: String) {
        let data = Data(take(WBJSON()).utf8)
        let values = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return (values?["running"] as? Bool == true, values?["last_error"] as? String ?? "")
    }

    var isRunning: Bool { state == .ready && Self.status().running }
    var key: String { isRunning ? Self.take(WBAPIKey()) : "" }
    var keyWarning: String { isRunning ? Self.take(WBKeyPersistWarning()) : "" }

    func start() {
        guard !starting, !isRunning else { return }
        let directory = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library/WBPanel", isDirectory: true)
        starting = true
        state = .starting
        worker.async {
            // Tear down a failed listener or a client-mode stub before retrying.
            // The Go layer otherwise treats an exited server as already started.
            _ = WBStop()
            var path = directory.path.utf8CString
            let result = path.withUnsafeMutableBufferPointer { WBStart($0.baseAddress) }
            let snapshot = Self.status()
            let next: State
            if (result == 0 || result == 1) && snapshot.running {
                next = .ready
            } else if result == 2 {
                next = .failed("端口 7863 已被占用。请关闭正在监听的旧宿主或其他 App，然后重试。")
            } else {
                next = .failed(snapshot.error.isEmpty ? "启动反代失败（返回码 \(result)）。" : snapshot.error)
            }
            DispatchQueue.main.async {
                self.starting = false
                self.state = next
            }
        }
    }

    func stopOnTermination() {
        worker.async { _ = WBStop() }
    }
}
