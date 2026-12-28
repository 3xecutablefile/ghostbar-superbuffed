#!/bin/bash
# Bash 3.2+; build.sh; universal macOS DMG packaging, with optional Apple notarization.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
export VERSION="${VERSION:-1.4.0}"
export SIGNING_MODE="${SIGNING_MODE:-adhoc}"
export MACOSX_DEPLOYMENT_TARGET=13.0

if [[ ! "$VERSION" =~ ^[0-9]{1,4}\.[0-9]{1,2}\.[0-9]{1,2}$ ]]; then
  printf 'VERSION must be a numeric major.minor.patch version.\n' >&2
  exit 1
fi
case "$SIGNING_MODE" in
  adhoc) SIGNING_IDENTITY="-" ;;
  notarized)
    : "${SIGNING_IDENTITY:?Developer ID Application identity is required}"
    : "${APPLE_ID:?Apple notarization account is required}"
    : "${APPLE_TEAM_ID:?Apple team ID is required}"
    : "${APPLE_APP_SPECIFIC_PASSWORD:?App-specific password is required}"
    [[ "$SIGNING_IDENTITY" != "-" ]] || { printf 'Notarization requires Developer ID signing.\n' >&2; exit 1; }
    ;;
  *) printf 'SIGNING_MODE must be adhoc or notarized.\n' >&2; exit 1 ;;
esac

mkdir -p "$ROOT/.build" "$ROOT/dist"
WORK="$(mktemp -d "$ROOT/.build/package.XXXXXX")"
MOUNTED=""
cleanup() {
  if [[ -n "$MOUNTED" ]]; then hdiutil detach "$MOUNTED" -quiet || true; fi
  rm -rf "$WORK"
}
trap cleanup EXIT

APP="$WORK/stage/Ghostbar.app"
DMG="$WORK/Ghostbar-Superbuffed-v${VERSION}-universal-${SIGNING_MODE}.dmg"
FINAL_DMG="$ROOT/dist/$(basename "$DMG")"
[[ ! -e "$FINAL_DMG" ]] || { printf 'Refusing to overwrite existing release: %s\n' "$FINAL_DMG" >&2; exit 1; }
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
python3 scripts/prepare_sparkle.py
mkdir -p "$APP/Contents/Frameworks"
ditto "$ROOT/.build/sparkle-tools/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"

binaries=()
for arch in arm64 x86_64; do
  args=(-c release --product Ghostbar --triple "${arch}-apple-macosx13.0" --scratch-path "$ROOT/.build/$arch")
  xcrun swift build "${args[@]}"
  bin_dir="$(xcrun swift build "${args[@]}" --show-bin-path)"
  binaries+=("$bin_dir/Ghostbar")
  if [[ "$arch" == arm64 ]]; then
    resource_bundle="$bin_dir/Ghostbar_Ghostbar.bundle"
    [[ -d "$resource_bundle" ]] || { printf 'Missing SwiftPM resource bundle: %s\n' "$resource_bundle" >&2; exit 1; }
    ditto "$resource_bundle" "$APP/Contents/Resources/Ghostbar_Ghostbar.bundle"
  fi
done
xcrun lipo -create "${binaries[@]}" -output "$APP/Contents/MacOS/Ghostbar"
chmod 755 "$APP/Contents/MacOS/Ghostbar"
xcrun lipo "$APP/Contents/MacOS/Ghostbar" -verify_arch arm64 x86_64
xcrun vtool -show-build "$APP/Contents/MacOS/Ghostbar"

# Each release contains a relocatable Python/Scrapling runtime for both CPUs.
python3 scripts/prepare_scrapling.py --arch arm64 --arch x86_64 --destination "$APP/Contents/Resources/ScraplingRuntime"

# Generate the icon from the tracked image; never copy an installed app or its settings.
mkdir -p "$WORK/Ghostbar.iconset"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" favicon.png --out "$WORK/Ghostbar.iconset/icon_${size}x${size}.png" >/dev/null
  sips -z "$((size * 2))" "$((size * 2))" favicon.png --out "$WORK/Ghostbar.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$WORK/Ghostbar.iconset" -o "$APP/Contents/Resources/Ghostbar.icns"
python3 - "$APP/Contents/Info.plist" "$WORK/entitlements.plist" <<'PY'
import base64, os, pathlib, plistlib, sys
public_key = pathlib.Path('config/sparkle-public-key.txt').read_text().strip()
if len(base64.b64decode(public_key, validate=True)) != 32:
    raise SystemExit('Invalid Sparkle public key.')
with open(sys.argv[1], 'wb') as target:
    plistlib.dump({
        'CFBundleExecutable': 'Ghostbar',
        'CFBundleIdentifier': 'com.local.ghostbar',
        'CFBundleName': 'Ghostbar Superbuffed',
        'CFBundleDisplayName': 'Ghostbar Superbuffed',
        'CFBundlePackageType': 'APPL',
        'CFBundleVersion': os.environ['VERSION'],
        'CFBundleShortVersionString': os.environ['VERSION'],
        'CFBundleIconFile': 'Ghostbar',
        'LSMinimumSystemVersion': '13.0',
        'LSUIElement': True,
        'NSHighResolutionCapable': True,
        'NSMicrophoneUsageDescription': 'Ghostbar uses the microphone for local Whisper transcription, including optional system-wide dictation.',
        'NSSpeechRecognitionUsageDescription': 'Ghostbar uses on-device speech recognition for the optional hands-free wake word.',
        'NSScreenCaptureUsageDescription': 'Ghostbar captures screenshots you attach to messages and optional voice-to-action screen context.',
        'NSAppTransportSecurity': {'NSAllowsArbitraryLoads': True},
        'SUFeedURL': 'https://github.com/3xecutablefile/ghostbar-superbuffed/releases/latest/download/appcast.xml',
        'SUPublicEDKey': public_key,
        'SUEnableAutomaticChecks': True,
        'SUAutomaticallyUpdate': True,
        'SUScheduledCheckInterval': 21600,
        'SUVerifyUpdateBeforeExtraction': True,
        'SURequireSignedFeed': True,
        'SUEnableSystemProfiling': False,
    }, target)
with open(sys.argv[2], 'wb') as target:
    entitlements = {'com.apple.security.device.audio-input': True}
    if os.environ['SIGNING_MODE'] == 'adhoc':
        # Ad-hoc signatures have no Team ID. Scope the exception to this app so its
        # signed embedded Sparkle framework can load; Developer ID builds do not need it.
        entitlements['com.apple.security.cs.disable-library-validation'] = True
    plistlib.dump(entitlements, target)
PY
plutil -lint "$APP/Contents/Info.plist"

sign_args=(--force --sign "$SIGNING_IDENTITY")
if [[ "$SIGNING_MODE" == notarized ]]; then
  sign_args+=(--timestamp)
  if [[ -n "${SIGNING_KEYCHAIN:-}" ]]; then sign_args+=(--keychain "$SIGNING_KEYCHAIN"); fi
else
  sign_args+=(--timestamp=none)
fi
# Sparkle's installer components must be signed inside-out, retaining their sandbox entitlements.
sparkle="$APP/Contents/Frameworks/Sparkle.framework"
for service in "$sparkle"/Versions/B/XPCServices/*.xpc; do
  codesign "${sign_args[@]}" --options runtime --preserve-metadata=entitlements "$service"
done
codesign "${sign_args[@]}" --options runtime --preserve-metadata=entitlements "$sparkle/Versions/B/Updater.app"
codesign "${sign_args[@]}" --options runtime "$sparkle/Versions/B/Autoupdate"
codesign "${sign_args[@]}" --options runtime "$sparkle"
# Sign embedded interpreters/extensions inside-out before sealing the app bundle.
python3 - "$APP/Contents/Resources/ScraplingRuntime" "${sign_args[@]}" <<'PY'
import os, pathlib, subprocess, sys
magic = {b'\xfe\xed\xfa\xce', b'\xce\xfa\xed\xfe', b'\xfe\xed\xfa\xcf', b'\xcf\xfa\xed\xfe', b'\xca\xfe\xba\xbe', b'\xbe\xba\xfe\xca', b'\xca\xfe\xba\xbf', b'\xbf\xba\xfe\xca'}
# Ad-hoc helpers have no Team ID; hardened library validation would reject their extensions.
runtime_options = ['--options', 'runtime'] if os.environ['SIGNING_MODE'] == 'notarized' else []
for path in sorted(pathlib.Path(sys.argv[1]).rglob('*')):
    if not path.is_file() or path.is_symlink():
        continue
    with path.open('rb') as stream:
        is_macho = stream.read(4) in magic
    if is_macho:
        subprocess.run(['codesign', *sys.argv[2:], *runtime_options, str(path)], check=True)
PY
codesign "${sign_args[@]}" --options runtime --entitlements "$WORK/entitlements.plist" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
ln -s /Applications "$WORK/stage/Applications"
hdiutil create -volname "Ghostbar Superbuffed" -srcfolder "$WORK/stage" -format UDZO -o "$DMG"
codesign "${sign_args[@]}" --identifier com.local.ghostbar.dmg "$DMG"
codesign --verify --strict --verbose=2 "$DMG"

if [[ "$SIGNING_MODE" == notarized ]]; then
  xcrun notarytool submit "$DMG" --apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" \
    --password "$APPLE_APP_SPECIFIC_PASSWORD" --wait --output-format json > "$WORK/notarization.json"
  python3 - "$WORK/notarization.json" <<'PY'
import json, sys
result = json.load(open(sys.argv[1]))
if result.get('status') != 'Accepted':
    raise SystemExit('Notarization was not accepted: ' + str(result.get('status')))
print('Apple notarization accepted.')
PY
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
fi

# Verify the artifact users actually mount, including both executable slices.
hdiutil verify "$DMG"
mkdir -p "$WORK/mount"
hdiutil attach "$DMG" -readonly -nobrowse -mountpoint "$WORK/mount" -quiet
MOUNTED="$WORK/mount"
codesign --verify --deep --strict --verbose=2 "$MOUNTED/Ghostbar.app"
xcrun lipo "$MOUNTED/Ghostbar.app/Contents/MacOS/Ghostbar" -verify_arch arm64 x86_64
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$MOUNTED/Ghostbar.app/Contents/Info.plist")" == "$VERSION" ]]
diff -qr "$APP/Contents/Resources/Ghostbar_Ghostbar.bundle" "$MOUNTED/Ghostbar.app/Contents/Resources/Ghostbar_Ghostbar.bundle"
python3 scripts/check_scrapling_bundle.py "$MOUNTED/Ghostbar.app"
"$MOUNTED/Ghostbar.app/Contents/MacOS/Ghostbar" --verify-update-configuration
hdiutil detach "$MOUNTED" -quiet
MOUNTED=""

python3 - "$DMG" <<'PY'
import hashlib, json, os, pathlib, subprocess, sys
image = pathlib.Path(sys.argv[1])
checksum = hashlib.sha256(image.read_bytes()).hexdigest()
(image.parent / 'SHA256SUMS').write_text(f'{checksum}  {image.name}\n')
notarized = os.environ['SIGNING_MODE'] == 'notarized'
metadata = {
    'version': os.environ['VERSION'], 'architectures': ['arm64', 'x86_64'],
    'minimum_macos': '13.0', 'signed': True, 'signing': os.environ['SIGNING_MODE'],
    'notarized': notarized, 'sha256': checksum,
    'source_commit': subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip(),
}
(image.parent / 'build-info.json').write_text(json.dumps(metadata, indent=2) + '\n')
signing = ('Developer ID signed, accepted by Apple notarization, and stapled.' if notarized else
           'Ad-hoc signed for integrity. Not notarized; macOS may require Privacy & Security → Open Anyway.')
(image.parent / 'release-notes.md').write_text(
    f'<!-- ghostbar-release:{metadata["source_commit"]} -->\n'
    f'# Ghostbar Superbuffed {os.environ["VERSION"]}\n\n'
    'Universal DMG for Apple Silicon and Intel, targeting macOS 13+.\n\n'
    '- Independent web search with bundled Scrapling extraction and clickable sources.\n'
    '- OpenCode model discovery alongside custom endpoints and manual model IDs.\n'
    '- API keys stored in macOS Keychain.\n'
    '- Signed automatic updates with a Check for Updates menu and an opt-out toggle.\n'
    '- Saved Pin toggle and a non-activating overlay that preserves the current app on opening.\n'
    '- Clear Screen Recording permission guidance.\n\n'
    f'## Signing\n{signing}\n\n'
    'Quit Ghostbar, mount the DMG, and drag Ghostbar into Applications. '
    'After an ad-hoc update, screen/microphone permissions may need renewed approval.\n\n'
    'No API keys, personal provider settings, or Whisper models are bundled.\n'
)
PY
mv "$WORK/SHA256SUMS" "$WORK/build-info.json" "$WORK/release-notes.md" "$ROOT/dist/"
mv "$DMG" "$FINAL_DMG"
printf 'Built %s\nSigning: %s\n' "$FINAL_DMG" "$SIGNING_MODE"
