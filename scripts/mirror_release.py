"""Publish just the four already-verified Android binaries. Never overwrite."""
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

REPO = "claralimasilva/miaugic-downloads"
MARKER = "APKs oficiais do Miaugic para Android."
PACKAGE = "com.clara.miaugic.privatebeta"
ABIS = ("arm64-v8a", "armeabi-v7a", "x86_64")


def version(tag):
    if not isinstance(tag, str) or not re.fullmatch(r"v[1-9][0-9]*\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)", tag):
        raise ValueError("Unexpected release tag")
    return tuple(map(int, tag[1:].split(".")))


def asset_plan(release, expected):
    """Return only missing names; refuse unexpected or mismatched bytes."""
    seen = set()
    for asset in release["assets"]:
        name = asset["name"]
        if name in seen or name not in expected:
            raise ValueError("Unexpected or duplicated public asset")
        if (asset["state"], asset.get("size"), asset.get("digest")) != ("uploaded", *expected[name]):
            raise ValueError("Public asset differs from the verified signed APK; nothing overwritten")
        seen.add(name)
    missing = set(expected) - seen
    if release["prerelease"] or (missing and not release["draft"]):
        raise ValueError("Target is a prerelease or an incomplete published release")
    if release["draft"] and release.get("body") != MARKER:
        raise ValueError("Refusing to modify a draft not owned by this mirror")
    return missing


def gh(*args):
    return subprocess.check_output(["gh", *args], text=True)


def list_releases():
    return [release for page in json.loads(gh("api", "--paginate", "--slurp",
            f"repos/{REPO}/releases?per_page=100")) for release in page]


def assert_previous_code(previous, expected_code, cert, tools, directory):
    old = previous["tag_name"]
    name = f"Miaugic-arm64-v8a-{old}.apk"
    if not any(asset["name"] == name for asset in previous["assets"]):
        name = f"Miaugic-{old}.apk"
    apk = directory / "previous.apk"
    gh("release", "download", old, "--repo", REPO, "--pattern", name, "--output", str(apk))
    signer = subprocess.check_output([str(tools / "apksigner"), "verify", "--print-certs", str(apk)], text=True)
    fingerprints = [line.rsplit(": ", 1)[-1].lower() for line in signer.splitlines()
                    if "certificate SHA-256 digest:" in line and not line.startswith("Source Stamp ")]
    badging = subprocess.check_output([str(tools / "aapt"), "dump", "badging", str(apk)], text=True)
    match = re.search(r"(?m)^package: name='" + re.escape(PACKAGE)
                      + r"' versionCode='([1-9][0-9]*)' versionName='" + re.escape(old[1:]) + r"'(?: |$)", badging)
    if fingerprints != [cert] or not match or not int(match[1]) < expected_code:
        raise ValueError("The public version code or signing line does not advance")


def mirror(directory, tag, code, cert, tools):
    repository = json.loads(gh("api", f"repos/{REPO}"))
    if repository.get("full_name") != REPO or repository.get("private") is not False or repository.get("fork") is not False:
        raise ValueError("Mirror destination must be the public downloads-only repo")
    current = version(tag)
    expected = {}
    names = {"miaugic.apk": f"Miaugic-{tag}.apk", **{
        f"miaugic-{abi}.apk": f"Miaugic-{abi}-{tag}.apk" for abi in ABIS}}
    with tempfile.TemporaryDirectory() as tmp:
        staging = Path(tmp)
        for private, public in names.items():
            asset = staging / public
            shutil.copyfile(directory / private, asset)
            with asset.open("rb") as stream:
                expected[public] = (asset.stat().st_size, "sha256:" + hashlib.file_digest(stream, "sha256").hexdigest())

        def lookup():
            releases = list_releases()
            same = [rel for rel in releases if rel["tag_name"] == tag]
            if len(same) > 1:
                raise ValueError("Duplicate public release tag")
            others = [rel for rel in releases if rel["tag_name"] != tag and not rel["prerelease"]]
            for rel in others:
                if version(rel["tag_name"]) >= current:
                    raise ValueError("A newer public release or draft already exists")
            return (same[0] if same else None), [rel for rel in others if not rel["draft"]]

        existing, previous = lookup()
        if existing is not None:
            missing = asset_plan(existing, expected)
            if not existing["draft"]:
                return
        if previous:
            assert_previous_code(max(previous, key=lambda rel: version(rel["tag_name"])), code, cert, tools, staging)
        if existing is None:
            target = gh("api", f"repos/{REPO}/git/ref/heads/main", "--jq", ".object.sha").strip()
            if repository.get("default_branch") != "main" or not re.fullmatch(r"[0-9a-f]{40}", target):
                raise ValueError("Public archive target is not downloads-only main")
            gh("release", "create", tag, "--repo", REPO, "--draft", "--target", target,
               "--title", f"Miaugic {tag[1:]}", "--notes", MARKER)
            existing, _ = lookup()
            if existing is None or not existing["draft"]:
                raise ValueError("Could not verify the new draft")
            missing = asset_plan(existing, expected)
        for name in sorted(missing):
            gh("release", "upload", tag, str(staging / name), "--repo", REPO)
        existing, _ = lookup()
        if existing is None or not existing["draft"] or asset_plan(existing, expected):
            raise ValueError("Public draft is not complete")
        gh("release", "edit", tag, "--repo", REPO, "--draft=false", "--latest")
        existing, _ = lookup()
        if existing is None or existing["draft"] or asset_plan(existing, expected):
            raise ValueError("Could not verify the published mirror")


if __name__ == "__main__":
    directory, tag, code, cert, tools = sys.argv[1:]
    mirror(Path(directory), tag, int(code), cert, Path(tools))
