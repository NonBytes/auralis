# Contributing to Auralis

Thanks for contributing to **Auralis**. Auralis is a native macOS app built with Swift, AppKit, SwiftUI, CoreAudio, and Accelerate with **zero third-party package dependencies**.

## Local Development

Requirements: macOS 14.2+ (Apple Silicon recommended) and Xcode Command Line Tools.

```bash
# Run unit tests (PEQ parser, DSP math, FIR unity gain, AutoEQMatcher, Cloud Sync, lyrics, stats, URL scheme, sample-rate matching)
swift test

# Build release bundle at dist/Auralis.app
./scripts/build-app.sh

# Build, install to /Applications/Auralis.app, and launch
./scripts/build-app.sh --install --open
```

Pull requests and pushes to `main` automatically run `swift test` and `swift build` via [`.github/workflows/ci.yml`](.github/workflows/ci.yml).

## Guidelines

- Keep the project **zero-dependency** (Apple system frameworks only).
- Avoid blocking or allocating memory on the CoreAudio real-time audio thread.
- Add or update unit tests in [`Tests/AuralisTests/`](Tests/AuralisTests/) for non-UI logic changes.
- Do not open public issues for security vulnerabilities — see [SECURITY.md](SECURITY.md).

## Releasing a New Version (Maintainers)

1. Ensure `main` is up to date and CI passes, then push an annotated Git tag matching the new version (for example `v1.7.0`):
   ```bash
   git tag -a vX.Y.Z -m "Auralis vX.Y.Z"
   git push origin vX.Y.Z
   ```
2. [`.github/workflows/release.yml`](.github/workflows/release.yml) runs automatically on `macos-latest` (`macos-26`) to:
   - Build and ad-hoc sign `Auralis.app` (`arm64`)
   - Upload `.zip`, `.dmg`, and `SHA256SUMS.txt` to GitHub Releases
   - Update [`VERSION`](VERSION) and [`Casks/auralis.rb`](Casks/auralis.rb) (including the matching `sha256`) on `main`

   *(Do not edit `VERSION` or `Casks/auralis.rb` manually or re-upload local release assets — ad-hoc signatures are not byte-reproducible across builds, so racing CI causes Homebrew `sha256` mismatches.)*

3. For **local packaging tests only** (without publishing):
   ```bash
   ./scripts/release.sh X.Y.Z
   ```

## Documentation

When changing user-facing features, API endpoints, URL scheme routes, or shortcuts, keep [`README.md`](README.md) concise and update the corresponding file under [`docs/`](docs/FEATURES.md) (`FEATURES.md`, `API.md`, `SHORTCUTS.md`).
