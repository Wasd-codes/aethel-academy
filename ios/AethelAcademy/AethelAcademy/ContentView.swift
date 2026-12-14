import Network
import SwiftUI
import WebKit

private let appURL = URL(string: "https://aethel-academy.onrender.com")!

struct ContentView: View {
    @StateObject private var model = WebViewModel()

    var body: some View {
        ZStack {
            AethelWebView(model: model)
                .ignoresSafeArea(.container, edges: .bottom)

            if model.isLoading && !model.hasLoadedOnce {
                SplashView(progress: model.progress, isWakingServer: model.isSlowLoad)
                    .transition(.opacity)
            } else if model.isLoading {
                VStack {
                    ProgressView(value: model.progress)
                        .progressViewStyle(.linear)
                        .tint(Color(red: 0.094, green: 0.396, blue: 0.949))
                    Spacer()
                }
            }

            if let errorMessage = model.errorMessage {
                OfflineView(message: errorMessage) {
                    model.reload()
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.hasLoadedOnce)
        .alert("Aethel Academy", isPresented: Binding(
            get: { model.jsAlertMessage != nil },
            set: { if !$0 { model.dismissAlert() } }
        )) {
            Button("OK", role: .cancel) { model.dismissAlert() }
        } message: {
            Text(model.jsAlertMessage ?? "")
        }
    }
}

private struct SplashView: View {
    let progress: Double
    let isWakingServer: Bool

    var body: some View {
        ZStack {
            Color(red: 0.04, green: 0.165, blue: 0.40).ignoresSafeArea()
            VStack(spacing: 18) {
                ZStack {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.06, green: 0.24, blue: 0.58), Color(red: 0.094, green: 0.396, blue: 0.949)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 84, height: 84)
                        .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
                    Text("A")
                        .font(.custom("Georgia-Bold", size: 46))
                        .foregroundColor(.white)
                }
                Text("Aethel Academy")
                    .font(.custom("Georgia-Bold", size: 26))
                    .foregroundColor(.white)
                ProgressView(value: max(0.12, progress))
                    .progressViewStyle(.linear)
                    .tint(.white)
                    .frame(width: 190)
                Text(isWakingServer ? "Waking up server (takes a few seconds)..." : "Loading your classes & mastery...")
                    .font(.footnote)
                    .foregroundColor(.white.opacity(0.8))
            }
            .padding(32)
        }
    }
}

private struct OfflineView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "wifi.slash")
                    .font(.system(size: 42))
                    .foregroundColor(.secondary)
                Text("Couldn't Connect")
                    .font(.title2.bold())
                Text(message)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
                Text("We'll reconnect automatically as soon as Wi-Fi returns.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Button("Try Again", action: retry)
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
            }
        }
    }
}

final class WebViewModel: ObservableObject {
    @Published var isLoading = true
    @Published var hasLoadedOnce = false
    @Published var isSlowLoad = false
    @Published var progress: Double = 0.1
    @Published var errorMessage: String?
    @Published var jsAlertMessage: String?

    weak var webView: WKWebView?
    private var slowTimer: Timer?
    private var alertCompletion: (() -> Void)?
    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "aethel.net.monitor")

    init() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            DispatchQueue.main.async {
                if self?.errorMessage != nil {
                    self?.reload()
                }
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    deinit {
        slowTimer?.invalidate()
        pathMonitor.cancel()
    }

    func presentAlert(_ message: String, completion: @escaping () -> Void) {
        alertCompletion = completion
        jsAlertMessage = message
    }

    func dismissAlert() {
        jsAlertMessage = nil
        alertCompletion?()
        alertCompletion = nil
    }

    func startSlowTimer() {
        slowTimer?.invalidate()
        isSlowLoad = false
        slowTimer = Timer.scheduledTimer(withTimeInterval: 3.5, repeats: false) { [weak self] _ in
            DispatchQueue.main.async { self?.isSlowLoad = true }
        }
    }

    func stopSlowTimer() {
        slowTimer?.invalidate()
        slowTimer = nil
        isSlowLoad = false
    }

    func reload() {
        errorMessage = nil
        isLoading = true
        startSlowTimer()
        if let webView {
            if webView.url == nil {
                webView.load(URLRequest(url: appURL))
            } else {
                webView.reload()
            }
        }
    }
}

struct AethelWebView: UIViewRepresentable {
    @ObservedObject var model: WebViewModel

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default() // Persists login sessions & cookies
        config.allowsInlineMediaPlayback = true
        config.userContentController.add(context.coordinator, name: "haptic")

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.bounces = true
        webView.isOpaque = false
        webView.backgroundColor = .systemBackground

        // Native pull-to-refresh
        let refresh = UIRefreshControl()
        refresh.addTarget(context.coordinator, action: #selector(Coordinator.handleRefresh(_:)), for: .valueChanged)
        webView.scrollView.refreshControl = refresh

        context.coordinator.observeProgress(of: webView)
        model.webView = webView
        model.startSlowTimer()
        webView.load(URLRequest(url: appURL, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 45))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "haptic")
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        let model: WebViewModel
        private var progressObserver: NSKeyValueObservation?

        init(model: WebViewModel) {
            self.model = model
        }

        func observeProgress(of webView: WKWebView) {
            progressObserver = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                DispatchQueue.main.async {
                    self?.model.progress = view.estimatedProgress
                }
            }
        }

        @objc func handleRefresh(_ sender: UIRefreshControl) {
            model.webView?.reload()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                sender.endRefreshing()
            }
        }

        // Native iOS Haptics triggered from index.html
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "haptic", let kind = message.body as? String else { return }
            switch kind {
            case "success":
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            case "error":
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            default:
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            model.isLoading = true
            model.errorMessage = nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            model.stopSlowTimer()
            model.isLoading = false
            model.hasLoadedOnce = true
            model.errorMessage = nil
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            handleError(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            handleError(error)
        }

        private func handleError(_ error: Error) {
            let ns = error as NSError
            if ns.code == NSURLErrorCancelled { return }
            model.stopSlowTimer()
            model.isLoading = false
            model.errorMessage = error.localizedDescription
        }

        // Support target="_blank" links seamlessly
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                if url.host == appURL.host {
                    webView.load(navigationAction.request)
                } else {
                    UIApplication.shared.open(url)
                }
            }
            return nil
        }

        // Native iOS alert bridge for JS alert()
        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
            model.presentAlert(message, completion: completionHandler)
        }

        // Open external links in Safari while keeping Aethel Academy in-app
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = navigationAction.request.url,
               let host = url.host,
               host != appURL.host,
               navigationAction.navigationType == .linkActivated {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}
