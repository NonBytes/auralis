import Foundation
import AppKit
import Combine

struct AppReleaseInfo: Equatable {
    let version: String
    let tagName: String
    let title: String
    let notes: String
    let releaseURL: URL
    let downloadURL: URL
    let publishedAt: Date?
}

enum UpdateCheckStatus: Equatable {
    case idle
    case checking
    case upToDate(checkedAt: Date)
    case updateAvailable(AppReleaseInfo)
    case noReleasesYet
    case error(String)

    var isUpdateAvailable: Bool {
        if case .updateAvailable = self { return true }
        return false
    }
}

/// Zero-dependency GitHub Releases semantic version update checker with Homebrew Cask awareness.
@MainActor
final class UpdateCheckService: ObservableObject {
    static let defaultGitHubRepo = "NonBytes/auralis"
    private static let isoFormatter = ISO8601DateFormatter()
    private static let jsonDecoder = JSONDecoder()

    @Published private(set) var status: UpdateCheckStatus = .idle
    @Published private(set) var availableRelease: AppReleaseInfo? = nil

    private let settings: AppSettings
    private var checkTask: Task<Void, Never>?
    private var autoCheckTask: Task<Void, Never>?
    var onUpdateFoundInteractively: ((AppReleaseInfo) -> Void)?
    var onUpdateFoundInBackground: ((AppReleaseInfo) -> Void)?

    let currentVersion: String
    let buildNumber: String
    let githubRepo: String

    init(settings: AppSettings) {
        self.settings = settings
        let info = Bundle.main.infoDictionary
        self.currentVersion = (info?["CFBundleShortVersionString"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "1.0.0"
        self.buildNumber = (info?["CFBundleVersion"] as? String) ?? "1"
        let configuredRepo = (info?["AuralisGitHubRepo"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.githubRepo = (configuredRepo?.isEmpty == false) ? configuredRepo! : Self.defaultGitHubRepo
    }

    var isInstalledViaHomebrew: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: "/opt/homebrew/Caskroom/auralis")
            || fm.fileExists(atPath: "/usr/local/Caskroom/auralis")
    }

    var releasesPageURL: URL {
        URL(string: "https://github.com/\(githubRepo)/releases")!
    }

    func scheduleStartupAutoCheckIfNeeded() {
        guard settings.autoCheckUpdates else { return }
        // At most once every 24 hours automatically
        if let last = settings.lastUpdateCheckAt,
           Date().timeIntervalSince(last) < 24 * 60 * 60 {
            return
        }
        autoCheckTask?.cancel()
        autoCheckTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.checkForUpdates(userInitiated: false)
        }
    }

    func checkForUpdates(userInitiated: Bool) {
        checkTask?.cancel()
        status = .checking

        let repo = githubRepo
        let curVer = currentVersion
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else {
            status = .error("Invalid repository URL")
            return
        }

        checkTask = Task { [weak self] in
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("Auralis/\(curVer)", forHTTPHeaderField: "User-Agent")

            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                guard !Task.isCancelled else { return }

                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if code == 404 {
                    self?.finishNoReleases(userInitiated: userInitiated)
                    return
                }
                guard (200...299).contains(code) else {
                    self?.finishError("GitHub API returned HTTP \(code)", userInitiated: userInitiated)
                    return
                }

                let decoded = try Self.jsonDecoder.decode(GitHubReleaseDTO.self, from: data)
                let releaseVer = Self.normalizeVersion(decoded.tag_name)
                let safeFallback = URL(string: "https://github.com/\(repo)/releases")!
                let htmlCandidate = URL(string: decoded.html_url)
                let fallbackURL = (htmlCandidate.map { Self.isSafeGitHubURL($0) } == true) ? htmlCandidate! : safeFallback
                let downloadURL = Self.pickBestAssetURL(from: decoded.assets) ?? fallbackURL

                let pubDate = decoded.published_at.flatMap { Self.isoFormatter.date(from: $0) }

                let release = AppReleaseInfo(
                    version: releaseVer,
                    tagName: decoded.tag_name,
                    title: (decoded.name?.isEmpty == false) ? decoded.name! : "Auralis \(releaseVer)",
                    notes: (decoded.body?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                        ? decoded.body!.trimmingCharacters(in: .whitespacesAndNewlines)
                        : "Performance improvements, bug fixes, and audio DSP refinements.",
                    releaseURL: fallbackURL,
                    downloadURL: downloadURL,
                    publishedAt: pubDate
                )

                self?.finishSuccess(release: release, userInitiated: userInitiated)
            } catch is CancellationError {
                return
            } catch {
                self?.finishError(error.localizedDescription, userInitiated: userInitiated)
            }
        }
    }

    func skipVersion(_ version: String) {
        settings.skippedUpdateVersion = version
        if availableRelease?.version == version {
            availableRelease = nil
            status = .upToDate(checkedAt: Date())
        }
    }

    private func finishNoReleases(userInitiated: Bool) {
        settings.lastUpdateCheckAt = Date()
        availableRelease = nil
        status = .noReleasesYet
    }

    private func finishError(_ message: String, userInitiated: Bool) {
        status = userInitiated ? .error(message) : .idle
    }

    private func finishSuccess(release: AppReleaseInfo, userInitiated: Bool) {
        settings.lastUpdateCheckAt = Date()

        if Self.isNewerVersion(release.version, than: currentVersion) {
            if !userInitiated && settings.skippedUpdateVersion == release.version {
                status = .upToDate(checkedAt: Date())
                return
            }
            availableRelease = release
            status = .updateAvailable(release)
            if userInitiated {
                onUpdateFoundInteractively?(release)
            } else {
                onUpdateFoundInBackground?(release)
            }
        } else {
            availableRelease = nil
            status = .upToDate(checkedAt: Date())
        }
    }

    // MARK: - SemVer Comparison

    static func normalizeVersion(_ raw: String) -> String {
        var v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.hasPrefix("v") || v.hasPrefix("V") {
            v.removeFirst()
        }
        if let dash = v.firstIndex(of: "-") {
            v = String(v[..<dash])
        }
        return v
    }

    static func isNewerVersion(_ candidate: String, than current: String) -> Bool {
        let a = normalizeVersion(candidate).split(separator: ".").map { Int($0) ?? 0 }
        let b = normalizeVersion(current).split(separator: ".").map { Int($0) ?? 0 }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }

    nonisolated static func isSafeGitHubURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else { return false }
        return host == "github.com" || host == "objects.githubusercontent.com" || host.hasSuffix(".githubusercontent.com")
    }

    private static func pickBestAssetURL(from assets: [GitHubAssetDTO]) -> URL? {
        #if arch(arm64)
        let archHints = ["arm64", "apple-silicon", "universal"]
        #else
        let archHints = ["x86_64", "intel", "universal"]
        #endif

        // Prefer matching-architecture .dmg or .zip from verified GitHub HTTPS hosts
        for hint in archHints {
            if let match = assets.first(where: {
                let name = $0.name.lowercased()
                return name.contains(hint) && (name.hasSuffix(".dmg") || name.hasSuffix(".zip"))
            }), let url = URL(string: match.browser_download_url), isSafeGitHubURL(url) {
                return url
            }
        }
        if let anyArchive = assets.first(where: {
            let name = $0.name.lowercased()
            return name.hasSuffix(".dmg") || name.hasSuffix(".zip")
        }), let url = URL(string: anyArchive.browser_download_url), isSafeGitHubURL(url) {
            return url
        }
        return nil
    }
}

private struct GitHubReleaseDTO: Decodable {
    let tag_name: String
    let name: String?
    let body: String?
    let html_url: String
    let published_at: String?
    let assets: [GitHubAssetDTO]
}

private struct GitHubAssetDTO: Decodable {
    let name: String
    let browser_download_url: String
}
