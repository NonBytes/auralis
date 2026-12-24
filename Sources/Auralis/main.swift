import AppKit

/// One-time migration of UserDefaults (PEQ profiles, device bindings, shortcuts, settings, lyrics offsets)
/// from the legacy pre-rebrand bundle ID (`com.nonbytes.youtube-music-desktop`) into `com.nonbytes.auralis`.
private func migrateLegacyDefaultsIfNeeded() {
    let current = UserDefaults.standard
    let migrationKey = "auralisMigratedFromLegacyBundleV1"
    guard !current.bool(forKey: migrationKey) else { return }

    let legacyDomain = "com.nonbytes.youtube-music-desktop"
    if Bundle.main.bundleIdentifier != legacyDomain,
       let legacyDict = current.persistentDomain(forName: legacyDomain),
       !legacyDict.isEmpty {
        for (key, value) in legacyDict {
            // Re-run Permissions onboarding cleanly for the new Bundle ID
            if key == "audioCapturePermissionConfirmed" || key == "audioCapturePermissionFingerprint" {
                continue
            }
            if current.object(forKey: key) == nil {
                current.set(value, forKey: key)
            }
        }
    }
    current.set(true, forKey: migrationKey)
}

MainActor.assumeIsolated {
    migrateLegacyDefaultsIfNeeded()
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
