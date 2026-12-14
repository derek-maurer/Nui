# Nui

A native client for self-hosted and hosted AI backends — Open WebUI, Hermes,
OpenAI-compatible servers, Ollama, and OpenRouter. Built with SwiftUI for Apple
platforms and Kotlin/Compose for Android.

![Nui for macOS](assets/screenshots/macos-workspace-dark.png)

| App | Path | Stack |
| --- | --- | --- |
| Nui Apple | [`apple/`](apple/) | SwiftUI for macOS, iPhone, iPad, and iPhone Duo |
| Nui Android | [`android/`](android/) | Kotlin + Jetpack Compose |

## Screenshots

### macOS

| Dark | Light |
| --- | --- |
| <img src="assets/screenshots/macos-workspace-dark.png" width="440" alt="macOS workspace, dark"> | <img src="assets/screenshots/macos-workspace-light.png" width="440" alt="macOS workspace, light"> |

| New chat | Models |
| --- | --- |
| <img src="assets/screenshots/macos-empty-dark.png" width="440" alt="New chat"> | <img src="assets/screenshots/macos-model-picker-dark.png" width="290" alt="Model picker"> |

| Notes | Automations |
| --- | --- |
| <img src="assets/screenshots/macos-notes-dark.png" width="440" alt="Notes"> | <img src="assets/screenshots/macos-automations-dark.png" width="440" alt="Automations"> |

| Attachments | Read aloud |
| --- | --- |
| <img src="assets/screenshots/macos-attachments-dark.png" width="440" alt="Attachments"> | <img src="assets/screenshots/macos-read-aloud-dark.png" width="440" alt="Read aloud"> |

| Settings | New connection |
| --- | --- |
| <img src="assets/screenshots/macos-settings-dark.png" width="290" alt="Settings"> | <img src="assets/screenshots/macos-connection-light.png" width="380" alt="New connection"> |

### iPhone and iPad

| iPhone dark | iPhone light | iPad |
| --- | --- | --- |
| <img src="assets/screenshots/iphone-workspace-dark.png" width="220" alt="iPhone, dark"> | <img src="assets/screenshots/iphone-workspace-light.png" width="220" alt="iPhone, light"> | <img src="assets/screenshots/ipad-workspace-dark.png" width="330" alt="iPad"> |

## Features

**Backends**

- Open WebUI: password sign-in, session validation, model discovery, and Socket.IO
  with an SSE fallback for streaming turns
- Hermes Responses and the Hermes Desktop Gateway: contract/status discovery,
  ticket or token auth, JSON-RPC sessions, reconnect and resume, jobs, and MCP
- OpenAI-compatible servers, OpenRouter, and Ollama, including native NDJSON
  streaming and tool calling
- Direct MCP over Streamable HTTP with OAuth/PKCE discovery, registration, and
  secure grant storage
- Backend administration for hosted tools/MCP grants, Ollama model lifecycle, and
  Hermes jobs

**Chat**

- Native Markdown: headings, lists, tables, quotes, code, links, and bare URLs
- Reasoning disclosure, tool/status history, and citation chips with a sources sheet
- Image and document attachments, clipboard paste, inline thumbnails, and upload
- Stop, retry, queued sends, AskUser cards, and tool-approval cards
- Conversation search, pin, rename, clone, archive, share, delete, and folders
- Notes with autosave, pinning, and Markdown preview
- Automations with schedules, destinations, and run history

**Voice**

- On-device and server speech recognition, server and device read-aloud
- Hands-free listen → chat → speak → rearm loop with mute, pause, and stop
- Realtime voice calls with a 24 kHz PCM bridge, call UI, and a Live Activity
- Animated dictation scope driven by input level

**Platform**

- Apple: macOS, iOS, iPadOS, iPhone Duo; Share Extension, widgets, App Intents,
  deep links, and an Option-Space Quick Chat panel
- Android: Material 3 adaptive shell, share intents, launcher shortcuts, a voice
  tile, and a floating two-row composer
- Keychain/Keystore credential storage with redacted logs
- Light and dark appearance, adjustable text size, and accessibility labels

## Build and run

### Apple

Requirements: Xcode 27.1 or later, iOS/iPadOS 17+ and macOS 14+. `Nui.xcodeproj`
is checked in; XcodeGen is only needed when `project.yml` changes.

```bash
open apple/Nui.xcworkspace
```

Set your Apple Developer team in **Signing & Capabilities** before running on a
device. The project ships without a team identifier.

```bash
# Core package
swift test --package-path apple/Packages/NuiCore

# macOS
xcodebuild -project apple/Nui.xcodeproj -scheme Nui-macOS \
  -configuration Debug -destination 'platform=macOS' build

# iPhone simulator
xcodebuild -project apple/Nui.xcodeproj -scheme Nui-iOS \
  -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test

# macOS UI smoke test
xcodebuild -project apple/Nui.xcodeproj -scheme Nui-macOS \
  -destination 'platform=macOS' test
```

Regenerate the project after editing `project.yml`:

```bash
cd apple && xcodegen generate
```

### Android

Requirements: JDK 17 and the Gradle wrapper (8.13). The app uses AGP 8.9.2,
Kotlin 2.1.20, Compose BOM 2025.12.00, `compileSdk` 36, and `minSdk` 24.

```bash
cd android
./gradlew :core:test :contract-tests:test :app:testDebugUnitTest \
  :app:assembleDebug :app:lint

# Requires a booted emulator or device
./gradlew :app:connectedDebugAndroidTest

# Release identity and secret policy (no keys required)
./ci/verify-native-policy.sh
```

The debug APK is written to
`android/app/build/outputs/apk/debug/app-debug.apk`.

## Release

macOS archives, Developer ID-signs with the hardened runtime, verifies the
universal binary, notarizes, and staples:

```bash
NUI_TEAM_ID=... NUI_NOTARY_APPLE_ID=... NUI_NOTARY_PASSWORD=... \
  ./apple/Scripts/release-macos.sh
```

Use `NUI_SKIP_NOTARIZE=1` to validate signing locally.

Android release builds require upload signing from the environment and fail
configuration if a value is missing:

```bash
export NUI_UPLOAD_STORE_FILE=/secure/path/upload.jks
export NUI_UPLOAD_STORE_PASSWORD=...
export NUI_UPLOAD_KEY_ALIAS=...
export NUI_UPLOAD_KEY_PASSWORD=...
cd android && ./gradlew :app:assembleRelease :app:bundleRelease
```

Keystores are never committed; the release key must not be the Android debug
certificate.

## Repository layout

```
Nui/
├── apple/       # SwiftUI app (iOS, iPadOS, macOS) and NuiCore package
├── android/     # Kotlin/Compose app, core, and contract tests
├── assets/      # Logo and screenshots
└── README.md
```

## Third-party notices

The dictation scope and the voice-call Live Activity are adapted from
[`anomalyco/opencode-mobile`](https://github.com/anomalyco/opencode-mobile) under
the MIT License. See
[`apple/App/Features/Voice/DictationScope/NOTICE.md`](apple/App/Features/Voice/DictationScope/NOTICE.md)
and [`apple/App/Features/Voice/NOTICE-voice-call.md`](apple/App/Features/Voice/NOTICE-voice-call.md).
