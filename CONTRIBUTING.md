# Contributing

## Build

Both apps are built from this folder. The Mac app needs a Mac, with the Command Line Tools or Xcode:

```bash
scripts/build-app.sh             # builds dist/Quorum.app
scripts/build-app.sh --debug     # a debug build, with the screen drawing and other debug variables
scripts/build-app.sh --install   # builds and copies Quorum.app to ~/Applications
scripts/package.sh               # builds dist/Quorum-<version>.dmg
```

With Xcode's license accepted (`sudo xcodebuild -license accept`) the build uses the macOS 27 SDK, otherwise the newest 26 SDK: SwiftUI's compiler plugin for 27 comes only with Xcode. The app runs on macOS 14.4 and later whichever SDK built it: `platforms` in `Package.swift` and `LSMinimumSystemVersion` in `Resources/Info.plist` say so, and `Sources/Quorum/OlderMacs.swift` holds what stands in for the parts of SwiftUI an older macOS does not have.

The first build downloads the voice activity and voiceprint models and checks them against their checksums.

Without a Mac at hand, push a branch and open a pull request: CI builds and tests the app on macOS, starts the same build on macOS 15, and attaches pictures of its screens from both, drawn from the sample meetings in `Tests/Demo`.

The iPhone app (iOS 26.1 and later) needs Xcode. Open `ios/Quorum.xcodeproj`, or:

```bash
scripts/ios.sh screens /tmp/ios-screens   # builds for the simulator and takes a picture of each page
scripts/ios.sh install <team>             # builds, signs and installs on the connected iPhone
```

Its own code is in `ios/App`, the Live Activity, the control and the widget are in `ios/Widgets`, and `ios/Shared` is in both. Everything else is shared: the project takes `QuorumCore` from `Package.swift` and a few files straight from `Sources/Quorum`. Do not copy files under `ios`. An app signed with a free Apple Account opens for seven days; install it again after that.

## Test

```bash
scripts/test.sh                   # all tests of QuorumCore
scripts/test.sh --filter <Suite>  # one suite
bun test ./Tests/Extension        # the browser extension in a real Chromium
```

The logic belongs in `QuorumCore`, where it can be tested. See the [architecture](docs/architecture.md).

## Screens

```bash
scripts/build-app.sh --debug
scripts/screens.sh /tmp/screens    # every screen, English and Vietnamese, light and dark
scripts/pictures.sh /tmp/screens   # the pictures in docs/images (needs ffmpeg)
```

Set `QUORUM_ROOT` to a temporary folder when you run a debug build yourself, so that your meetings stay untouched.

## Text and languages

Every text the user sees goes through `tr("English")`. The Vietnamese is in `Resources/Localization/vi.lproj/Localizable.strings`, sorted by key, with one `%@` for each interpolation. A test checks that no text of the app is missing.

To add a language, copy `Resources/Localization/vi.lproj` and translate the right-hand side.

## Code style

- Keep it simple, in the direction of Apple's own apps.
- Doc comments are short, plain English sentences that say why. No banners.
- Colours, spacing, radii and motion come from the tokens in `Sources/Quorum/Theme.swift`; honour Reduce Motion (`Motion.isReduced`).
- APIs newer than macOS 14.4 need `if #available`, or a stand-in in `OlderMacs.swift`.
- The accent colour is in `Resources/Assets.xcassets`. The Command Line Tools cannot compile it, so the result is kept as `Resources/Assets.car`; make it again with Xcode's `actool` after a change.
- `QuorumCore` is in Swift 6 mode, the app in Swift 5 mode.
- Files saved by older versions must still decode.
- Replace, do not keep both: remove what a change makes obsolete.

## Releasing

1. Set `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist`.
2. Move the "Unreleased" part of [CHANGELOG.md](CHANGELOG.md) under the new version.
3. Push a tag `v<version>`. It must match the version in the plist.

The `Release` workflow tests, packs the DMG and publishes `Quorum.dmg` and `Quorum.dmg.sha256` as a GitHub release.
