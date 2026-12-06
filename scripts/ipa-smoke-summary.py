#!/usr/bin/env python3
"""Writes summary.json for the ipa-smoke workflow and decides whether the run passed.

    scripts/ipa-smoke-summary.py <out-dir> <documents-dir-or-empty>

Reads from <out-dir>: screenshots/steps.json (written by MinervaUITests/ReleaseSmokeTests), retarget.json
(scripts/ipa-to-simulator.sh). Reads from the environment: TAG, ASSET_NAME, ASSET_URL, ASSET_SHA256,
ASSET_DIGEST, LAUNCH_OK, TEST_EXIT, RUN_URL. Adds step 4 (the files the downloads left in the app's
Documents folder must really be EPUB/PDF, checked by magic bytes) and exits 1 unless the app launched, the
test passed, steps 1, 5 and 7 passed and no step failed.
"""
import json
import os
import subprocess
import sys
import zipfile

out_dir, documents = sys.argv[1], sys.argv[2]
env = os.environ


def load(name):
    path = os.path.join(out_dir, name)
    if not os.path.isfile(path):
        return None
    with open(path) as fh:
        return json.load(fh)


def kind(path):
    """'pdf' / 'epub' by content, else what the first bytes look like."""
    with open(path, "rb") as fh:
        head = fh.read(512)
    if head.startswith(b"%PDF-"):
        return "pdf"
    if head.startswith(b"PK\x03\x04") and zipfile.is_zipfile(path):
        with zipfile.ZipFile(path) as zf:
            names = zf.namelist()
            if names and names[0] == "mimetype" and zf.read("mimetype").strip() == b"application/epub+zip":
                return "epub"
        return "zip (not EPUB)"
    lower = head.lower()
    if b"<html" in lower or b"<!doctype html" in lower:
        return "html"
    return "unknown"


steps = {s["id"]: s for s in (load(os.path.join("screenshots", "steps.json")) or {}).get("steps", [])}
retarget = load("retarget.json") or {}

# Step 4: files on disk.
files = []
if documents and os.path.isdir(documents):
    for name in sorted(os.listdir(documents)):
        path = os.path.join(documents, name)
        if not os.path.isfile(path):
            continue
        described = subprocess.run(["file", "-b", path], capture_output=True, text=True).stdout.strip()
        detected = kind(path)
        ext = os.path.splitext(name)[1].lower().lstrip(".")
        files.append({"name": name, "bytes": os.path.getsize(path), "file": described, "content": detected,
                      "ok": detected == ext and detected in ("pdf", "epub")})
finished = [i for i in (2, 3) if steps.get(i, {}).get("status") == "passed"]
blocked = [i for i in (2, 3) if steps.get(i, {}).get("status") == "blocked by network"]
problems = []
if documents and not os.path.isdir(documents):
    problems.append("the app's Documents folder does not exist")
bad = [f["name"] + " is " + f["content"] for f in files if not f["ok"]]
problems += ["%s, not a real EPUB/PDF" % b for b in bad]
if len(files) < len(finished):
    problems.append("%d download(s) finished but Documents holds %d file(s)" % (len(finished), len(files)))
if problems:
    status4 = "failed"
elif not files and blocked and not finished:
    status4 = "blocked by network"
elif not files:
    status4 = "not run"
else:
    status4 = "passed"
steps[4] = {"id": 4, "name": "downloads are real EPUB/PDF files in Documents", "status": status4,
            "problems": problems, "notes": {"files": files}}

launch_ok = env.get("LAUNCH_OK") == "true"
test_exit = env.get("TEST_EXIT", "")
gating = {i: steps.get(i, {}).get("status", "not run") for i in (1, 5, 7)}
failed = sorted(i for i, s in steps.items() if s.get("status") == "failed")
reasons = []
if not launch_ok:
    reasons.append("the app did not stay running after `simctl launch`")
if test_exit != "0":
    reasons.append("the release smoke UI test exited %s" % (test_exit or "without running"))
reasons += ["gating step %d is %s" % (i, s) for i, s in gating.items() if s != "passed"]
reasons += ["step %d failed" % i for i in failed if i not in gating]

summary = {
    "tag": env.get("TAG"),
    "asset": env.get("ASSET_NAME"),
    "asset_url": env.get("ASSET_URL"),
    "asset_sha256": env.get("ASSET_SHA256"),
    "asset_digest_from_release": env.get("ASSET_DIGEST"),
    "binary": {
        "what_ran": "the published IPA's own executable, retargeted for the iOS Simulator (not rebuilt)",
        "bundle_id_published": retarget.get("bundle_id_published"),
        "bundle_id_installed": retarget.get("bundle_id_installed"),
        "machos": retarget.get("machos"),
        "changes": retarget.get("changes"),
    },
    "launch_check": "passed" if launch_ok else "failed",
    "ui_test_exit_code": test_exit,
    "steps": [steps[i] for i in sorted(steps)],
    "result": "passed" if not reasons else "failed",
    "failure_reasons": reasons,
    "run_url": env.get("RUN_URL"),
    "not_proven": [
        "the Simulator is not a device: device-only behaviour is not exercised",
        "a sideloader's signature (AltStore/SideStore/Sideloadly) is not tested; this binary is ad-hoc signed",
        "Keychain/entitlements under a re-signed identity are not tested",
    ],
}
with open(os.path.join(out_dir, "summary.json"), "w") as fh:
    json.dump(summary, fh, indent=2, ensure_ascii=False)
    fh.write("\n")

for s in summary["steps"]:
    print("step %d  %-18s  %s" % (s["id"], s["status"], s["name"]))
    for p in s.get("problems", []):
        print("        problem: " + p)
print("result: " + summary["result"])
for r in reasons:
    print("  - " + r)
sys.exit(0 if not reasons else 1)
