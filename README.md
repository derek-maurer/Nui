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

| Voice mode | Settings |
| --- | --- |
| <img src="assets/screenshots/macos-voice-mode-dark.png" width="440" alt="Hands-free voice mode"> | <img src="assets/screenshots/macos-settings-dark.png" width="290" alt="Settings"> |

| New connection |
| --- |
| <img src="assets/screenshots/macos-connection-light.png" width="380" alt="New connection"> |

### iPhone and iPad

| iPhone dark | iPhone light | iPad |
| --- | --- | --- |
| <img src="assets/screenshots/iphone-workspace-dark.png" width="220" alt="iPhone, dark"> | <img src="assets/screenshots/iphone-workspace-light.png" width="220" alt="iPhone, light"> | <img src="assets/screenshots/ipad-workspace-dark.png" width="330" alt="iPad"> |

| Voice mode | Hold to send & speak |
| --- | --- |
| <img src="assets/screenshots/iphone-voice-mode-dark.png" width="230" alt="Hands-free voice mode on iPhone"> | <img src="assets/screenshots/iphone-hold-to-send-speak-dark.png" width="230" alt="Hold-to-talk dictation with Send and Send & speak actions"> |

## Features

**Backends**

- Open WebUI: password sign-in, renewable native sessions that refresh
  automatically, model discovery, and Socket.IO with an SSE fallback for
  streaming turns
- Open WebUI read-state sync: unread dots, folder unread badges, active-turn
  indicators, and mark-as-read updates shared live with the website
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
- Synced unread dots and folder unread-count badges matching the website, with
  primary-accent indicators and live updates from other sessions
- Notes with autosave, pinning, and Markdown preview
- Automations with schedules, destinations, and run history

**Voice**

- Hold-to-talk dictation with live streaming transcript, dot-matrix waveform,
  and floating **Send** and **Send & speak** actions above the mic
- **Send & speak** speaks the reply once without changing the saved auto-speak
  preference; quick-tap dictation keeps the toggle bar with stop, cancel, and
  send
- On-device and server speech recognition, plus Open WebUI server TTS and
  on-device read-aloud
- Unified read-aloud playback with chunked streaming, floating pause/resume/stop
  controls, Now Playing, and lock-screen remote controls
- Hands-free voice mode with the listen → chat → speak → rearm loop, status pill,
  waveform field, mute, interrupt, retry, and end controls
- Realtime voice calls with a 24 kHz PCM bridge, call dock, tool-approval handoff,
  minimize/restore, and an iOS Live Activity
- Animated dictation scope driven by input level, with optional auto-speak for
  dictation replies

**Platform**

- Apple: macOS, iOS, iPadOS, iPhone Duo; Share Extension, home-screen and
  Lock Screen widgets, App Intents, deep links, Live Activities, and an
  Option-Space Quick Chat panel
- Android: Material 3 adaptive shell, share intents, launcher shortcuts, a voice
  tile, and a floating two-row composer with matching voice and dictation flows
- Keychain/Keystore credential storage with redacted logs
- Light and dark appearance, adjustable text size, and accessibility labels
  across the voice, dictation, and conversation-list controls

## Usage

Build and launch either app, then add a connection:

1. Open **Set up connection** and choose a backend type (Open WebUI, Hermes,
   Hermes Gateway, OpenAI-compatible server, OpenRouter, or Ollama).
2. Enter the base URL of your server, sign in or supply the API key/bearer token
   the backend expects, and save.
3. Pick a model and start chatting. Conversations, folders, notes, automations,
   and voice preferences stay on the device; credentials are stored in the Apple
   Keychain or Android Keystore.

Prebuilt binaries are not currently published; build from source with the
instructions below.

## Security and privacy

- Nui ships no first-party analytics or crash-reporting SDKs. Requests go only
  to the backends and MCP servers you configure, plus the provider endpoints
  those servers use.
- Credentials are stored in Keychain (Apple) or Keystore-backed storage
  (Android), and diagnostic logs redact sensitive values.
- Apple preferences live in the fixed defaults suite
  `com.morphdev.nui.preferences`, local data in `~/Library/Application Support/Nui`,
  and Keychain items under the service `com.morphdev.nui.native-secrets` (or the
  Android app's private storage). These identities are stable across app
  replacements and updates; existing builds migrate preferences and Keychain
  items from the legacy standard defaults domain into these fixed identities.
- Apple apps allow local networking through App Transport Security for
  self-hosted servers; remote requests use HTTPS by default.
- Android permits cleartext HTTP in
  `android/app/src/main/res/xml/network_security_config.xml` because self-hosted
  backends often run over plain HTTP on a LAN or loopback address. Prefer
  `https://` when your server supports it; forks that only use HTTPS can tighten
  that file.
- Report vulnerabilities privately using the process in
  [SECURITY.md](SECURITY.md).

## Build and run

### Apple

Requirements: Xcode 27.1 or later, iOS/iPadOS 17+ and macOS 14+. `Nui.xcodeproj`
is checked in; XcodeGen is only needed when `project.yml` changes.

```bash
open apple/Nui.xcworkspace
```

Set your Apple Developer team in **Signing & Capabilities** before running on a
device. The project ships without a team identifier. The checked-in bundle
identifiers are `com.morphdev.OpenNativeUI` (and its extension/test suffixes)
with the App Group `group.com.morphdev.OpenNativeUI`; if your team cannot use
them, change the identifiers in `project.yml` and regenerate the project.

For local macOS builds, sign with a stable Apple Development team (or pass
`DEVELOPMENT_TEAM=<TEAM_ID>` to `xcodebuild`) instead of relying on ad-hoc
signing. macOS binds Keychain items to the app's code signature, so rebuilding
an ad-hoc-signed app changes its identity and can hide previously saved
credentials. The release script signs with a stable Developer ID, so distributed
app replacements keep access to saved settings and credentials.

```bash
# Core package (no mock server needed)
swift test --package-path apple/Packages/NuiCore

# macOS build
xcodebuild -project apple/Nui.xcodeproj -scheme Nui-macOS \
  -configuration Debug -destination 'platform=macOS' build
```

The UI tests (iPhone simulator test and macOS smoke test) connect to a local
mock Open WebUI server on `http://127.0.0.1:8765`. UI-test and snapshot runs
use isolated preferences, Keychain services, and Application Support folders so
they never modify the settings of the installed app. The mock server requires
Node.js 20+; install its dependencies and leave it running in a separate
terminal:

```bash
npm install
npm run mock:openwebui
```

Then run the UI tests:

```bash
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

The Android application ID and namespace are `com.morphdev.nui`; update
`android/app/build.gradle.kts` and the policy script if you fork under a
different identity.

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
├── apple/          # SwiftUI app (iOS, iPadOS, macOS) and NuiCore package
├── android/        # Kotlin/Compose app, core, and contract tests
├── assets/         # Logo and screenshots
├── .github/        # Issue and pull request templates
├── package.json    # Mock server tooling for Apple UI tests
├── LICENSE
└── README.md
```

## Third-party notices

See [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) for the full list of
third-party components and licenses. In particular, the dictation scope and the
voice-call Live Activity are adapted from
[`anomalyco/opencode-mobile`](https://github.com/anomalyco/opencode-mobile) under
the MIT License. See
[`apple/App/Features/Voice/DictationScope/NOTICE.md`](apple/App/Features/Voice/DictationScope/NOTICE.md)
and [`apple/App/Features/Voice/NOTICE-voice-call.md`](apple/App/Features/Voice/NOTICE-voice-call.md).

## Contributing

Contributions are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) for setup and
test instructions, and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) for community
expectations. Report security issues privately as described in
[SECURITY.md](SECURITY.md).

## License

Nui is released under the [MIT License](LICENSE).
