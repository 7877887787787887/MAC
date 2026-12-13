import SwiftUI
import UIKit
import WebKit

@MainActor
struct GhostWorkspaceView: View {
    @StateObject private var session = GhostWorkspaceSession()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let file = session.exportedFile {
                    HStack {
                        ShareLink(item: file) { Label("Share or save export", systemImage: "square.and.arrow.up") }
                        Spacer()
                        Button { session.discardExport() } label: { Image(systemName: "xmark") }
                            .accessibilityLabel("Dismiss export")
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }
                if let notice = session.notice {
                    Text(notice).font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                }
                GhostWorkspaceWebView(session: session)
                    .overlay {
                        if let failure = session.failure {
                            VStack(spacing: 16) {
                                Image(systemName: "wifi.exclamationmark").font(.largeTitle)
                                Text(failure).font(.body).multilineTextAlignment(.center)
                                Button("Try again") { session.openHome() }.buttonStyle(.borderedProminent)
                            }
                            .padding(26)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color(uiColor: .systemBackground))
                        } else if session.loading {
                            ProgressView("Opening Ghost Workspace")
                                .padding(16).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                                .allowsHitTesting(false)
                        }
                    }
            }
            .navigationTitle("Ghost Workspace")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { session.goBack() } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel("Back in workspace")
                        .disabled(!session.canGoBack)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { session.openHome() } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Reload workspace")
                }
            }
            .alert("Confirm in Ghost", isPresented: $session.confirmationVisible) {
                Button("Cancel", role: .cancel) { session.respond(false) }
                Button("Continue") { session.respond(true) }
            } message: { Text(session.confirmationText) }
            .task { session.start() }
            .onDisappear { session.respond(false) }
            .onChange(of: phase) { state in
                if state == .background { session.respond(false) }
            }
        }
    }
}

@MainActor
private struct GhostWorkspaceWebView: UIViewRepresentable {
    let session: GhostWorkspaceSession
    func makeUIView(context: Context) -> WKWebView { session.webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

private final class GhostWorkspaceExport {
    let folder: URL
    let file: URL

    init(filename: String) throws {
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(
            "GhostExport-" + UUID().uuidString, isDirectory: true
        )
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        folder = destination
        file = folder.appendingPathComponent(GhostWorkspacePolicy.exportFilename(filename))
    }

    deinit { try? FileManager.default.removeItem(at: folder) }
}

@MainActor
private final class GhostWorkspaceSession: NSObject, ObservableObject,
    WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    @Published private(set) var loading = true
    @Published private(set) var failure: String?
    @Published private(set) var notice: String?
    @Published private(set) var canGoBack = false
    @Published private(set) var exportedFile: URL?
    @Published private(set) var confirmationText = ""
    @Published var confirmationVisible = false

    private var activeNavigation: WKNavigation?
    private var started = false
    private var signingIn = false
    private var confirmation: ((Bool) -> Void)?
    private var transfer: (download: WKDownload, item: GhostWorkspaceExport)?
    private var export: GhostWorkspaceExport?

    private(set) lazy var webView: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.scrollView.keyboardDismissMode = .interactive
        return view
    }()

    func start() {
        if !started { openHome() }
    }

    func openHome() {
        started = true
        signingIn = false
        failure = nil
        notice = nil
        loading = true
        respond(false)
        activeNavigation = webView.load(
            URLRequest(url: GhostWorkspacePolicy.home, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        )
    }

    func goBack() {
        guard GhostWorkspacePolicy.isWorkspace(webView.backForwardList.backItem?.url) else { return }
        activeNavigation = webView.goBack()
    }

    func discardExport() {
        exportedFile = nil
        export = nil
    }

    func respond(_ allowed: Bool) {
        let completion = confirmation
        confirmation = nil
        confirmationVisible = false
        completion?(allowed)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let userLink = action.navigationType == .linkActivated && action.sourceFrame.isMainFrame
        let route = GhostWorkspacePolicy.route(
            action.request.url, from: action.sourceFrame.isMainFrame ? action.sourceFrame.request.url : nil,
            mainFrame: action.targetFrame?.isMainFrame ?? true, userLink: userLink,
            wantsDownload: action.shouldPerformDownload, signingIn: signingIn
        )
        switch route {
        case .workspace:
            if action.targetFrame != nil { decisionHandler(.allow) }
            else {
                decisionHandler(.cancel)
                if userLink && action.request.httpMethod == "GET" {
                    activeNavigation = webView.load(action.request)
                }
            }
        case .signIn, .signInContinuation:
            guard action.targetFrame?.isMainFrame == true else { decisionHandler(.cancel); return }
            signingIn = true
            decisionHandler(.allow)
        case .download:
            decisionHandler(.download)
        case .external:
            decisionHandler(.cancel)
            if let url = action.request.url {
                Task { [weak self] in
                    if !(await UIApplication.shared.open(url)) {
                        self?.notice = "No installed app could open this link."
                    }
                }
            }
        case .blocked:
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let url = response.response.url
        if signingIn && response.isForMainFrame && GhostWorkspacePolicy.isIdentityPage(url) {
            decisionHandler(.allow)
            return
        }
        guard GhostWorkspacePolicy.isWorkspace(url) else { decisionHandler(.cancel); return }
        if response.isForMainFrame, let http = response.response as? HTTPURLResponse, http.statusCode >= 400 {
            loading = false
            failure = [401, 403].contains(http.statusCode)
                ? "Connect this iPhone to the authorized Tailscale account, then try again."
                : "MSI returned HTTP \(http.statusCode). Try again when Ghost is ready."
            decisionHandler(.cancel)
            return
        }
        decisionHandler(response.canShowMIMEType ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        activeNavigation = navigation
        loading = true
        failure = nil
        notice = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard activeNavigation === navigation else { return }
        loading = false
        if GhostWorkspacePolicy.isWorkspace(webView.url) { signingIn = false }
        canGoBack = GhostWorkspacePolicy.isWorkspace(webView.backForwardList.backItem?.url)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        navigationFailed(navigation, error: error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        navigationFailed(navigation, error: error)
    }

    private func navigationFailed(_ navigation: WKNavigation?, error: Error) {
        guard activeNavigation === navigation else { return }
        loading = false
        let failure = error as NSError
        // WebKit also uses this policy interruption when a link is handed to another app or a download.
        if (failure.domain == NSURLErrorDomain && failure.code == NSURLErrorCancelled) ||
            (failure.domain == "WebKitErrorDomain" && failure.code == 102) { return }
        signingIn = false
        self.failure = "Could not connect to Ghost on MSI. Check Tailscale and try again."
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loading = false
        signingIn = false
        respond(false)
        failure = "iOS closed this page. Reopen it to recover your recent Ghost tasks."
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard frame.isMainFrame, GhostWorkspacePolicy.isWorkspace(frame.request.url), confirmation == nil else {
            completionHandler(false)
            return
        }
        confirmation = completionHandler
        confirmationText = String(message.prefix(240))
        confirmationVisible = true
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        guard transfer == nil, GhostWorkspacePolicy.isDownload(response.url) else {
            completionHandler(nil)
            return
        }
        do {
            let item = try GhostWorkspaceExport(filename: suggestedFilename)
            transfer = (download, item)
            completionHandler(item.file)
        } catch {
            notice = "Could not create an export file on this iPhone."
            completionHandler(nil)
        }
    }

    func download(_ download: WKDownload, willPerformHTTPRedirection response: HTTPURLResponse,
                  newRequest request: URLRequest, decisionHandler: @escaping (WKDownload.RedirectPolicy) -> Void) {
        decisionHandler(GhostWorkspacePolicy.isWorkspace(request.url) ? .allow : .cancel)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let active = transfer, active.download === download else { return }
        transfer = nil
        export = active.item
        exportedFile = active.item.file
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let active = transfer, active.download === download else { return }
        transfer = nil
        notice = "Ghost could not finish this export."
    }
}
