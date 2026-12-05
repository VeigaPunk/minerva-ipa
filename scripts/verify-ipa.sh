#!/usr/bin/env bash
# Verify a Minerva IPA is sideload-ready. Runs on macOS and Linux (needs python3 only).
# Usage: scripts/verify-ipa.sh <minerva.ipa>
# Exits non-zero when any check fails.
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "usage: $0 <minerva.ipa>" >&2
  exit 2
fi
if [[ ! -f "$1" ]]; then
  echo "error: IPA not found: $1" >&2
  exit 1
fi

exec python3 - "$1" <<'PY'
import os
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile

IPA = sys.argv[1]
BUNDLE_ID = "com.minervaapk"
MIN_OS = "16.0"
CPU_ARM64 = 0x0100000C
MH_MAGIC_64 = 0xFEEDFACF
MH_EXECUTE = 0x2
LC_CODE_SIGNATURE = 0x1D
LC_VERSION_MIN_IPHONEOS = 0x25
LC_BUILD_VERSION = 0x32
PLATFORM_IOS = 2
CSMAGIC_EMBEDDED_SIGNATURE = 0xFADE0CC0
CSMAGIC_ENTITLEMENTS = 0xFADE7171
CSMAGIC_ENTITLEMENTS_DER = 0xFADE7172
CSSLOT_ENTITLEMENTS = 5
CSSLOT_ENTITLEMENTS_DER = 7
ALLOWED_ENTITLEMENTS = {
    "application-identifier",
    "com.apple.developer.team-identifier",
    "get-task-allow",
    "keychain-access-groups",
}

results = []  # (check, ok, detail)


def check(name, ok, detail=""):
    results.append((name, bool(ok), str(detail)))
    return ok


class MachOError(Exception):
    pass


def u32(data, off, endian="<"):
    if off + 4 > len(data):
        raise MachOError("truncated at offset %d" % off)
    return struct.unpack_from(endian + "I", data, off)[0]


def der_read(data, off):
    """Return (tag, value_start, value_end) for the DER TLV at off."""
    tag = data[off]
    off += 1
    length = data[off]
    off += 1
    if length & 0x80:
        n = length & 0x7F
        length = int.from_bytes(data[off:off + n], "big")
        off += n
    if off + length > len(data):
        raise MachOError("DER entitlements truncated")
    return tag, off, off + length


def der_children(data, start, end):
    out = []
    off = start
    while off < end:
        tag, vs, ve = der_read(data, off)
        out.append((tag, vs, ve))
        off = ve
    return out


def der_top_keys(data):
    """Keys of the outermost dictionary in Apple's DER entitlements encoding.

    A dictionary is a constructed node whose children are all SEQUENCE { UTF8String key, value }.
    """
    queue = [(0, len(data))]
    while queue:
        start, end = queue.pop(0)
        nodes = der_children(data, start, end)
        for tag, vs, ve in nodes:
            if not tag & 0x20:  # primitive
                continue
            kids = der_children(data, vs, ve)
            if kids and all(t == 0x30 for t, _, _ in kids):
                keys = []
                for _, ks, ke in kids:
                    pair = der_children(data, ks, ke)
                    if not pair or pair[0][0] != 0x0C:
                        keys = None
                        break
                    keys.append(data[pair[0][1]:pair[0][2]].decode("utf-8", "replace"))
                if keys is not None:
                    return keys
            queue.append((vs, ve))
    return []


def entitlement_keys(slice_data, sig_off, sig_size):
    """Return (keys, description) from an embedded code-signature superblob, or (None, why)."""
    blob = slice_data[sig_off:sig_off + sig_size]
    if len(blob) < 12 or u32(blob, 0, ">") != CSMAGIC_EMBEDDED_SIGNATURE:
        raise MachOError("LC_CODE_SIGNATURE does not point at an embedded signature superblob")
    count = u32(blob, 8, ">")
    keys = None
    kinds = []
    for i in range(count):
        slot = u32(blob, 12 + 8 * i, ">")
        off = u32(blob, 16 + 8 * i, ">")
        if slot not in (CSSLOT_ENTITLEMENTS, CSSLOT_ENTITLEMENTS_DER):
            continue
        magic = u32(blob, off, ">")
        length = u32(blob, off + 4, ">")
        payload = blob[off + 8:off + length]
        if slot == CSSLOT_ENTITLEMENTS and magic == CSMAGIC_ENTITLEMENTS:
            found = list(plistlib.loads(payload).keys())
            kinds.append("xml")
        elif slot == CSSLOT_ENTITLEMENTS_DER and magic == CSMAGIC_ENTITLEMENTS_DER:
            found = der_top_keys(payload)
            kinds.append("der")
        else:
            raise MachOError("slot %d has unexpected blob magic 0x%08x" % (slot, magic))
        keys = sorted(set(keys or []) | set(found))
    return keys, "+".join(kinds)


def parse_thin(data):
    """Parse a thin 64-bit little-endian Mach-O slice."""
    if u32(data, 0) != MH_MAGIC_64:
        raise MachOError("slice magic 0x%08x is not MH_MAGIC_64" % u32(data, 0))
    cputype = u32(data, 4)
    filetype = u32(data, 12)
    ncmds = u32(data, 16)
    off = 32
    platform = None
    sig = None
    for _ in range(ncmds):
        cmd = u32(data, off)
        size = u32(data, off + 4)
        if size < 8:
            raise MachOError("bad load command size")
        if cmd == LC_BUILD_VERSION:
            platform = u32(data, off + 8)
        elif cmd == LC_VERSION_MIN_IPHONEOS and platform is None:
            platform = PLATFORM_IOS
        elif cmd == LC_CODE_SIGNATURE:
            sig = (u32(data, off + 8), u32(data, off + 12))
        off += size
    return {"cputype": cputype, "filetype": filetype, "platform": platform, "sig": sig}


def arm64_slices(data):
    magic_be = u32(data, 0, ">")
    if magic_be in (0xCAFEBABE, 0xCAFEBABF):
        wide = magic_be == 0xCAFEBABF
        n = u32(data, 4, ">")
        out = []
        for i in range(n):
            base = 8 + i * (32 if wide else 20)
            cputype = u32(data, base, ">")
            if wide:
                offset, size = struct.unpack_from(">QQ", data, base + 8)
            else:
                offset, size = u32(data, base + 8, ">"), u32(data, base + 12, ">")
            if cputype == CPU_ARM64:
                out.append(data[offset:offset + size])
        return "fat", out
    thin = parse_thin(data)
    return "thin", [data] if thin["cputype"] == CPU_ARM64 else []


def main():
    work = tempfile.mkdtemp(prefix="verify-ipa.")
    try:
        try:
            with zipfile.ZipFile(IPA) as zf:
                zf.extractall(work)
        except zipfile.BadZipFile as exc:
            check("IPA is a zip archive", False, exc)
            return
        check("IPA is a zip archive", True, os.path.basename(IPA))

        payload = os.path.join(work, "Payload")
        apps = sorted(n for n in os.listdir(payload) if n.endswith(".app")) if os.path.isdir(payload) else []
        if not check("exactly one Payload/*.app", len(apps) == 1, ", ".join(apps) or "none"):
            return
        app = os.path.join(payload, apps[0])

        plist_path = os.path.join(app, "Info.plist")
        try:
            with open(plist_path, "rb") as fh:
                raw = fh.read()
            info = plistlib.loads(raw)
        except (OSError, plistlib.InvalidFileException, ValueError) as exc:
            check("Info.plist readable", False, exc)
            return
        check("Info.plist readable", True, "binary" if raw.startswith(b"bplist") else "xml")

        check("CFBundleIdentifier", info.get("CFBundleIdentifier") == BUNDLE_ID, info.get("CFBundleIdentifier"))
        check("CFBundleShortVersionString", bool(info.get("CFBundleShortVersionString")),
              info.get("CFBundleShortVersionString"))
        check("MinimumOSVersion", info.get("MinimumOSVersion") == MIN_OS, info.get("MinimumOSVersion"))
        family = info.get("UIDeviceFamily") or []
        check("UIDeviceFamily has iPhone (1)", 1 in family, family)
        check("DTPlatformName", info.get("DTPlatformName") == "iphoneos", info.get("DTPlatformName"))
        check("UILaunchScreen", isinstance(info.get("UILaunchScreen"), dict), info.get("UILaunchScreen"))
        check("app icon declared", "CFBundleIcons" in info or "CFBundleIconName" in info,
              info.get("CFBundleIconName") or ("CFBundleIcons" if "CFBundleIcons" in info else "missing"))
        check("UIFileSharingEnabled", info.get("UIFileSharingEnabled") is True, info.get("UIFileSharingEnabled"))
        check("LSSupportsOpeningDocumentsInPlace", info.get("LSSupportsOpeningDocumentsInPlace") is True,
              info.get("LSSupportsOpeningDocumentsInPlace"))
        fonts = info.get("UIAppFonts") or []
        missing = [f for f in fonts if not os.path.isfile(os.path.join(app, f))]
        check("UIAppFonts files exist", fonts and not missing,
              ("missing: " + ", ".join(missing)) if missing else ("%d font(s)" % len(fonts) if fonts else "none declared"))
        check("Assets.car present", os.path.isfile(os.path.join(app, "Assets.car")))
        check("no embedded.mobileprovision", not os.path.exists(os.path.join(app, "embedded.mobileprovision")))
        exts = []
        for sub in ("PlugIns", "Extensions"):
            d = os.path.join(app, sub)
            if os.path.isdir(d):
                exts += [sub + "/" + n for n in os.listdir(d)]
        check("no app extensions", not exts, ", ".join(exts) or "none")

        exe_name = info.get("CFBundleExecutable")
        exe = os.path.join(app, exe_name) if exe_name else None
        if not check("CFBundleExecutable exists", exe and os.path.isfile(exe), exe_name):
            return
        if shutil.which("file"):
            desc = subprocess.run(["file", "-b", exe], capture_output=True, text=True).stdout.strip()
            print("file: " + desc)
        with open(exe, "rb") as fh:
            data = fh.read()
        try:
            kind, slices = arm64_slices(data)
            if not check("executable is Mach-O arm64", slices, kind + (" arm64" if slices else " without arm64")):
                return
            ent_keys = None
            ent_kind = "unsigned"
            for sl in slices:
                thin = parse_thin(sl)
                check("arm64 slice is MH_EXECUTE", thin["filetype"] == MH_EXECUTE, "filetype %d" % thin["filetype"])
                check("arm64 slice targets iOS", thin["platform"] == PLATFORM_IOS, "platform %s" % thin["platform"])
                if thin["sig"]:
                    keys, how = entitlement_keys(sl, *thin["sig"])
                    ent_kind = "signed, " + (how + " entitlements" if keys is not None else "no entitlements")
                    if keys is not None:
                        ent_keys = sorted(set(ent_keys or []) | set(keys))
        except MachOError as exc:
            check("Mach-O parse", False, exc)
            return
        forbidden = sorted(set(ent_keys or []) - ALLOWED_ENTITLEMENTS)
        check("entitlements free-account safe", not forbidden,
              ("forbidden: " + ", ".join(forbidden)) if forbidden
              else ent_kind + (": " + ", ".join(ent_keys) if ent_keys else ""))
    finally:
        shutil.rmtree(work, ignore_errors=True)


main()
width = max(len(n) for n, _, _ in results)
print()
print("%-*s  %-4s  %s" % (width, "check", "ok", "detail"))
print("%s  %s  %s" % ("-" * width, "----", "-" * 40))
for name, ok, detail in results:
    print("%-*s  %-4s  %s" % (width, name, "PASS" if ok else "FAIL", detail))
failed = [n for n, ok, _ in results if not ok]
print()
if failed:
    print("FAILED: %d of %d checks (%s)" % (len(failed), len(results), ", ".join(failed)))
    sys.exit(1)
print("OK: all %d checks passed for %s" % (len(results), IPA))
PY
