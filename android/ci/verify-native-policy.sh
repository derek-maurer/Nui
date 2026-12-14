#!/usr/bin/env bash
# Release-identity and secret policy checks for the native Android app.
# Full merged-manifest/transport checks live in the platform acceptance gate.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() {
    echo "verify-native-policy: $*" >&2
    exit 1
}

grep -q 'namespace = "com.morphdev.OpenNativeUI"' app/build.gradle.kts \
    || fail "namespace must be com.morphdev.OpenNativeUI"
grep -q 'applicationId = "com.morphdev.OpenNativeUI"' app/build.gradle.kts \
    || fail "applicationId must match the legacy app: com.morphdev.OpenNativeUI"

if grep -RInE --include='*.kts' --include='*.gradle' 'storePassword[[:space:]]*=[[:space:]]*"' app core contract-tests >/dev/null; then
    fail "signing passwords must come from environment providers, not literals"
fi

if find . -path './build' -prune -o \
    \( -name '*.jks' -o -name '*.keystore' -o -name '*.p12' -o -name '*.pem' \) \
    -print | grep -q .; then
    fail "keystores/keys must not be committed"
fi

grep -q 'android:targetPackage="com.morphdev.OpenNativeUI"' app/src/main/res/xml/shortcuts.xml \
    || fail "static shortcuts must target the app package"
grep -q 'android:targetClass="com.morphdev.OpenNativeUI.MainActivity"' app/src/main/res/xml/shortcuts.xml \
    || fail "static shortcuts must target MainActivity"

if grep -RInE --include='*.kt' 'com\.morphdev\.nui' app/src/main core/src/main >/dev/null; then
    fail "old lowercase package still referenced in production sources"
fi

echo "verify-native-policy: ok"
