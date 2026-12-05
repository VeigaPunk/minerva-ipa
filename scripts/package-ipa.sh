#!/usr/bin/env bash
# Package an unsigned Minerva.app into a sideloadable IPA.
# Usage: scripts/package-ipa.sh <path/to/Minerva.app> <out.ipa>
#
# The app is ad-hoc signed (codesign -s -) WITHOUT entitlements so AltStore/SideStore/Sideloadly can
# re-sign it with a free Apple ID. codesign exists only on macOS; elsewhere signing is skipped.
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: $0 <path/to/Minerva.app> <out.ipa>" >&2
  exit 2
fi

app=${1%/}
out=$2

if [[ ! -d "$app" ]]; then
  echo "error: app bundle not found: $app" >&2
  exit 1
fi

out_dir=$(cd "$(dirname "$out")" && pwd)
out_abs="$out_dir/$(basename "$out")"

work=$(mktemp -d "${TMPDIR:-/tmp}/minerva-ipa.XXXXXX")
trap 'rm -rf "$work"' EXIT

mkdir "$work/Payload"
dest="$work/Payload/$(basename "$app")"
if command -v ditto >/dev/null 2>&1; then
  ditto "$app" "$dest"
else
  cp -a "$app" "$dest"
fi

if command -v codesign >/dev/null 2>&1; then
  # Inner code first (frameworks/dylibs), then the bundle itself. No --entitlements: the signature
  # carries no entitlements at all.
  if [[ -d "$dest/Frameworks" ]]; then
    find "$dest/Frameworks" -mindepth 1 -maxdepth 1 \( -name '*.framework' -o -name '*.dylib' \) -print0 |
      while IFS= read -r -d '' inner; do
        codesign --force --sign - --timestamp=none "$inner"
      done
  fi
  codesign --force --sign - --timestamp=none "$dest"
  codesign --verify --strict --verbose=2 "$dest"
else
  echo "note: codesign not available on this host; leaving $(basename "$app") unsigned"
fi

rm -f "$out_abs"
(cd "$work" && zip -qry "$out_abs" Payload)

size=$(wc -c <"$out_abs" | tr -d ' ')
if command -v sha256sum >/dev/null 2>&1; then
  sha=$(sha256sum "$out_abs" | cut -d' ' -f1)
else
  sha=$(shasum -a 256 "$out_abs" | cut -d' ' -f1)
fi
echo "ipa:    $out_abs"
echo "size:   $size bytes"
echo "sha256: $sha"
