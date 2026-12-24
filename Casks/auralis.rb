cask "auralis" do
  version "1.1.0"
  sha256 "3be4e089a02f13e8c06fd97a485f71aead35178a6d1b0e6475488a473ef8323a"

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
  EOS
end
