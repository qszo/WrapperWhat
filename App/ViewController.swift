import UIKit
import WebKit
import AVFoundation

// MARK: - Configuration

enum Config {
    static let homeURL = URL(string: "https://web.whatsapp.com/")!

    /// Modern macOS Safari desktop UA so WhatsApp Web serves its desktop UI (incl. call UI where available).
    static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Safari/605.1.15"

    /// Hosts that stay inside the app. Everything else opens in Safari.
    static let internalHostSuffixes = ["whatsapp.com", "whatsapp.net"]

    static func isInternal(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        if ["about", "blob", "data"].contains(scheme) { return true }
        guard scheme == "http" || scheme == "https", let host = url.host?.lowercased() else { return false }
        return internalHostSuffixes.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}

// MARK: - View controller

final class ViewController: UIViewController {

    private var webView: WKWebView!
    private var bottomConstraint: NSLayoutConstraint!
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let errorStack = UIStackView()
    private let errorLabel = UILabel()
    private var requestedMediaAccess = false

    override var preferredStatusBarStyle: UIStatusBarStyle { .default }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        buildWebView()
        buildOverlays()
        observeKeyboard()
        addEdgeSwipeBack()
        load()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        requestCaptureAccessOnce()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: Web view

    private func buildWebView() {
        let config = WKWebViewConfiguration()

        // Persistent store: cookies, localStorage, IndexedDB survive app restarts,
        // which keeps the Linked Device session logged in.
        config.websiteDataStore = WKWebsiteDataStore.default()

        // WebRTC / media
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsAirPlayForMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = false

        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        // Desktop content mode
        let prefs = WKWebpagePreferences()
        prefs.preferredContentMode = .desktop
        config.defaultWebpagePreferences = prefs

        // Polyfills (documentStart), viewport (documentStart), layout CSS (documentEnd)
        Scripts.userScripts.forEach { config.userContentController.addUserScript($0) }

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.customUserAgent = Config.userAgent
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.allowsBackForwardNavigationGestures = false
        wv.isOpaque = false
        wv.backgroundColor = Theme.background
        wv.scrollView.backgroundColor = Theme.background
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        wv.scrollView.bounces = false
        wv.scrollView.pinchGestureRecognizer?.isEnabled = false
        wv.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(wv)

        bottomConstraint = wv.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        NSLayoutConstraint.activate([
            wv.topAnchor.constraint(equalTo: view.topAnchor),
            wv.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            wv.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomConstraint
        ])
        webView = wv
    }

    private func load() {
        errorStack.isHidden = true
        spinner.startAnimating()
        var request = URLRequest(url: Config.homeURL)
        request.cachePolicy = .useProtocolCachePolicy
        webView.load(request)
    }

    // MARK: Overlays

    private func buildOverlays() {
        spinner.color = .white
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)

        errorLabel.textColor = .white
        errorLabel.numberOfLines = 0
        errorLabel.textAlignment = .center
        errorLabel.font = .systemFont(ofSize: 16)

        let retry = UIButton(type: .system)
        retry.setTitle("Retry", for: .normal)
        retry.titleLabel?.font = .boldSystemFont(ofSize: 17)
        retry.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)

        errorStack.axis = .vertical
        errorStack.spacing = 16
        errorStack.alignment = .center
        errorStack.addArrangedSubview(errorLabel)
        errorStack.addArrangedSubview(retry)
        errorStack.isHidden = true
        errorStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(errorStack)

        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            errorStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            errorStack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            errorStack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            errorStack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32)
        ])
    }

    @objc private func retryTapped() {
        errorStack.isHidden = true
        spinner.startAnimating()
        if webView.url == nil {
            load()
        } else {
            webView.reload()
        }
    }

    fileprivate func showError(_ error: Error) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        if ns.domain == "WebKitErrorDomain" && ns.code == 102 { return } // frame load interrupted
        spinner.stopAnimating()
        errorLabel.text = "Couldn't load WhatsApp Web.\n\(ns.localizedDescription)"
        errorStack.isHidden = false
    }

    // MARK: Keyboard

    private func observeKeyboard() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardWillChangeFrame(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil
        )
    }

    @objc private func keyboardWillChangeFrame(_ note: Notification) {
        guard
            let info = note.userInfo,
            let endValue = info[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue
        else { return }
        let end = view.convert(endValue.cgRectValue, from: nil)
        let overlap = max(0, view.bounds.maxY - end.minY)
        let duration = (info[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        bottomConstraint.constant = -overlap
        UIView.animate(withDuration: duration) { self.view.layoutIfNeeded() }
    }

    // MARK: Back gesture (closes the open chat in single-pane layout)

    private func addEdgeSwipeBack() {
        let edge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(edgeSwiped(_:)))
        edge.edges = .left
        view.addGestureRecognizer(edge)
    }

    @objc private func edgeSwiped(_ gesture: UIScreenEdgePanGestureRecognizer) {
        guard gesture.state == .ended else { return }
        webView.evaluateJavaScript("window.__waBack && window.__waBack()", completionHandler: nil)
    }

    // MARK: Camera / microphone permission (so the first call doesn't fail)

    private func requestCaptureAccessOnce() {
        guard !requestedMediaAccess else { return }
        requestedMediaAccess = true
        AVCaptureDevice.requestAccess(for: .video) { _ in
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        }
    }

    fileprivate func openExternally(_ url: URL) {
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }
}

// MARK: - WKNavigationDelegate

extension ViewController: WKNavigationDelegate {

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {

        preferences.preferredContentMode = .desktop

        guard let url = navigationAction.request.url else {
            decisionHandler(.allow, preferences)
            return
        }

        if Config.isInternal(url) {
            decisionHandler(.allow, preferences)
            return
        }

        let scheme = url.scheme?.lowercased() ?? ""
        let isWeb = scheme == "http" || scheme == "https"

        // tel:, mailto:, custom schemes, and user-tapped links to other sites go to the system.
        if !isWeb || navigationAction.navigationType == .linkActivated || navigationAction.targetFrame == nil {
            openExternally(url)
            decisionHandler(.cancel, preferences)
            return
        }

        decisionHandler(.allow, preferences)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if webView.url == nil || webView.estimatedProgress < 0.1 { spinner.startAnimating() }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        spinner.stopAnimating()
        errorStack.isHidden = true
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        showError(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        showError(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // iOS killed the web process (memory pressure, long calls). Reload; the session is in the data store.
        webView.reload()
    }
}

// MARK: - WKUIDelegate

extension ViewController: WKUIDelegate {

    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        // target=_blank / window.open: keep internal pages in this view, send the rest to Safari.
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            if Config.isInternal(url) {
                webView.load(navigationAction.request)
            } else {
                openExternally(url)
            }
        }
        return nil
    }

    /// iOS 15+: grant camera/mic to WhatsApp origins without a prompt on every call.
    /// (iOS 13/14 have no such delegate: WebKit shows its own prompt there.)
    @available(iOS 15.0, *)
    func webView(_ webView: WKWebView,
                 requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        let host = origin.host.lowercased()
        let trusted = Config.internalHostSuffixes.contains { host == $0 || host.hasSuffix("." + $0) }
        decisionHandler(trusted ? .grant : .prompt)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { $0.text = defaultText }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in
            completionHandler(alert.textFields?.first?.text)
        })
        present(alert, animated: true)
    }
}
