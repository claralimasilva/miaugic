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
from urllib.parse import urlencode

REPO = "claralimasilva/miaugic-downloads"
REPO_ID = 1503895027
MARKER = "APKs oficiais do Miaugic para Android."
PACKAGE = "com.clara.miaugic.privatebeta"
ABIS = ("arm64-v8a", "armeabi-v7a", "x86_64")


def version(tag):
    if not isinstance(tag, str) or not re.fullmatch(r"v[1-9][0-9]*\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)", tag):
        raise ValueError("Unexpected release tag")
    return tuple(map(int, tag[1:].split(".")))


class PendingAsset(ValueError):
    """The server has not finished reporting a known asset's bytes."""


def asset_plan(release, expected):
    """Return only missing names; refuse unexpected or mismatched bytes."""
    seen = set()
    pending = False
    for asset in release["assets"]:
        name = asset["name"]
        if name in seen or name not in expected:
            raise ValueError("Unexpected or duplicated public asset")
        size, digest = expected[name]
        actual_size, actual_digest = asset.get("size"), asset.get("digest")
        state = asset.get("state")
        if state == "starter" and release["draft"] and actual_size in (0, size) and actual_digest in (None, digest):
            pending = True
        elif state == "uploaded" and actual_size == size and actual_digest is None:
            pending = True
        elif (state, actual_size, actual_digest) != ("uploaded", size, digest):
            raise ValueError("Public asset differs from the verified signed APK; nothing overwritten")
        seen.add(name)
    missing = set(expected) - seen
    if release["prerelease"] or (missing and not release["draft"]):
        raise ValueError("Target is a prerelease or an incomplete published release")
    if release["draft"] and release.get("body") != MARKER:
        raise ValueError("Refusing to modify a draft not owned by this mirror")
    if pending:
        raise PendingAsset("Public asset metadata is not settled; nothing overwritten")
    return missing


def gh(*args):
    is_get = args[0] == "api" and ("--method" not in args or args[args.index("--method") + 1] == "GET")
    return subprocess.check_output(["gh", *args], text=True, stderr=subprocess.PIPE,
                                   timeout=30 if is_get else 900)


def sha(value):
    if not isinstance(value, str) or not re.fullmatch(r"[0-9a-f]{40}", value):
        raise ValueError("Expected exact Git commit SHA")
    return value


def checked_target(release, main):
    target = sha(release.get("target_commitish"))
    if target != main:
        relation = json.loads(gh("api", f"repos/{REPO}/compare/{target}...{main}"))
        if (relation.get("status") not in ("ahead", "identical") or relation.get("behind_by") != 0 or
                relation.get("base_commit", {}).get("sha") != target or
                relation.get("merge_base_commit", {}).get("sha") != target):
            raise ValueError("Draft target is not a verified ancestor of downloads main")
    return target


def tag_matches(tag, target):
    try:
        ref = json.loads(gh("api", f"repos/{REPO}/git/ref/tags/{tag}"))
    except subprocess.CalledProcessError as error:
        # Only an explicit HTTP 404 means that a draft's tag does not exist.
        if re.search(r"\(HTTP 404\)\s*$", error.stderr or ""):
            return False
        raise
    if ref.get("ref") != f"refs/tags/{tag}":
        raise ValueError("Unexpected public tag reference")
    obj = ref.get("object", {})
    seen = set()
    for depth in range(5):
        identifier = sha(obj.get("sha"))
        if obj.get("type") == "commit":
            if identifier != target:
                raise ValueError("Public tag points to a different commit")
            return True
        if obj.get("type") != "tag" or identifier in seen:
            break
        seen.add(identifier)
        annotated = json.loads(gh("api", f"repos/{REPO}/git/tags/{identifier}"))
        if annotated.get("sha") != identifier or (depth == 0 and annotated.get("tag") != tag):
            raise ValueError("Unexpected annotated public tag")
        obj = annotated.get("object", {})
    raise ValueError("Could not resolve public tag to a verified commit")


def upload_endpoint(release, identifier, name):
    endpoint = f"https://uploads.github.com/repos/{REPO}/releases/{identifier}/assets"
    if release.get("upload_url") != endpoint + "{?name,label}":
        raise ValueError("Unexpected upload endpoint for exact public release")
    return endpoint + "?" + urlencode({"name": name})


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


def read_back(identifier, tag, target, expected, lookup, *, draft, required=(), complete=False):
    """Confirm exact ID, immutable target, unique tag, and settled asset metadata."""
    for delay in READ_BACK_DELAYS:
        if delay:
            time.sleep(delay)
        try:
            exact = json.loads(gh("api", f"repos/{REPO}/releases/{identifier}"))
            listed, _ = lookup()
            if release_id(exact, tag) != identifier or exact.get("target_commitish") != target:
                raise ValueError("Public release ID or target changed")
            exact_missing = asset_plan(exact, expected)
            if listed is None:
                continue
            if release_id(listed, tag) != identifier or listed.get("target_commitish") != target:
                raise ValueError("Public tag points to a different release or target")
            listed_missing = asset_plan(listed, expected)
            if exact["draft"] != draft or listed["draft"] != draft:
                continue
            if exact_missing != listed_missing or (complete and exact_missing) or set(required) & exact_missing:
                continue
            if not tag_matches(tag, target) and not draft:
                continue
            return exact
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired, PendingAsset):
            # Retry only GETs, never POST or PATCH. A persistent starter or
            # missing digest requires intervention, not a replacement upload.
            continue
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


def mirror(directory, tag, code, cert, tools, *, required_release_id=None):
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
            if required_release_id is not None and same and same[0].get("id") != required_release_id:
                raise ValueError("Recovery requires the exact existing release ID")
            others = [rel for rel in releases if rel["tag_name"] != tag and not rel["prerelease"]]
            for rel in others:
                if version(rel["tag_name"]) >= current:
                    raise ValueError("A newer public release or draft already exists")
            return (same[0] if same else None), [rel for rel in others if not rel["draft"]]

        if repository.get("default_branch") != "main":
            raise ValueError("Public archive target is not downloads-only main")
        main = sha(gh("api", f"repos/{REPO}/git/ref/heads/main", "--jq", ".object.sha").strip())
        try:
            existing, previous = lookup()
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
            if required_release_id is None:
                raise
            existing, previous = None, []
        if required_release_id is not None and existing is None:
            for delay in READ_BACK_DELAYS[1:]:
                time.sleep(delay)
                try:
                    existing, previous = lookup()
                except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                    continue
                if existing is not None:
                    break
            if existing is None:
                raise ValueError("Recovery requires the exact existing release ID")
        if existing is not None:
            identifier = release_id(existing, tag)
            target = checked_target(existing, main)
            if not existing["draft"]:
                read_back(identifier, tag, target, expected, lookup, draft=False, complete=True)
                return
        else:
            target = main
            # A tag without a matching release is ambiguous; do not create over it.
            if tag_matches(tag, target):
                raise ValueError("Public tag already exists without a verified release")
        if previous:
            assert_previous_code(max(previous, key=lambda rel: version(rel["tag_name"])), code, cert, tools, staging)
        if existing is None:
            created = json.loads(gh("api", "--method", "POST", f"repos/{REPO}/releases",
                                   "-f", f"tag_name={tag}", "-f", f"target_commitish={target}",
                                   "-f", f"name=Miaugic {tag[1:]}", "-f", f"body={MARKER}",
                                   "-F", "draft=true", "-F", "prerelease=false",
                                   "-f", "make_latest=false"))
            identifier = release_id(created, tag)
            if not created["draft"] or created.get("target_commitish") != target or asset_plan(created, expected) != set(expected):
                raise ValueError("Unexpected new draft response")
        existing = read_back(identifier, tag, target, expected, lookup, draft=True)
        for name in sorted(asset_plan(existing, expected)):
            existing = read_back(identifier, tag, target, expected, lookup, draft=True)
            if name in asset_plan(existing, expected):
                asset = staging / name
                result = json.loads(gh("api", "--method", "POST", upload_endpoint(existing, identifier, name),
                                       "--input", str(asset), "-H", "Content-Type: application/vnd.android.package-archive",
                                       "-H", f"Content-Length: {expected[name][0]}"))
                if result.get("name") != name:
                    raise ValueError("Unexpected upload response name")
                try:
                    asset_plan({**existing, "assets": [result]}, expected)
                except PendingAsset:
                    pass
                read_back(identifier, tag, target, expected, lookup, draft=True, required=(name,))
        read_back(identifier, tag, target, expected, lookup, draft=True, complete=True)
        # Publish the exact ID, never a replacement release found by tag.
        published = json.loads(gh("api", "--method", "PATCH", f"repos/{REPO}/releases/{identifier}",
                                  "-F", "draft=false", "-f", "make_latest=true"))
        if release_id(published, tag) != identifier or published["draft"] or published.get("target_commitish") != target:
            raise ValueError("Unexpected published mirror response")
        try:
            if asset_plan(published, expected):
                raise ValueError("Incomplete published mirror response")
        except PendingAsset:
            pass
        read_back(identifier, tag, target, expected, lookup, draft=False, complete=True)


if __name__ == "__main__":
    directory, tag, code, cert, tools = sys.argv[1:]
    mirror(Path(directory), tag, int(code), cert, Path(tools))
