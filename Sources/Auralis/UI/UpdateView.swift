import AppKit
import SwiftUI

@MainActor
final class UpdateWindowController: NSWindowController, NSWindowDelegate {
    private let updateService: UpdateCheckService
    private let makeRootView: () -> UpdateView

    init(updateService: UpdateCheckService) {
        self.updateService = updateService
        var closeHandler: (() -> Void)?
        self.makeRootView = {
            UpdateView(
                updateService: updateService,
                onClose: { closeHandler?() }
            )
        }

        let window = EscClosableWindow(
            contentRect: NSRect(x: 0, y: 0, width: 490, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Software Update — Auralis"
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self

        closeHandler = { [weak self] in
            self?.closeWindow()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showAndCheck(triggerCheck: Bool = true) {
        if let window = window, window.contentViewController == nil {
            window.setContentViewControllerPreservingFrame(NSHostingController(rootView: makeRootView()))
        }
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if triggerCheck {
            updateService.checkForUpdates(userInitiated: true)
        }
    }

    func closeWindow() {
        window?.orderOut(nil)
        window?.setContentViewControllerPreservingFrame(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window?.setContentViewControllerPreservingFrame(nil)
    }
}

struct UpdateView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var updateService: UpdateCheckService
    let onClose: () -> Void

    @State private var copiedBrewCmd = false

    private let brewUpgradeCmd = "brew upgrade --cask auralis"

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [YTMTheme.red, Color(red: 0.72, green: 0.04, blue: 0.22)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 42, height: 42)
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Auralis Software Update")
                        .font(.system(size: 16, weight: .bold))
                    Text("Current version: v\(updateService.currentVersion) (Build \(updateService.buildNumber))")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 16)

            Divider().opacity(0.45)

            // Main Content
            VStack(alignment: .leading, spacing: 14) {
                switch updateService.status {
                case .idle, .checking:
                    YTMCard(padding: 20) {
                        HStack(spacing: 12) {
                            ProgressView()
                                .controlSize(.small)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Checking GitHub Releases…")
                                    .font(.system(size: 13, weight: .semibold))
                                Text("github.com/\(updateService.githubRepo)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }

                case .upToDate:
                    YTMCard(padding: 20) {
                        HStack(spacing: 12) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 26))
                                .foregroundStyle(YTMTheme.green)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("You’re up to date!")
                                    .font(.system(size: 14, weight: .bold))
                                Text("Auralis v\(updateService.currentVersion) is the latest version available.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }

                case .noReleasesYet:
                    YTMCard(padding: 20) {
                        HStack(spacing: 12) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 24))
                                .foregroundStyle(YTMTheme.red)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("No GitHub Releases Published Yet")
                                    .font(.system(size: 13.5, weight: .bold))
                                Text("Running local build v\(updateService.currentVersion). Once you publish a release on github.com/\(updateService.githubRepo), updates will appear here automatically.")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                        }
                    }

                case .error(let msg):
                    YTMCard(padding: 18) {
                        HStack(spacing: 12) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 24))
                                .foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Couldn’t Check for Updates")
                                    .font(.system(size: 13.5, weight: .bold))
                                Text(msg)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                        }
                    }

                case .updateAvailable(let release):
                    YTMCard(padding: 14) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(release.title)
                                    .font(.system(size: 14, weight: .bold))
                                Spacer()
                                Text("v\(updateService.currentVersion) → v\(release.version)")
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 3)
                                    .background(YTMTheme.red)
                                    .clipShape(Capsule())
                            }

                            Divider().opacity(0.35)

                            ScrollView {
                                Text(release.notes)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.primary.opacity(0.9))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            .frame(maxHeight: 135)
                        }
                    }

                    // Homebrew upgrade helper strip
                    YTMCard(padding: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "terminal.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(YTMTheme.red)
                            Text(brewUpgradeCmd)
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                            Spacer()
                            YTMPillButton(
                                title: copiedBrewCmd ? "Copied!" : "Copy Brew Cmd",
                                icon: copiedBrewCmd ? "checkmark" : "doc.on.doc",
                                height: 24
                            ) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(brewUpgradeCmd, forType: .string)
                                copiedBrewCmd = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { copiedBrewCmd = false }
                            }
                        }
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(18)

            Divider().opacity(0.45)

            // Footer
            HStack(spacing: 8) {
                if case .updateAvailable(let release) = updateService.status {
                    YTMPillButton(title: "Skip v\(release.version)", icon: nil, height: 28) {
                        updateService.skipVersion(release.version)
                        onClose()
                    }
                    YTMPillButton(title: "Release Notes", icon: "safari", height: 28) {
                        NSWorkspace.shared.open(release.releaseURL)
                    }
                    Spacer()
                    YTMPillButton(title: "Download Update", icon: "arrow.down.circle.fill", isAccent: true, height: 28) {
                        NSWorkspace.shared.open(release.downloadURL)
                        onClose()
                    }
                } else {
                    YTMPillButton(title: "GitHub Releases", icon: "safari", height: 28) {
                        NSWorkspace.shared.open(updateService.releasesPageURL)
                    }
                    Spacer()
                    YTMPillButton(title: "Check Again", icon: "arrow.clockwise", height: 28) {
                        updateService.checkForUpdates(userInitiated: true)
                    }
                    .disabled(updateService.status == .checking)
                    YTMPillButton(title: "Done", icon: nil, isAccent: true, height: 28) {
                        onClose()
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: 490, height: 420)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
    }
}
