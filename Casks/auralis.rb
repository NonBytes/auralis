cask "auralis" do
  version "1.8.3"
  sha256 "f1622a05afea11f6c7cc521ad7523f38ecae8e6525a2c5865ea4c52c1441b519"

  url "https://github.com/NonBytes/auralis/releases/download/v#{version}/Auralis-#{version}-arm64.zip"
  name "Auralis"
  desc "Native macOS 64-bit Hi-Fi Music Hub & System-Wide Audio DSP Studio"
  homepage "https://github.com/NonBytes/auralis"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sonoma
  depends_on arch: :arm64

  app "Auralis.app"

  postflight_steps do
    run "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "{{appdir}}/Auralis.app"]
  end

  zap trash: [
    "~/Library/Application Support/Auralis",
    "~/Library/Caches/com.nonbytes.auralis",
    "~/Library/Preferences/com.nonbytes.auralis.plist",
    "~/Library/WebKit/com.nonbytes.auralis",
  ]

  caveats <<~EOS
    Auralis is currently ad-hoc signed (without an Apple Developer ID notarization).
    On first launch, Auralis will show a Permissions screen to guide you through granting
    macOS System Audio Recording access for the 64-bit PEQ & Spatial Audio DSP engine.

    Optional (for TIDAL Desktop song title, artwork & transport controls):
      brew tap ungive/media-control && brew trust ungive/media-control && brew install media-control
    Turn off Exclusive Mode in TIDAL settings for 64-bit DSP, and optionally grant
    Accessibility inside the TIDAL helper popover for seamless background switching.
  EOS
end
