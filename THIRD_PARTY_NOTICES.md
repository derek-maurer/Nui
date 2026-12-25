# Third-party notices

Nui is licensed under the [MIT License](LICENSE). It also includes or depends on
the following third-party software. Versions match the declarations in
`apple/Packages/NuiCore/Package.swift`, `Package.resolved`, the Android Gradle
build files, and `package.json`; transitive dependencies remain under their own
licenses.

## Adapted source code

The dictation scope and the voice-call Live Activity are adapted from
[`anomalyco/opencode-mobile`](https://github.com/anomalyco/opencode-mobile)
under the MIT License. The Android dot scope and streaming dictation engine
are adapted from
[`anomalyco/opencode-android`](https://github.com/anomalyco/opencode-android)
under the MIT License. The full notices and license text are in:

- [`apple/App/Features/Voice/DictationScope/NOTICE.md`](apple/App/Features/Voice/DictationScope/NOTICE.md)
- [`apple/App/Features/Voice/NOTICE-voice-call.md`](apple/App/Features/Voice/NOTICE-voice-call.md)
- [`android/NOTICE-opencode-android.md`](android/NOTICE-opencode-android.md)

## Apple app (Swift)

| Component | Version | License | Source |
| --- | --- | --- | --- |
| swift-markdown | 0.9.0 | Apache-2.0 (with Swift runtime library exception) | https://github.com/swiftlang/swift-markdown |
| swift-cmark | 0.9.0 | BSD-2-Clause (with MIT portions) | https://github.com/swiftlang/swift-cmark |

**swift-markdown** — Copyright (c) 2021 Apple Inc. and the Swift project
authors. Licensed under the Apache License, Version 2.0 (text in
[`LICENSES/Apache-2.0.txt`](LICENSES/Apache-2.0.txt)). The upstream NOTICE also
covers Swift Argument Parser (Apache-2.0) and a derivation of cmark-gfm
(BSD-2-Clause). The Swift runtime library exception permits redistributing
compiled binaries incorporating portions of Swift without the attribution
requirements of Sections 4(a), 4(b), and 4(d).

**swift-cmark** — Copyright (c) 2014 John MacFarlane. All rights reserved.
Redistribution and use in source and binary forms, with or without modification,
are permitted provided that the following conditions are met:

- Redistributions of source code must retain the above copyright notice, this
  list of conditions and the following disclaimer.
- Redistributions in binary form must reproduce the above copyright notice,
  this list of conditions and the following disclaimer in the documentation
  and/or other materials provided with the distribution.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR
ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON
ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

swift-cmark also contains portions derived from cmark-gfm and houdini (MIT,
Copyright (c) 2012 GitHub, Inc. and Copyright (C) 2012 Vicent Martí), utf8proc
(MIT, Copyright (C) 2009 Public Software Group e. V.), and a normalization
script (MIT, Copyright (c) 2013 Karl Dubost). See the upstream `COPYING` file
for the complete texts.

## Android app (Kotlin)

Runtime dependencies:

| Component | Version | License | Source |
| --- | --- | --- | --- |
| Kotlin / kotlinx-coroutines | 2.1.20 / 1.10.2 | Apache-2.0 | https://github.com/Kotlin/kotlinx.coroutines |
| kotlinx-serialization-json | 1.7.3 | Apache-2.0 | https://github.com/Kotlin/kotlinx.serialization |
| OkHttp | 4.12.0 | Apache-2.0 | https://square.github.io/okhttp/ |
| AndroidX Compose BOM / Material 3 | 2025.12.00 | Apache-2.0 | https://developer.android.com/jetpack/compose |
| AndroidX Activity Compose | 1.9.0 | Apache-2.0 | https://developer.android.com/jetpack/androidx/releases/activity |
| AndroidX Lifecycle | 2.9.4 | Apache-2.0 | https://developer.android.com/jetpack/androidx/releases/lifecycle |
| AndroidX Core KTX | 1.18.0 | Apache-2.0 | https://developer.android.com/jetpack/androidx/releases/core |
| AndroidX Room | 2.7.2 | Apache-2.0 | https://developer.android.com/jetpack/androidx/releases/room |
| JetBrains markdown | 0.7.3 | Apache-2.0 | https://github.com/JetBrains/markdown |
| Coil | 2.7.0 | Apache-2.0 | https://coil-kt.github.io/coil/ |

Test-only dependencies (not shipped in app binaries):

| Component | Version | License | Source |
| --- | --- | --- | --- |
| JUnit 4 | 4.13.2 | Eclipse Public License 1.0 | https://junit.org/junit4/ |
| OkHttp MockWebServer | 4.12.0 | Apache-2.0 | https://square.github.io/okhttp/ |
| kotlinx-coroutines-test | 1.10.2 | Apache-2.0 | https://github.com/Kotlin/kotlinx.coroutines |
| AndroidX Test / Espresso | 1.3.0 / 3.7.0 | Apache-2.0 | https://developer.android.com/jetpack/androidx/releases/test |

## Development tooling

| Component | Version | License | Source |
| --- | --- | --- | --- |
| ws (mock Open WebUI server for UI tests) | 8.23.2 | MIT | https://github.com/websockets/ws |

The Apache License, Version 2.0 text is included in
[`LICENSES/Apache-2.0.txt`](LICENSES/Apache-2.0.txt). Other license texts are
available from the upstream projects linked above.
