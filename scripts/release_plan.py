"""Plan a Miaugic Android release without mutating source or Git tags."""
import argparse
import hashlib
import json
import re
import subprocess
from pathlib import Path

from verify_release_apks import LEGACY_ASSETS, RELEASE_ASSETS

SEMVER = r"(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)"
LIMIT = 2_100_000_000
ID = re.compile(r"[0-9a-f]{40}")

def stable(tag):
    return isinstance(tag, str) and re.fullmatch("v" + SEMVER, tag) is not None and not tag.startswith("v0.")

def numbers(tag):
    return tuple(map(int, tag[1:].split(".")))

def tracked_version(pubspec):
    values = re.findall(r"^version:[ \t]+(\S+)[ \t]*$", pubspec, re.M)
    match = re.fullmatch("(" + SEMVER + r")\+([1-9]\d*)", values[0]) if len(values) == 1 else None
    if not match or not stable("v" + match[1]) or int(match[2]) > LIMIT:
        raise ValueError("Invalid stable version in pubspec.yaml.")
    return "v" + match[1], int(match[2])

def plan(tracked, previous, sha, runtime_changed, beta_floor=0):
    tag, code = tracked
    if previous is not None:
        old_tag, old_code, old_sha = previous
        if old_sha == sha:
            return old_tag, old_code
        if not runtime_changed and not (numbers(tag) > numbers(old_tag) and code > old_code):
            return None
        if numbers(tag) <= numbers(old_tag):
            major, minor, patch = numbers(old_tag)
            tag = f"v{major}.{minor}.{patch + 1}"
        code = max(code, old_code + 1)
    code = max(code, beta_floor + 1)
    if not 1 <= code <= LIMIT:
        raise ValueError("Android build code limit reached.")
    return tag, code

def verified_previous(release, payload, tagged, repo, cert):
    tag = release["tag_name"]
    manifest_asset = next((a for a in release["assets"] if a["name"] == "version.json"), None)
    assets = {a["name"]: a for a in release["assets"]}
    if len(assets) != len(release["assets"]) or set(assets) not in (LEGACY_ASSETS, RELEASE_ASSETS) or any(
        a.get("state") != "uploaded" or not isinstance(a.get("size"), int) or a["size"] <= 0
        for a in assets.values()
    ):
        raise ValueError("Previous stable release has incomplete assets.")
    digest = "sha256:" + hashlib.sha256(payload).hexdigest()
    if not manifest_asset or manifest_asset.get("digest") != digest:
        raise ValueError("Could not verify the previous stable release manifest digest.")
    data = json.loads(payload)
    code = data.get("versionCode")
    if (
        not ID.fullmatch(tagged)
        or data.get("sourceCommit") != tagged
        or data.get("version") != tag[1:]
        or data.get("signingCertificateSha256") != cert
        or data.get("apkUrl") != f"https://github.com/{repo}/releases/download/{tag}/miaugic.apk"
        or type(code) is not int
        or not 1 <= code <= LIMIT
    ):
        raise ValueError("Previous stable release metadata does not match its tag or signer.")
    return tag, code, tagged

def runtime_diff(old, new):
    subprocess.run(["git", "merge-base", "--is-ancestor", old, new], check=True)
    paths = subprocess.check_output(["git", "diff", "--no-renames", "--name-only", "-z", old, new]).split(b"\0")
    # Only exclude paths known not to be packaged. A rename is tested on both sides.
    return any(path and path not in {b"README.md", b"LICENSE", b"NOTICE", b"CHANGELOG.md"}
               and not path.startswith((b"docs/", b".github/", b"test/", b"scripts/"))
               for path in paths)

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("repo")
    parser.add_argument("sha")
    parser.add_argument("cert")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    if args.repo != "claralimasilva/miaugic" or not ID.fullmatch(args.sha) or not re.fullmatch("[0-9a-f]{64}", args.cert):
        raise ValueError("Unexpected repository, revision or signing certificate.")
    prefix = f"repos/{args.repo}"
    def gh(*parts):
        return subprocess.check_output(["gh", *parts])
    pages = json.loads(gh("api", "--paginate", "--slurp", f"{prefix}/releases?per_page=100"))
    releases = [release for page in pages for release in page]
    stable_releases = [
        rel for rel in releases if stable(rel["tag_name"]) and not rel["draft"] and not rel["prerelease"]
    ]
    last = max(stable_releases, key=lambda rel: numbers(rel["tag_name"]), default=None)
    beta_floor = max((
        int(rel["tag_name"].rsplit("-", 1)[-1])
        for rel in releases if rel["prerelease"] and not rel["draft"]
        and re.fullmatch(r"miaugic-private-beta-[1-9][0-9]*", rel["tag_name"])
    ), default=0)
    previous = None
    changed = True
    if last is not None:
        old_tag = last["tag_name"]
        old_ref = json.loads(gh("api", f"{prefix}/git/ref/tags/{old_tag}"))
        if old_ref["object"]["type"] != "commit":
            raise ValueError("Stable tag must identify the released commit directly.")
        previous = verified_previous(
            last, gh("release", "download", old_tag, "--repo", args.repo, "--pattern", "version.json", "--output", "-"),
            old_ref["object"]["sha"], args.repo, args.cert,
        )
        changed = runtime_diff(previous[2], args.sha)
    selected = plan(tracked_version(Path("pubspec.yaml").read_text()), previous, args.sha, changed, beta_floor)
    with args.output.open("a", encoding="utf-8") as out:
        if selected is None:
            print("eligible=false", file=out)
            print("No app changes or explicit release bump since the last stable release.")
            return
        tag, code = selected
        same_release = previous is not None and previous[2] == args.sha
        if not same_release:
            refs = json.loads(gh("api", f"{prefix}/git/matching-refs/tags/{tag}"))
            if any(ref["ref"] == f"refs/tags/{tag}" for ref in refs) or any(rel["tag_name"] == tag for rel in releases):
                raise ValueError(f"Reserved release tag {tag}; review the existing tag or draft. Nothing was overwritten.")
        print("eligible=true", f"version={tag[1:]}", f"version_code={code}", sep="\n", file=out)

if __name__ == "__main__":
    main()
