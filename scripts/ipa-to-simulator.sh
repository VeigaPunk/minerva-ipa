#!/usr/bin/env bash
# Turn a published (device, arm64 iphoneos) Minerva IPA into an app the iOS Simulator installs, without rebuilding
# it: the "arm64-to-sim" retarget. Runs on macOS with Xcode, Apple Silicon only (the arm64 code runs as is).
#
#   scripts/ipa-to-simulator.sh <minerva.ipa> <work-dir> <new-bundle-id>
#
# What changes, and nothing else:
#   1. every Mach-O in the bundle: its code signature is removed and its LC_BUILD_VERSION platform goes from IOS to
#      IOSSIMULATOR with the same minos and sdk (`vtool -set-build-version iossim … -replace`). The Simulator's dyld
#      loads only IOSSIMULATOR images; the machine code is the published code, byte for byte;
#   2. Info.plist: CFBundleIdentifier becomes <new-bundle-id> (so `xcodebuild test`, which installs the scheme's
#      Debug app as com.minervaapk, cannot overwrite it; sideloaders rewrite the id the same way),
#      CFBundleSupportedPlatforms becomes iPhoneSimulator and DTPlatformName iphonesimulator;
#   3. the main executable gets the entitlement sections the Simulator reads instead of a signature
#      (`__TEXT,__entitlements` / `__TEXT,__ents_der`, as Xcode links into every simulator app) holding only
#      `application-identifier` = FAKETEAMID.<new-bundle-id>, Xcode's value for a team-less simulator build. Without
#      it the Simulator's nsurlsessiond refuses the app's background download session (NSCocoaErrorDomain 4097).
#      A sideloader signs the same entitlement into its device signature. Code untouched
#      (scripts/macho-sim-entitlements.py);
#   4. the old seal is dropped and the bundle is ad-hoc signed (`codesign --sign -`), nested code first, with no
#      entitlements in the signature.
# Writes <work-dir>/Payload/Minerva.app and <work-dir>/retarget.json (every change, hashes before and after) and
# prints the app path as its last line.
set -euo pipefail

if [[ $# -ne 3 ]]; then
  echo "usage: $0 <minerva.ipa> <work-dir> <new-bundle-id>" >&2
  exit 2
fi
ipa=$1
work=$2
new_id=$3
[[ -f "$ipa" ]] || { echo "error: IPA not found: $ipa" >&2; exit 1; }
for tool in codesign ditto lipo plutil shasum; do
  command -v "$tool" >/dev/null || { echo "error: $tool not found (this runs on macOS with Xcode)" >&2; exit 1; }
done
xcrun --find vtool >/dev/null

rm -rf "$work"
mkdir -p "$work"
work=$(cd "$work" && pwd)
ditto -x -k "$ipa" "$work"
shopt -s nullglob
apps=("$work"/Payload/*.app)
shopt -u nullglob
[[ ${#apps[@]} -eq 1 ]] || { echo "error: expected one Payload/*.app in $ipa, found ${#apps[@]}" >&2; exit 1; }
app=${apps[0]}
plist="$app/Info.plist"
pb() { /usr/libexec/PlistBuddy -c "$1" "$plist"; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
# "platform minos sdk" from a Mach-O's LC_BUILD_VERSION (vtool names the platform: IOS, IOSSIMULATOR, …).
build_version() {
  xcrun vtool -arch arm64 -show-build "$1" |
    awk '$1 == "platform" {p = $2} $1 == "minos" {m = $2} $1 == "sdk" {s = $2} END {print p, m, s}'
}

old_id=$(pb 'Print :CFBundleIdentifier')
exe=$(pb 'Print :CFBundleExecutable')
[[ -f "$app/$exe" ]] || { echo "error: CFBundleExecutable $exe is not in the bundle" >&2; exit 1; }
old_platforms=$(plutil -extract CFBundleSupportedPlatforms json -o - "$plist" 2>/dev/null || echo null)
old_dt=$(pb 'Print :DTPlatformName' 2>/dev/null || echo "")

lines="$work/machos.jsonl"
: >"$lines"
# Every Mach-O, found by content, deepest path first (nested frameworks before their container).
while IFS= read -r -d '' f; do
  file -b "$f" | grep -q '^Mach-O' || continue
  rel=${f#"$app/"}
  archs=$(lipo -archs "$f")
  case " $archs " in *" arm64 "*) ;; *) echo "error: $rel has no arm64 slice ($archs)" >&2; exit 1 ;; esac
  if [[ "$archs" != arm64 ]]; then
    echo "$rel: thinning [$archs] to arm64"
    lipo "$f" -thin arm64 -output "$f.thin"
    mv "$f.thin" "$f"
  fi
  before=$(sha "$f")
  read -r platform minos sdk <<<"$(build_version "$f")"
  echo "$rel: arm64, platform ${platform:-none} minos ${minos:-?} sdk ${sdk:-?}, sha256 $before"
  [[ "$platform" == IOS ]] || { echo "error: $rel is platform '${platform:-none}', not a device iOS binary" >&2; exit 1; }
  mode=$(stat -f '%Lp' "$f")
  codesign --remove-signature "$f"
  xcrun vtool -arch arm64 -set-build-version iossim "$minos" "$sdk" -replace -output "$f.sim" "$f"
  chmod "$mode" "$f.sim"
  mv "$f.sim" "$f"
  read -r new_platform new_minos new_sdk <<<"$(build_version "$f")"
  [[ "$new_platform" == IOSSIMULATOR ]] || { echo "error: $rel still says platform $new_platform" >&2; exit 1; }
  echo "$rel: now platform $new_platform minos $new_minos sdk $new_sdk"
  printf '{"path":"%s","platform_before":"%s","platform_after":"%s","minos":"%s","sdk":"%s","sha256_published":"%s"}\n' \
    "$rel" "$platform" "$new_platform" "$new_minos" "$new_sdk" "$before" >>"$lines"
done < <(find "$app" -type f -print0 | sort -z -r)
[[ -s "$lines" ]] || { echo "error: no Mach-O found in $app" >&2; exit 1; }

pb "Set :CFBundleIdentifier $new_id"
plutil -replace CFBundleSupportedPlatforms -json '["iPhoneSimulator"]' "$plist"
plutil -replace DTPlatformName -string iphonesimulator "$plist"
plutil -lint "$plist"
echo "Info.plist: CFBundleIdentifier $old_id -> $new_id, CFBundleSupportedPlatforms $old_platforms -> [\"iPhoneSimulator\"]"

app_identifier="FAKETEAMID.$new_id"
cat >"$work/sim-entitlements.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>application-identifier</key>
	<string>$app_identifier</string>
</dict>
</plist>
PLIST
plutil -lint "$work/sim-entitlements.plist"
derq query -f xml -i "$work/sim-entitlements.plist" -o "$work/sim-entitlements.der" --raw
python3 "$(dirname "$0")/macho-sim-entitlements.py" "$app/$exe" "$work/sim-entitlements.plist" "$work/sim-entitlements.der"

# A sideloader drops the old seal and any profile, then signs nested code before its container.
find "$app" -name _CodeSignature -type d -prune -exec rm -rf {} +
find "$app" -name embedded.mobileprovision -type f -delete
while IFS= read -r -d '' nested; do
  codesign --force --sign - --timestamp=none "$nested"
done < <(find "$app" -mindepth 1 \( -name '*.framework' -o -name '*.dylib' -o -name '*.appex' \) -print0 | sort -z -r)
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict --verbose=2 "$app"
codesign --display --verbose=2 "$app" 2>&1 | grep -E '^(Identifier|Format|Signature|CodeDirectory)' || true

python3 - "$lines" "$work/retarget.json" "$ipa" "$app" "$exe" "$old_id" "$new_id" "$old_platforms" "$old_dt" <<'PY'
import hashlib, json, os, sys
lines, dest, ipa, app, exe, old_id, new_id, old_platforms, old_dt = sys.argv[1:]
def sha(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()
machos = [json.loads(line) for line in open(lines) if line.strip()]
for m in machos:
    m["sha256_retargeted"] = sha(os.path.join(app, m["path"]))
json.dump({
    "ipa": os.path.basename(ipa),
    "ipa_sha256": sha(ipa),
    "app": os.path.basename(app),
    "executable": exe,
    "bundle_id_published": old_id,
    "bundle_id_installed": new_id,
    "supported_platforms_published": json.loads(old_platforms),
    "dt_platform_published": old_dt,
    "machos": machos,
    "changes": [
        "LC_BUILD_VERSION platform IOS -> IOSSIMULATOR (minos and sdk kept) on every Mach-O",
        "main executable: __TEXT,__entitlements and __TEXT,__ents_der added with only application-identifier = "
        "FAKETEAMID." + new_id + " (the Simulator's entitlement source; code untouched)",
        "code signature removed, then ad-hoc signed (codesign --sign -), no entitlements in the signature",
        "Info.plist CFBundleIdentifier, CFBundleSupportedPlatforms, DTPlatformName",
    ],
}, open(dest, "w"), indent=2)
PY
rm -f "$lines"
cat "$work/retarget.json"
echo
echo "$app"
