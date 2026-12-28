#!/usr/bin/env bash
# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

# Sign Indora.app, package into Indora-<version>-macos-universal.dmg,
# and optionally notarize & staple via Apple notarytool.
#
# Usage: packaging/macos/package_and_sign.sh <version> [app_path] [output_dir]
#
# Optional signing environment variables:
#   MACOS_CERT_P12_BASE64   Base64-encoded Developer ID Application .p12
#   MACOS_CERT_PASSWORD     Password for the .p12 certificate
# Optional notarization environment variables (requires signing):
#   APPLE_API_KEY_P8_BASE64 Base64-encoded App Store Connect API .p8 key
#   APPLE_API_KEY_ID        App Store Connect API Key ID
#   APPLE_API_ISSUER_ID     App Store Connect Issuer UUID
set -euo pipefail

VERSION="${1:?Usage: package_and_sign.sh <version> [app_path] [output_dir]}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
APP_PATH="${2:-$ROOT/build/macos/Indora.app}"
OUTPUT_DIR="${3:-$ROOT/dist}"
ENTITLEMENTS="$ROOT/packaging/macos/entitlements.plist"

if [[ ! -d "$APP_PATH" ]]; then
    echo "App bundle not found: $APP_PATH" >&2
    exit 1
fi

TMP_DIR="$(mktemp -d)"
KEYCHAIN_PATH=""
cleanup() {
    if [[ -n "$KEYCHAIN_PATH" && -f "$KEYCHAIN_PATH" ]]; then
        security delete-keychain "$KEYCHAIN_PATH" >/dev/null 2>&1 || true
    fi
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

# Ensure the universal GDExtension dylib is present inside Contents/Frameworks.
FRAMEWORKS_DIR="$APP_PATH/Contents/Frameworks"
mkdir -p "$FRAMEWORKS_DIR"
if [[ ! -f "$FRAMEWORKS_DIR/libindora_native.dylib" && -f "$ROOT/native/target/release/libindora_native.dylib" ]]; then
    cp "$ROOT/native/target/release/libindora_native.dylib" "$FRAMEWORKS_DIR/libindora_native.dylib"
fi

if [[ -f "$FRAMEWORKS_DIR/libindora_native.dylib" ]]; then
    echo "GDExtension architectures:"
    lipo -info "$FRAMEWORKS_DIR/libindora_native.dylib"
fi

SIGN_IDENTITY=""
if [[ -n "${MACOS_CERT_P12_BASE64:-}" ]]; then
    : "${MACOS_CERT_PASSWORD:?MACOS_CERT_PASSWORD is required when MACOS_CERT_P12_BASE64 is set}"
    KEYCHAIN_PATH="$TMP_DIR/signing.keychain-db"
    KEYCHAIN_PASS="$(uuidgen)"
    P12_PATH="$TMP_DIR/cert.p12"

    printf '%s' "$MACOS_CERT_P12_BASE64" | base64 --decode > "$P12_PATH"
    security create-keychain -p "$KEYCHAIN_PASS" "$KEYCHAIN_PATH"
    security set-keychain-settings -lut 21600 "$KEYCHAIN_PATH"
    security unlock-keychain -p "$KEYCHAIN_PASS" "$KEYCHAIN_PATH"
    security import "$P12_PATH" -P "$MACOS_CERT_PASSWORD" -A -t cert -f pkcs12 -k "$KEYCHAIN_PATH"
    security list-keychain -d user -s "$KEYCHAIN_PATH" login.keychain-db
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PASS" "$KEYCHAIN_PATH"

    SIGN_IDENTITY="$(security find-identity -v -p codesigning "$KEYCHAIN_PATH" | awk -F'"' '/Developer ID Application/ {print $2; exit}')"
    if [[ -z "$SIGN_IDENTITY" ]]; then
        echo "No 'Developer ID Application' identity found in imported .p12" >&2
        exit 1
    fi
    echo "Signing with identity: $SIGN_IDENTITY"

    # Sign nested frameworks and dylibs inside-out before signing the .app bundle.
    find "$APP_PATH/Contents" \( -name "*.dylib" -o -name "*.framework" \) -print0 | while IFS= read -r -d '' item; do
        codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$item"
    done
    codesign --force --options runtime --timestamp --entitlements "$ENTITLEMENTS" --sign "$SIGN_IDENTITY" "$APP_PATH"
    codesign --verify --deep --strict --verbose=2 "$APP_PATH"
else
    echo "::warning::MACOS_CERT_P12_BASE64 not set; applying ad-hoc signature (users will need 'xattr -cr /Applications/Indora.app')."
    codesign --force --deep --sign - "$APP_PATH"
fi

# Build drag-to-Applications DMG.
STAGE_DIR="$TMP_DIR/dmg-stage"
mkdir -p "$STAGE_DIR" "$OUTPUT_DIR"
cp -R "$APP_PATH" "$STAGE_DIR/Indora.app"
ln -s /Applications "$STAGE_DIR/Applications"
cp "$ROOT/LICENSE" "$STAGE_DIR/LICENSE.txt"
cp "$ROOT/THIRD_PARTY_NOTICES.md" "$STAGE_DIR/THIRD_PARTY_NOTICES.md"
cp "$ROOT/THIRD_PARTY_LICENSES.md" "$STAGE_DIR/THIRD_PARTY_LICENSES.md"

DMG_PATH="$OUTPUT_DIR/Indora-${VERSION}-macos-universal.dmg"
rm -f "$DMG_PATH"
hdiutil create \
    -volname "Indora" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

if [[ -n "$SIGN_IDENTITY" ]]; then
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_PATH"
    codesign --verify --verbose=2 "$DMG_PATH"

    if [[ -n "${APPLE_API_KEY_P8_BASE64:-}" && -n "${APPLE_API_KEY_ID:-}" && -n "${APPLE_API_ISSUER_ID:-}" ]]; then
        P8_PATH="$TMP_DIR/AuthKey.p8"
        printf '%s' "$APPLE_API_KEY_P8_BASE64" | base64 --decode > "$P8_PATH"
        echo "Submitting $DMG_PATH for Apple notarization..."
        xcrun notarytool submit "$DMG_PATH" \
            --key "$P8_PATH" \
            --key-id "$APPLE_API_KEY_ID" \
            --issuer "$APPLE_API_ISSUER_ID" \
            --wait
        xcrun stapler staple "$DMG_PATH"
        xcrun stapler validate "$DMG_PATH"
        spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG_PATH"
    else
        echo "::warning::Signed with Developer ID, but APPLE_API_KEY_* secrets are not set; skipping notarization."
    fi
fi

echo "Built $DMG_PATH"
