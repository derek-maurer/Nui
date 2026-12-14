# Contributing to Nui

Thanks for your interest in improving Nui! Bug reports, fixes, documentation
improvements, and feature proposals are welcome.

## Ground rules

- Be respectful and follow our [Code of Conduct](CODE_OF_CONDUCT.md).
- Report security issues privately as described in [SECURITY.md](SECURITY.md).
- Open an issue before starting a large feature or refactor so the approach can
  be discussed first.
- Nui has Apple and Android clients. For user-visible changes, update both
  clients where practical or note the platform difference in the PR.

## Development setup

### Apple

Requirements: Xcode 27.1 or later, macOS 14+, and iOS/iPadOS 17+ deployment
targets. `Nui.xcodeproj` is checked in; run XcodeGen after editing `project.yml`:

```bash
cd apple && xcodegen generate
```

Core package tests:

```bash
swift test --package-path apple/Packages/NuiCore
```

For local macOS builds, sign with your Apple Development team rather than ad-hoc
signing (or pass `DEVELOPMENT_TEAM=<TEAM_ID>` to `xcodebuild`). macOS ties
Keychain access to the code signature, so ad-hoc rebuilds can lose access to
saved connections even though preferences and local data persist. Do not rename
the stable storage identifiers (`com.morphdev.nui.preferences`,
`com.morphdev.nui.native-secrets`, `~/Library/Application Support/Nui`) without
adding a migration.

### Android

Requirements: JDK 17 and the Gradle wrapper (Gradle 8.13, AGP 8.9.2, Kotlin
2.1.20).

```bash
cd android
./gradlew :core:test :contract-tests:test :app:testDebugUnitTest :app:assembleDebug :app:lint
./ci/verify-native-policy.sh
```

### UI test mock server

The Apple UI tests talk to a local mock Open WebUI server on
`http://127.0.0.1:8765`. It requires Node.js 20+:

```bash
npm install
npm run mock:openwebui
```

Leave the mock server running in a separate terminal while running the UI tests
from Xcode or `xcodebuild`. Set `PORT` to change the port (and update the URL in
the tests if you do).

## Submitting changes

1. Create a focused branch from `main`.
2. Make your change and add or update tests.
3. Run the relevant tests and `./ci/verify-native-policy.sh` for Android changes.
4. Update `README.md`, `THIRD_PARTY_NOTICES.md`, or the privacy manifests if your
   change affects setup, dependencies, data handling, or permissions.
5. Open a pull request using the template and describe how you tested it. Include
   screenshots or recordings for UI changes.

Keep commits focused and use clear, imperative commit messages.

## Licensing

By contributing, you agree that your contributions are licensed under the
[MIT License](LICENSE) and that you have the right to submit them. Do not add
third-party code or assets without updating
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and including the applicable
license text.
