import Network
import SwiftUI
import WebKit

private let appURL = URL(string: "https://aethel-academy.onrender.com")!

struct ContentView: View {
    @StateObject private var model = WebViewModel()

    var body: some View {
        ZStack {
            AethelWebView(model: model).ignoresSafeArea(.container, edges: .bottom)
            if model.isLoading && !model.hasLoadedOnce {
                ZStack {
                    Color(red: 0.04, green: 0.165, blue: 0.40).ignoresSafeArea()
                    VStack(spacing: 16) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(LinearGradient(colors: [Color(red: 0.06, green: 0.24, blue: 0.58), Color(red: 0.094, green: 0.396, blue: 0.949)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 82, height: 82)
                            Text("A").font(.custom("Georgia-Bold", size: 44)).foregroundColor(.white)
                        }
                        Text("Aethel Academy").font(.custom("Georgia-Bold", size: 25)).foregroundColor(.white)
                        ProgressView(value: max(0.12, model.progress)).progressViewStyle(.linear).tint(.white).frame(width: 190)
                        Text(model.isSlowLoad ? "Waking up server..." : "Loading your classes...").font(.footnote).foregroundColor(.white.opacity(0.8))
                    }
                }.transition(.opacity)
            } else if model.isLoading {
                VStack { ProgressView(value: model.progress).progressViewStyle(.linear).tint(Color(red: 0.094, green: 0.396, blue: 0.949)); Spacer() }
            }
            if let err = model.errorMessage {
                ZStack {
                    Color(.systemBackground).ignoresSafeArea()
                    VStack(spacing: 14) {
                        Image(systemName: "wifi.slash").font(.system(size: 40)).foregroundColor(.secondary)
                        Text("Couldn't Connect").font(.title2.bold())
                        Text(err).font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center).padding(.horizontal, 28)
                        Text("Auto-reconnecting when Wi-Fi returns.").font(.caption).foregroundColor(.secondary)
                        Button("Try Again", action: model.reload).buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.hasLoadedOnce)
        .alert("Aethel Academy", isPresented: Binding(get: { model.jsAlert != nil }, set: { if !$0 { model.dismissAlert() } })) {
            Button("OK", role: .cancel, action: model.dismissAlert)
        } message: { Text(model.jsAlert ?? "") }
    }
}

final class WebViewModel: ObservableObject {
    @Published var isLoading = true
    @Published var hasLoadedOnce = false
    @Published var isSlowLoad = false
    @Published var progress = 0.1
    @Published var errorMessage: String?
    @Published var jsAlert: String?

    weak var webView: WKWebView?
    private var slowTimer: Timer?
    private var alertDone: (() -> Void)?
    private let net = NWPathMonitor()

    init() {
        net.pathUpdateHandler = { [weak self] p in
            guard p.status == .satisfied else { return }
            DispatchQueue.main.async { if self?.errorMessage != nil { self?.reload() } }
        }
        net.start(queue: DispatchQueue(label: "aethel.net"))
    }
    deinit { slowTimer?.invalidate(); net.cancel() }

    func presentAlert(_ msg: String, done: @escaping () -> Void) { alertDone = done; jsAlert = msg }
    func dismissAlert() { jsAlert = nil; alertDone?(); alertDone = nil }
    func startSlowTimer() {
        slowTimer?.invalidate(); isSlowLoad = false
        slowTimer = Timer.scheduledTimer(withTimeInterval: 3.5, repeats: false) { [weak self] _ in DispatchQueue.main.async { self?.isSlowLoad = true } }
    }
    func stopSlowTimer() { slowTimer?.invalidate(); slowTimer = nil; isSlowLoad = false }
    func reload() {
        errorMessage = nil; isLoading = true; startSlowTimer()
        if let w = webView { w.url == nil ? w.load(URLRequest(url: appURL)) : w.reload() }
    }
}

struct AethelWebView: UIViewRepresentable {
    @ObservedObject var model: WebViewModel
    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.allowsInlineMediaPlayback = true
        cfg.userContentController.add(context.coordinator, name: "haptic")

        let w = WKWebView(frame: .zero, configuration: cfg)
        w.navigationDelegate = context.coordinator
        w.uiDelegate = context.coordinator
        w.allowsBackForwardNavigationGestures = true
        w.isOpaque = false
        w.backgroundColor = .systemBackground

        let rc = UIRefreshControl()
        rc.addTarget(context.coordinator, action: #selector(Coordinator.refresh(_:)), for: .valueChanged)
        w.scrollView.refreshControl = rc

        context.coordinator.observe(w)
        model.webView = w; model.startSlowTimer()
        w.load(URLRequest(url: appURL, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 45))
        return w
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "haptic")
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        let model: WebViewModel
        private var obs: NSKeyValueObservation?
        init(model: WebViewModel) { self.model = model }

        func observe(_ w: WKWebView) {
            obs = w.observe(\.estimatedProgress, options: [.new]) { [weak self] v, _ in DispatchQueue.main.async { self?.model.progress = v.estimatedProgress } }
        }
        @objc func refresh(_ s: UIRefreshControl) {
            model.webView?.reload()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { s.endRefreshing() }
        }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            guard m.name == "haptic", let k = m.body as? String else { return }
            if k == "success" { UINotificationFeedbackGenerator().notificationOccurred(.success) }
            else if k == "error" { UINotificationFeedbackGenerator().notificationOccurred(.error) }
            else { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        }
        func webView(_ w: WKWebView, didStartProvisionalNavigation n: WKNavigation!) { model.isLoading = true; model.errorMessage = nil }
        func webView(_ w: WKWebView, didFinish n: WKNavigation!) { model.stopSlowTimer(); model.isLoading = false; model.hasLoadedOnce = true; model.errorMessage = nil }
        func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { fail(e) }
        func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { fail(e) }
        private func fail(_ e: Error) {
            if (e as NSError).code == NSURLErrorCancelled { return }
            model.stopSlowTimer(); model.isLoading = false; model.errorMessage = e.localizedDescription
        }
        func webView(_ w: WKWebView, createWebViewWith cfg: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
            if a.targetFrame == nil, let u = a.request.url { u.host == appURL.host ? _ = w.load(a.request) : UIApplication.shared.open(u) }
            return nil
        }
        func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage msg: String, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping () -> Void) {
            model.presentAlert(msg, done: done)
        }
        func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let u = a.request.url, let h = u.host, h != appURL.host, a.navigationType == .linkActivated {
                UIApplication.shared.open(u); decisionHandler(.cancel); return
            }
            decisionHandler(.allow)
        }
    }
}
