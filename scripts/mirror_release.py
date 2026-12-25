"""Publish just the four already-verified Android binaries. Never overwrite."""
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time

REPO = "claralimasilva/miaugic-downloads"
REPO_ID = 1503895027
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


# Poll only read operations: never repeat POST/create, upload or PATCH/publish.
READ_BACK_DELAYS = (0, 1, 2, 4, 8, 16)


def release_id(release, tag):
    identifier = release.get("id")
    if type(identifier) is not int or identifier <= 0 or release.get("tag_name") != tag:
        raise ValueError("Unexpected public release identity")
    return identifier


def read_back(identifier, tag, expected, lookup, *, draft, complete=False):
    """Confirm the exact release by ID and its unique, consistent tag listing."""
    for delay in READ_BACK_DELAYS:
        if delay:
            time.sleep(delay)
        try:
            exact = json.loads(gh("api", f"repos/{REPO}/releases/{identifier}"))
            listed, _ = lookup()
        except subprocess.CalledProcessError:
            # A newly created draft may not yet be visible. Retry only GETs.
            continue
        if release_id(exact, tag) != identifier:
            raise ValueError("Public release ID changed")
        exact_missing = asset_plan(exact, expected)
        if listed is None:
            continue
        if release_id(listed, tag) != identifier:
            raise ValueError("Public tag points to a different release")
        listed_missing = asset_plan(listed, expected)
        if exact["draft"] != draft or listed["draft"] != draft:
            continue
        if exact_missing != listed_missing or (complete and exact_missing):
            continue
        return exact
    raise ValueError("Could not verify exact public release after bounded read-back")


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
    if (repository.get("full_name") != REPO or repository.get("id") != REPO_ID or
            repository.get("private") is not False or repository.get("fork") is not False):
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
            identifier = release_id(existing, tag)
            asset_plan(existing, expected)
            if not existing["draft"]:
                read_back(identifier, tag, expected, lookup, draft=False, complete=True)
                return
        if previous:
            assert_previous_code(max(previous, key=lambda rel: version(rel["tag_name"])), code, cert, tools, staging)
        if existing is None:
            target = gh("api", f"repos/{REPO}/git/ref/heads/main", "--jq", ".object.sha").strip()
            if repository.get("default_branch") != "main" or not re.fullmatch(r"[0-9a-f]{40}", target):
                raise ValueError("Public archive target is not downloads-only main")
            created = json.loads(gh("api", "--method", "POST", f"repos/{REPO}/releases",
                                   "-f", f"tag_name={tag}", "-f", f"target_commitish={target}",
                                   "-f", f"name=Miaugic {tag[1:]}", "-f", f"body={MARKER}",
                                   "-F", "draft=true", "-F", "prerelease=false",
                                   "-f", "make_latest=false"))
            identifier = release_id(created, tag)
            if not created["draft"] or created.get("target_commitish") != target or asset_plan(created, expected) != set(expected):
                raise ValueError("Unexpected new draft response")
        else:
            identifier = release_id(existing, tag)
        # The upload command uses the tag; require the collection to agree with
        # the exact ID before using it. A failed read-back is safe to resume.
        existing = read_back(identifier, tag, expected, lookup, draft=True)
        for name in sorted(asset_plan(existing, expected)):
            existing = read_back(identifier, tag, expected, lookup, draft=True)
            if name in asset_plan(existing, expected):
                gh("release", "upload", tag, str(staging / name), "--repo", REPO)
        read_back(identifier, tag, expected, lookup, draft=True, complete=True)
        # Publish the exact ID, never a replacement release found by tag.
        published = json.loads(gh("api", "--method", "PATCH", f"repos/{REPO}/releases/{identifier}",
                                  "-F", "draft=false", "-f", "make_latest=true"))
        if release_id(published, tag) != identifier or published["draft"] or asset_plan(published, expected):
            raise ValueError("Unexpected published mirror response")
        read_back(identifier, tag, expected, lookup, draft=False, complete=True)


if __name__ == "__main__":
    directory, tag, code, cert, tools = sys.argv[1:]
    mirror(Path(directory), tag, int(code), cert, Path(tools))
