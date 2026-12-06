import UIKit
import WebKit

@MainActor
private final class PanelBridge: NSObject, WKScriptMessageHandler {
    weak var panel: PanelViewController?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        panel?.receive(message)
    }
}

@MainActor
final class PanelViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    private let gateway = Gateway.shared
    private let manager = BackgroundKeepAliveManager.shared
    private let world = WKContentWorld.world(name: "WB2APIPanel")
    private let panelURL = URL(string: "http://127.0.0.1:7863/panel/")!
    private var web: WKWebView?
    private let message = UILabel()
    private let retry = UIButton(type: .system)
    private let overlay = UIStackView()
    private var settingsReady = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        message.font = .preferredFont(forTextStyle: .body)
        message.adjustsFontForContentSizeCategory = true
        message.textAlignment = .center
        message.numberOfLines = 0
        retry.setTitle("重试", for: .normal)
        retry.addTarget(self, action: #selector(retryLoading), for: .touchUpInside)
        overlay.axis = .vertical
        overlay.spacing = 12
        overlay.addArrangedSubview(message)
        overlay.addArrangedSubview(retry)
        overlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            overlay.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            overlay.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(renderGateway),
                                               name: .gatewayDidChange, object: nil)
        manager.onChange = { [weak self] in self?.updateSettings() }
        renderGateway()
    }

    @objc private func renderGateway() {
        switch gateway.state {
        case .starting:
            discardWebView()
            show("正在启动本机反代…", canRetry: false)
        case let .failed(reason):
            discardWebView()
            show(reason)
        case .ready:
            if web == nil { loadPanel() }
        }
    }

    @objc private func retryLoading() {
        if gateway.isRunning { loadPanel() } else { gateway.start() }
    }

    private func discardWebView() {
        settingsReady = false
        web?.navigationDelegate = nil
        web?.uiDelegate = nil
        web?.stopLoading()
        web?.removeFromSuperview()
        web = nil
    }

    private func show(_ text: String, canRetry: Bool = true) {
        web?.isHidden = true
        overlay.isHidden = false
        message.text = text
        retry.isHidden = !canRetry
    }

    private func loadPanel() {
        discardWebView()
        let key = gateway.key
        guard !key.isEmpty,
              let data = try? JSONEncoder().encode(key),
              let literal = String(data: data, encoding: .utf8) else {
            show("无法读取本机反代的 API Key。")
            return
        }
        guard let file = Bundle.main.url(forResource: "PanelSettings", withExtension: "js"),
              let settings = try? String(contentsOf: file, encoding: .utf8) else {
            show("安装包缺少后台保活面板资源，请重新安装。")
            return
        }

        let config = WKWebViewConfiguration()
        // Keep the key in this panel's own WebKit session.
        config.websiteDataStore = .nonPersistent()
        let bridge = PanelBridge()
        bridge.panel = self
        let content = config.userContentController
        content.add(bridge, contentWorld: world, name: "keepAlive")
        // The web app reads localStorage immediately as it loads. Bootstrap once per session.
        let bootstrap = """
        if (location.origin === 'http://127.0.0.1:7863' && location.pathname === '/panel/' &&
            !sessionStorage.getItem('wb2api.bootstrapped')) {
            localStorage.setItem('wb2api.key', \(literal));
            sessionStorage.setItem('wb2api.bootstrapped', '1');
        }
        """
        content.addUserScript(WKUserScript(source: bootstrap, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        content.addUserScript(WKUserScript(source: settings, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))

        let browser = WKWebView(frame: .zero, configuration: config)
        browser.navigationDelegate = self
        browser.uiDelegate = self
        browser.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(browser, at: 0)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            browser.topAnchor.constraint(equalTo: safe.topAnchor),
            browser.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            browser.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            browser.trailingAnchor.constraint(equalTo: safe.trailingAnchor)
        ])
        web = browser
        show("正在打开管理面板…", canRetry: false)
        browser.load(URLRequest(url: panelURL))
    }

    private func isPanel(_ url: URL?) -> Bool {
        guard let url else { return false }
        return url.scheme == "http" && url.host == "127.0.0.1" && url.port == 7863 &&
            url.user == nil && url.password == nil && url.path == panelURL.path
    }

    fileprivate func receive(_ message: WKScriptMessage) {
        let frame = message.frameInfo
        let origin = frame.securityOrigin
        guard let web, message.webView === web, gateway.isRunning, frame.isMainFrame,
              origin.protocol == "http", origin.host == "127.0.0.1", origin.port == 7863,
              isPanel(frame.request.url), let body = message.body as? [String: Any] else { return }
        switch body["action"] as? String {
        case "ready":
            settingsReady = true
            updateSettings()
        case "set":
            guard let id = body["leg"] as? String, let leg = BackgroundKeepAliveManager.Leg(rawValue: id),
                  let value = body["enabled"] as? Bool else { return }
            manager.set(leg, enabled: value)
        case "startContinued":
            manager.startContinuedSession()
        default:
            break
        }
    }

    private func updateSettings() {
        guard settingsReady, let web, gateway.isRunning else { return }
        web.callAsyncJavaScript("window.updateKeepAlive(state, warning)",
                                arguments: ["state": manager.panelState, "warning": gateway.keyWarning],
                                in: nil, in: world, completionHandler: nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        if action.targetFrame?.isMainFrame == true && isPanel(url) && gateway.isRunning {
            decisionHandler(.allow)
            return
        }
        // The upstream OAuth button uses window.open(url, '_blank') on a user gesture.
        // WebKit blocks automatic popups by default. Only explicit external web links leave the panel.
        decisionHandler(.cancel)
        if let url, ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
           !isPanel(url), action.sourceFrame.isMainFrame, isPanel(action.sourceFrame.request.url),
           action.navigationType == .linkActivated || action.targetFrame == nil {
            UIApplication.shared.open(url)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard response.isForMainFrame, isPanel(response.response.url), gateway.isRunning else {
            decisionHandler(.cancel)
            return
        }
        if let http = response.response as? HTTPURLResponse, http.statusCode >= 400 {
            show("面板返回 HTTP \(http.statusCode)。")
            decisionHandler(.cancel)
        } else {
            decisionHandler(.allow)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        overlay.isHidden = true
        webView.isHidden = false
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { retryLoading() }

    private func failed(_ error: Error) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        show("面板加载失败。\n\(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard frame.isMainFrame, isPanel(frame.request.url), presentedViewController == nil else {
            completionHandler(false)
            return
        }
        let alert = UIAlertController(title: "管理面板", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(true) })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        guard frame.isMainFrame, isPanel(frame.request.url), presentedViewController == nil else {
            completionHandler()
            return
        }
        let alert = UIAlertController(title: "管理面板", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
        present(alert, animated: true)
    }
}
