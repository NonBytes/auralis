import AppKit
@preconcurrency import WebKit
import Combine

@MainActor
final class WebViewController: NSViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    static let homeURL = URL(string: "https://music.youtube.com")!

    /// Modern macOS Safari User-Agent so Google Sign-In and YouTube Music work smoothly without OAuth rejection.
    private static let safariUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Safari/605.1.15"

    private static let allowedInAppHostSuffixes: [String] = [
        "music.youtube.com",
        "youtube.com",
        "youtu.be",
        "google.com",
        "accounts.google.com",
        "myaccount.google.com",
        "googleusercontent.com",
        "gstatic.com",
        "googleapis.com",
        "youtube-nocookie.com"
    ]

    let playbackState: PlaybackState
    var onPageReady: (() -> Void)?
    var onPlaybackStarted: (() -> Void)?
    var onWebPlaybackStateChanged: (() -> Void)?
    /// When false (user switched to Spotify or Apple Music), WebView bridge ignores state updates.
    var isActiveSource: Bool = true
    private(set) var isWebPlaying: Bool = false
    private(set) var isWebMuted: Bool = false
    private(set) var lastWebTitle: String = ""
    private(set) var lastWebTrack: LiveTrackMetadata = .empty
    private var lastWebPosition: Double = 0
    private var lastWebPositionUpdatedAt: Date = .distantPast
    private var suppressPlaybackStartUntil: Date = .distantPast
    private var pendingAutoPlaySearch: Bool = false
    private(set) var webView: WKWebView!
    private var loadingOverlay: NSView!
    private var loadingSpinner: NSProgressIndicator!
    private var loadingLabel: NSTextField!
    private var popupWindows: [WKWebView: NSWindow] = [:]
    private var observationTokens: [NSKeyValueObservation] = []

    init(playbackState: PlaybackState) {
        self.playbackState = playbackState
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let isCurrentlyDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
        container.wantsLayer = true
        container.layer?.backgroundColor = YTMTheme.nsWindowBackground(isDark: isCurrentlyDark).cgColor
        self.view = container

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsAirPlayForMediaPlayback = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let contentController = WKUserContentController()
        contentController.add(WeakScriptMessageHandler(delegate: self), name: "ytmBridge")
        contentController.addUserScript(WKUserScript(
            source: YTMBridgeScripts.styleInjectionScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        contentController.addUserScript(WKUserScript(
            source: YTMBridgeScripts.bridgeScript,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        config.userContentController = contentController

        let wv = WKWebView(frame: container.bounds, configuration: config)
        wv.autoresizingMask = [.width, .height]
        wv.customUserAgent = Self.safariUserAgent
        wv.allowsBackForwardNavigationGestures = true
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.setValue(false, forKey: "drawsBackground")
        #if DEBUG
        if #available(macOS 13.3, *) {
            wv.isInspectable = true
        }
        #endif

        container.addSubview(wv)
        self.webView = wv

        setupLoadingOverlay(in: container)
        setupObservations()
        loadHome()
    }

    private func setupLoadingOverlay(in container: NSView) {
        let isCurrentlyDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let overlay = PassThroughOverlayView(frame: container.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.wantsLayer = true
        overlay.layer?.backgroundColor = YTMTheme.nsWindowBackground(isDark: isCurrentlyDark).cgColor

        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.appearance = NSAppearance(named: isCurrentlyDark ? .darkAqua : .aqua)
        spinner.startAnimation(nil)

        let label = NSTextField(labelWithString: "Loading YouTube Music…")
        label.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        label.textColor = NSColor.secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false

        overlay.addSubview(spinner)
        overlay.addSubview(label)

        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: overlay.centerYAnchor, constant: -10),
            label.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            label.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 12)
        ])

        container.addSubview(overlay)
        self.loadingOverlay = overlay
        self.loadingSpinner = spinner
        self.loadingLabel = label
    }

    func applyTheme(isDark: Bool) {
        let bg = YTMTheme.nsWindowBackground(isDark: isDark)
        view.layer?.backgroundColor = bg.cgColor
        loadingOverlay?.layer?.backgroundColor = bg.cgColor
        loadingSpinner?.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        loadingLabel?.textColor = isDark
            ? NSColor.white.withAlphaComponent(0.65)
            : NSColor.black.withAlphaComponent(0.6)
        evaluate("window.__YTMApp && window.__YTMApp.setLightTheme(\(isDark ? "false" : "true"))")
    }

    private func hideLoadingOverlay() {
        guard !loadingOverlay.isHidden else { return }
        if view.isHidden || view.window == nil {
            loadingSpinner.stopAnimation(nil)
            loadingOverlay.alphaValue = 0
            loadingOverlay.isHidden = true
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            loadingOverlay.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                self?.loadingSpinner.stopAnimation(nil)
                self?.loadingOverlay.alphaValue = 0
                self?.loadingOverlay.isHidden = true
            }
        })
    }

    /// Ensures the WKWebView is visible, properly sized, and never blocked by a stale overlay when switching back to YouTube Music.
    func ensureInteractive() {
        webView.isHidden = false
        webView.frame = view.bounds
        if !webView.isLoading && webView.url != nil {
            loadingSpinner.stopAnimation(nil)
            loadingOverlay.alphaValue = 0
            loadingOverlay.isHidden = true
        }
        webView.needsLayout = true
        webView.needsDisplay = true
    }

    private func setupObservations() {
        let backObs = webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in
                self?.playbackState.canGoBack = wv.canGoBack
            }
        }
        let fwdObs = webView.observe(\.canGoForward, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in
                self?.playbackState.canGoForward = wv.canGoForward
            }
        }
        observationTokens = [backObs, fwdObs]
    }

    // MARK: - Navigation

    func loadHome() {
        webView.load(URLRequest(url: Self.homeURL))
    }

    func searchInYouTubeMusic(_ query: String) {
        pendingAutoPlaySearch = false
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://music.youtube.com/search?q=\(encoded)") else { return }
        webView.load(URLRequest(url: url))
    }

    /// Loads YouTube Music search results and automatically plays the top matching song once rendered.
    func searchAndAutoPlayInYouTubeMusic(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://music.youtube.com/search?q=\(encoded)") else { return }
        pendingAutoPlaySearch = true
        webView.load(URLRequest(url: url))
    }

    private func triggerPendingAutoPlaySearchIfNeeded() {
        guard pendingAutoPlaySearch else { return }
        pendingAutoPlaySearch = false
        let js = """
        (function() {
          var tries = 0;
          function tryClick() {
            tries++;
            var topPlay = document.querySelector('ytmusic-card-shelf-renderer yt-button-renderer.play-button button, ytmusic-card-shelf-renderer [aria-label^="Play"]');
            if (topPlay) { topPlay.click(); return; }
            var firstItem = document.querySelector('ytmusic-responsive-list-item-renderer ytmusic-play-button-renderer, ytmusic-responsive-list-item-renderer .play-button');
            if (firstItem) {
              var btn = firstItem.querySelector('button') || firstItem;
              btn.click();
              return;
            }
            if (tries < 14) { setTimeout(tryClick, 300); }
          }
          setTimeout(tryClick, 350);
        })();
        """
        evaluate(js)
    }

    func reload() {
        webView.reload()
    }

    func goBack() {
        if webView.canGoBack { webView.goBack() }
    }

    func goForward() {
        if webView.canGoForward { webView.goForward() }
    }

    func zoomIn() {
        webView.pageZoom = min(webView.pageZoom + 0.1, 2.0)
    }

    func zoomOut() {
        webView.pageZoom = max(webView.pageZoom - 0.1, 0.6)
    }

    func resetZoom() {
        webView.pageZoom = 1.0
    }

    // MARK: - Playback Commands

    func playPause() { evaluate("window.__YTMApp && window.__YTMApp.playPause()") }
    func play() { evaluate("window.__YTMApp && window.__YTMApp.play()") }
    func pause() {
        let wasPlaying = isWebPlaying
        isWebPlaying = false
        suppressPlaybackStartUntil = Date().addingTimeInterval(1.0)
        if wasPlaying { onWebPlaybackStateChanged?() }
        evaluate("window.__YTMApp && window.__YTMApp.pause()")
    }

    /// Instant zero-fade pause used when another app (Spotify / Apple Music) takes over playback,
    /// ensuring YouTube Music pauses immediately even while the WKWebView is hidden.
    func pauseImmediate() {
        let wasPlaying = isWebPlaying
        isWebPlaying = false
        suppressPlaybackStartUntil = Date().addingTimeInterval(1.2)
        if wasPlaying { onWebPlaybackStateChanged?() }
        evaluate("window.__YTMApp && window.__YTMApp.pauseImmediate()")
    }
    func nextTrack() { evaluate("window.__YTMApp && window.__YTMApp.next()") }
    func previousTrack() { evaluate("window.__YTMApp && window.__YTMApp.previous()") }
    func toggleMute() { evaluate("window.__YTMApp && window.__YTMApp.toggleMute()") }
    func toggleLike() { evaluate("window.__YTMApp && window.__YTMApp.toggleLike()") }
    func toggleDislike() { evaluate("window.__YTMApp && window.__YTMApp.toggleDislike()") }
    func forceSync() { evaluate("window.__YTMApp && window.__YTMApp.forceSync()") }

    private var lastLocalSeekAt: Date = .distantPast

    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        let maxDur = playbackState.duration
        let clamped = maxDur > 0 ? max(0, min(seconds, maxDur)) : max(0, seconds)
        lastLocalSeekAt = Date()
        playbackState.clock.currentTime = clamped
        lastWebPosition = clamped
        lastWebPositionUpdatedAt = Date()
        evaluate("window.__YTMApp && window.__YTMApp.seekTo(\(clamped))")
    }

    private var lastLocalVolumeSetAt: Date = .distantPast
    private var pendingWebVolume: Double? = nil
    private var volumeFlushTask: Task<Void, Never>? = nil

    func setVolume(_ percent: Double) {
        let clamped = max(0, min(100, percent))
        let isMutedNow = clamped <= 0.5
        lastLocalVolumeSetAt = Date()

        // 0 ms optimistic UI update so slider moves smoothly without waiting for WKWebView round-trip
        if abs(playbackState.volume - clamped) >= 0.5 {
            playbackState.volume = clamped
        }
        if playbackState.isMuted != isMutedNow {
            playbackState.isMuted = isMutedNow
        }
        if isWebMuted != isMutedNow {
            isWebMuted = isMutedNow
            onWebPlaybackStateChanged?()
        }

        // Throttle JS bridge evaluation (~25 ms) with guaranteed trailing flush of latest value
        pendingWebVolume = clamped
        if volumeFlushTask == nil {
            flushPendingWebVolume()
            volumeFlushTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 25_000_000)
                guard !Task.isCancelled, let self else { return }
                self.volumeFlushTask = nil
                if self.pendingWebVolume != nil {
                    self.flushPendingWebVolume()
                }
            }
        }
    }

    private func flushPendingWebVolume() {
        guard let v = pendingWebVolume else { return }
        pendingWebVolume = nil
        evaluate("window.__YTMApp && window.__YTMApp.setVolume(\(v))")
    }

    func adjustVolume(by delta: Double) {
        setVolume(playbackState.volume + delta)
    }

    func setPlaybackRate(_ rate: Double, preservesPitch: Bool) {
        let clamped = max(0.5, min(2.0, rate))
        evaluate("window.__YTMApp && window.__YTMApp.setPlaybackRate(\(clamped), \(preservesPitch ? "true" : "false"))")
    }

    func setAudioOnly(_ enabled: Bool) {
        evaluate("window.__YTMApp && window.__YTMApp.setAudioOnly(\(enabled ? "true" : "false"))")
    }

    func setSmoothFade(_ enabled: Bool) {
        evaluate("window.__YTMApp && window.__YTMApp.setSmoothFade(\(enabled ? "true" : "false"))")
    }

    func fadeOutAndPause(durationMs: Int = 4500) {
        evaluate("window.__YTMApp && window.__YTMApp.fadeOutAndPause(\(durationMs))")
    }

    private func evaluate(_ script: String) {
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "ytmBridge",
              message.frameInfo.isMainFrame,
              isInAppHost(message.frameInfo.securityOrigin.host),
              let payload = message.body as? [String: Any] else { return }

        let webIsPlaying = (payload["isPlaying"] as? Bool) ?? false
        let ignoreStaleVol = Date().timeIntervalSince(lastLocalVolumeSetAt) < 0.35
        let ignoreStaleSeek = Date().timeIntervalSince(lastLocalSeekAt) < 0.45
        let webVol = ignoreStaleVol ? playbackState.volume : ((payload["volume"] as? Double) ?? 100)
        let webMuted = ignoreStaleVol ? playbackState.isMuted : (((payload["isMuted"] as? Bool) ?? false) || webVol <= 0.5)
        let webHasTrack = (payload["hasTrack"] as? Bool) ?? false
        let rawWebTitle = (payload["title"] as? String) ?? ""
        let resolvedWebTitle = (webHasTrack && !rawWebTitle.isEmpty && rawWebTitle != "YouTube Music") ? rawWebTitle : ""
        let prevPlaying = isWebPlaying
        let prevMuted = isWebMuted
        let prevTrack = lastWebTrack
        isWebMuted = webMuted
        if !resolvedWebTitle.isEmpty {
            lastWebTitle = resolvedWebTitle
            lastWebTrack = LiveTrackMetadata(
                videoId: (payload["videoId"] as? String) ?? "",
                title: resolvedWebTitle,
                artist: (payload["artist"] as? String) ?? "",
                album: (payload["album"] as? String) ?? "",
                artworkURL: (payload["artworkURL"] as? String) ?? "",
                duration: (payload["duration"] as? Double) ?? 0
            )
        } else if !webHasTrack {
            lastWebTitle = ""
            lastWebTrack = .empty
        }

        if !ignoreStaleSeek, let pos = payload["currentTime"] as? Double {
            lastWebPosition = pos
            lastWebPositionUpdatedAt = Date()
        }
        let now = Date()
        if now < suppressPlaybackStartUntil {
            // Ignore in-flight `isPlaying: true` ticks while WebView is completing an async pause/fade-out
            if !webIsPlaying {
                isWebPlaying = false
            }
        } else {
            let startedPlaying = webIsPlaying && !isWebPlaying
            isWebPlaying = webIsPlaying
            if startedPlaying {
                onPlaybackStarted?()
            }
        }

        if isWebPlaying != prevPlaying || isWebMuted != prevMuted || lastWebTrack != prevTrack {
            onWebPlaybackStateChanged?()
        }

        if isActiveSource {
            var patched = payload
            if ignoreStaleVol {
                patched["volume"] = webVol
                patched["isMuted"] = webMuted
            }
            if ignoreStaleSeek {
                patched["currentTime"] = playbackState.clock.currentTime
            }
            playbackState.update(from: patched)
        }
    }

    func estimatedWebPosition() -> Double {
        let elapsed = (isWebPlaying && lastWebPositionUpdatedAt != .distantPast)
            ? max(0, Date().timeIntervalSince(lastWebPositionUpdatedAt))
            : 0
        let est = lastWebPosition + elapsed
        let dur = lastWebTrack.duration
        return dur > 0 ? min(est, dur) : est
    }

    func openTrack(videoId: String, fallbackSearch: String) {
        let trimmedID = videoId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedID.isEmpty, let url = URL(string: "https://music.youtube.com/watch?v=\(trimmedID)") {
            webView.load(URLRequest(url: url))
        } else {
            searchInYouTubeMusic(fallbackSearch)
        }
    }

    // MARK: - WKNavigationDelegate

    private func isInAppHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return Self.allowedInAppHostSuffixes.contains { suffix in
            host == suffix || host.hasSuffix("." + suffix)
        }
    }

    private func isSafeWebScheme(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "https" || scheme == "http"
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }

        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "about" {
            decisionHandler(.allow)
            return
        }

        guard scheme == "https" || scheme == "http" else {
            decisionHandler(.cancel)
            return
        }

        // Keep auth/in-app domains inside the app; open unrelated external links in default browser
        if navigationAction.navigationType == .linkActivated,
           !isInAppHost(url.host) {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }

        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === self.webView {
            playbackState.isLoading = false
            hideLoadingOverlay()
            forceSync()
            triggerPendingAutoPlaySearchIfNeeded()
            onPageReady?()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if webView === self.webView {
            playbackState.isLoading = false
            hideLoadingOverlay()
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if webView === self.webView {
            playbackState.isLoading = false
            hideLoadingOverlay()
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === self.webView {
            webView.reload()
        }
    }

    // MARK: - WKUIDelegate (Google OAuth Popups)

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url {
            guard isSafeWebScheme(url) else { return nil }
            if !isInAppHost(url.host) {
                NSWorkspace.shared.open(url)
                return nil
            }
        }

        let popupWebView = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 680), configuration: configuration)
        popupWebView.customUserAgent = Self.safariUserAgent
        popupWebView.navigationDelegate = self
        popupWebView.uiDelegate = self

        let popupWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 680),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        popupWindow.title = "Sign In — YouTube Music"
        popupWindow.contentView = popupWebView
        popupWindow.center()
        popupWindow.makeKeyAndOrderFront(nil)

        popupWindows[popupWebView] = popupWindow
        return popupWebView
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let popupWindow = popupWindows.removeValue(forKey: webView) {
            popupWindow.close()
        }
    }
}

/// Overlay container that never intercepts mouse clicks or scroll events.
private final class PassThroughOverlayView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

/// Breaks retain cycle between WKUserContentController and WebViewController.
@MainActor
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?

    init(delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}
