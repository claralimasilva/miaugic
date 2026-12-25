"""One-time recovery of already signed Miaugic 1.0.17. No compilation, signing or release creation."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import urllib.request

import mirror_release as mirror
import verify_release_apks as verify

SOURCE = "claralimasilva/miaugic"
SOURCE_REPO_ID = 1502547691
SOURCE_RELEASE = 497363936
SOURCE_SHA = "d0175e524eee187dd09567bea567cdc5b42e82ef"
DEST_RELEASE = 497364294
TAG = "v1.0.17"
VERSION = "1.0.17"
CODE = 2017
PACKAGE = mirror.PACKAGE
ASSETS = {
    "apk-variants.json": (940830435, 1014, "b13bfec5f61e2f67b906af5fe37e9612891821597687966d520dc8bf48c5df59"),
    "miaugic-arm64-v8a.apk": (940830347, 37427390, "2be1023ffc1216d52edf3e06d79fcb51f716c491bc791ae822f9111743aed647"),
    "miaugic-armeabi-v7a.apk": (940830357, 30660808, "e1627246aad4e4aeaabb962aabbf2007bc4878b6f4795a05381b02e049722b32"),
    "miaugic-x86_64.apk": (940830429, 39798959, "6f72cce24e46634b1dedc7df0439f715fae5c51ce0314b50aadbf9fe9f6d4d3b"),
    "miaugic.apk": (940830348, 104303545, "b66a63c723060f95bd005ab2eeecb4d42ffc0af7e56ac8eba50da54bb8a27425"),
    "miaugic.apk.sha256": (940830344, 78, "e38f9643ae263ad976a0f1071573546760317309df019cc3eb8dc99da82e10ea"),
    "version.json": (940830366, 304, "bfb9809806ea7c49905a949553dc2d69288f7ca0abf4184fec2c32db2106106a"),
}
PUBLIC_ASSETS = {
    ("Miaugic-" + TAG + ".apk" if name == "miaugic.apk"
     else "Miaugic-" + name.removeprefix("miaugic-").removesuffix(".apk") + "-" + TAG + ".apk"):
    (size, "sha256:" + digest)
    for name, (_, size, digest) in ASSETS.items() if name.endswith(".apk")
}
OLD = {"schema": 1, "app": "miaugic", "tag": "v1.0.16", "versionCode": 2016}
NEW = {**OLD, "tag": TAG, "versionCode": CODE}


def api(path, *args):
    return json.loads(mirror.gh("api", path, *args))


def authorized(env):
    if (env.get("GITHUB_REPOSITORY") != SOURCE or
            env.get("GITHUB_REPOSITORY_ID") != str(SOURCE_REPO_ID) or
            env.get("GITHUB_REF") != "refs/heads/main" or
            env.get("GITHUB_EVENT_NAME") not in ("push", "workflow_dispatch")):
        raise ValueError("Recovery runs only from the authorized main workflow")
    return mirror.sha(env.get("GITHUB_SHA"))


def require_current():
    revision = authorized(os.environ)
    if api(f"repos/{SOURCE}/git/ref/heads/main")["object"]["sha"] != revision:
        raise ValueError("Recovery main has advanced; no mutation allowed")


def source_metadata(release, tag):
    if (release.get("id") != SOURCE_RELEASE or release.get("tag_name") != TAG or
            release.get("draft") is not False or release.get("prerelease") is not False or
            release.get("published_at") != "2026-12-25T13:42:13Z" or
            release.get("created_at") != "2026-12-25T13:31:58Z" or tag.get("ref") != f"refs/tags/{TAG}" or
            tag.get("object", {}).get("type") != "commit" or tag.get("object", {}).get("sha") != SOURCE_SHA):
        raise ValueError("Official source release/tag identity differs")
    actual = {}
    for asset in release["assets"]:
        name = asset["name"]
        if name in actual or asset.get("state") != "uploaded":
            raise ValueError("Unexpected official source asset")
        actual[name] = (asset["id"], asset["size"], asset["digest"])
    expected = {name: (identifier, size, "sha256:" + digest) for name, (identifier, size, digest) in ASSETS.items()}
    if actual != expected:
        raise ValueError("Official source asset set differs")


def verify_local(directory, tools, cert):
    if not re.fullmatch(r"[0-9a-f]{64}", cert):
        raise ValueError("Invalid permanent certificate")
    if {entry.name for entry in directory.iterdir()} != set(ASSETS):
        raise ValueError("Unexpected recovered file set")
    for name, (_, size, digest) in ASSETS.items():
        file = directory / name
        with file.open("rb") as stream:
            if file.stat().st_size != size or hashlib.file_digest(stream, "sha256").hexdigest() != digest:
                raise ValueError("Recovered bytes do not match pinned official source")
    metadata = json.loads((directory / "version.json").read_text())
    if metadata != {"version": VERSION, "versionCode": CODE,
                    "apkUrl": f"https://github.com/{SOURCE}/releases/download/{TAG}/miaugic.apk",
                    "signingCertificateSha256": cert, "sourceCommit": SOURCE_SHA}:
        raise ValueError("Official version metadata differs")
    if (directory / "miaugic.apk.sha256").read_text().split() != [ASSETS["miaugic.apk"][2], "miaugic.apk"]:
        raise ValueError("Official checksum file differs")
    if verify.verify_apks(directory, tools, PACKAGE, VERSION, CODE, cert) != json.loads((directory / "apk-variants.json").read_text()):
        raise ValueError("Official APK manifest differs")


def obtain(directory, tools, cert):
    require_current()
    repo = api(f"repos/{SOURCE}")
    if repo.get("id") != SOURCE_REPO_ID or repo.get("full_name") != SOURCE:
        raise ValueError("Unexpected source repository")
    source_metadata(api(f"repos/{SOURCE}/releases/{SOURCE_RELEASE}"), api(f"repos/{SOURCE}/git/ref/tags/{TAG}"))
    directory.mkdir()
    for name, (identifier, _, _) in ASSETS.items():
        with (directory / name).open("xb") as output:
            subprocess.run(["gh", "api", f"repos/{SOURCE}/releases/assets/{identifier}",
                            "-H", "Accept: application/octet-stream"], stdout=output, check=True, timeout=120)
    verify_local(directory, tools, cert)
    source_metadata(api(f"repos/{SOURCE}/releases/{SOURCE_RELEASE}"), api(f"repos/{SOURCE}/git/ref/tags/{TAG}"))


def public_metadata(release):
    if (release.get("id") != DEST_RELEASE or release.get("tag_name") != TAG or
            release.get("draft") is not False or release.get("prerelease") is not False):
        raise ValueError("Public release is not the exact final recovery")
    if mirror.asset_plan(release, PUBLIC_ASSETS):
        raise ValueError("Public release is incomplete")
    for asset in release["assets"]:
        if asset.get("browser_download_url") != f"https://github.com/{mirror.REPO}/releases/download/{TAG}/{asset['name']}":
            raise ValueError("Public download URL differs")


def public_verified():
    repo = api(f"repos/{mirror.REPO}")
    if repo.get("id") != mirror.REPO_ID or repo.get("full_name") != mirror.REPO or repo.get("private") is not False:
        raise ValueError("Unexpected public downloads repository")
    release = api(f"repos/{mirror.REPO}/releases/latest")
    public_metadata(release)
    public_metadata(api(f"repos/{mirror.REPO}/releases/{DEST_RELEASE}"))
    main = api(f"repos/{mirror.REPO}/git/ref/heads/main")["object"]["sha"]
    target = mirror.checked_target(release, main)
    if not mirror.tag_matches(TAG, target):
        raise ValueError("Published tag missing")
    for name, (size, digest) in PUBLIC_ASSETS.items():
        # Public anonymous GET, not a token-assisted access to a private draft.
        url = f"https://github.com/{mirror.REPO}/releases/download/{TAG}/{name}"
        with urllib.request.urlopen(url, timeout=120) as stream:
            hasher = hashlib.sha256()
            total = 0
            while (block := stream.read(1024 * 1024)):
                total += len(block)
                if total > size:
                    raise ValueError("Unexpected public download size")
                hasher.update(block)
        if total != size or "sha256:" + hasher.hexdigest() != digest:
            raise ValueError("Public download bytes differ")
    public_metadata(api(f"repos/{mirror.REPO}/releases/latest"))


def feed_decision(old):
    if old == NEW:
        return False
    if old != OLD:
        raise ValueError("Feed is neither the preceding version nor recovery version")
    return True


def advance():
    require_current()
    ref = f"repos/{SOURCE}/git/ref/heads/version-feed"
    parent = mirror.sha(api(ref)["object"]["sha"])
    base = mirror.sha(api(f"repos/{SOURCE}/git/commits/{parent}")["tree"]["sha"])
    tree = api(f"repos/{SOURCE}/git/trees/{base}")
    if [[e["path"], e["type"], e["mode"]] for e in tree["tree"]] != [["version.json", "blob", "100644"]]:
        raise ValueError("Feed contains unexpected files")
    old = json.loads(mirror.gh("api", f"repos/{SOURCE}/contents/version.json?ref={parent}", "-H", "Accept: application/vnd.github.raw+json"))
    update = feed_decision(old)
    public_verified()
    require_current()
    if not update:
        return
    payload = json.dumps({"base_tree": base, "tree": [{"path": "version.json", "mode": "100644",
         "type": "blob", "content": json.dumps(NEW, indent=2) + "\n"}]})
    def post(path, data):
        return json.loads(subprocess.check_output(["gh", "api", "--method", "POST", path, "--input", "-"],
            input=data, text=True, timeout=30))
    new_tree = mirror.sha(post(f"repos/{SOURCE}/git/trees", payload)["sha"])
    commit = mirror.sha(post(f"repos/{SOURCE}/git/commits", json.dumps({"message": "Recover Miaugic 1.0.17 public version metadata",
        "tree": new_tree, "parents": [parent]}))["sha"])
    require_current()
    if api(ref)["object"]["sha"] != parent:
        raise ValueError("Feed advanced concurrently")
    mirror.gh("api", "--method", "PATCH", f"repos/{SOURCE}/git/refs/heads/version-feed", "-f", f"sha={commit}", "-F", "force=false")
    if api(ref)["object"]["sha"] != commit:
        raise ValueError("Could not verify new feed commit")


def main():
    authorized(os.environ)
    mode = sys.argv[1]
    if mode == "feed":
        advance()
        return
    directory, tools = map(Path, sys.argv[2:4])
    cert = os.environ["CERT_SHA256"].replace(":", "").lower()
    if mode == "obtain":
        obtain(directory, tools, cert)
    elif mode == "mirror":
        verify_local(directory, tools, cert)
        mirror.mirror(directory, TAG, CODE, cert, tools, required_release_id=DEST_RELEASE)
    else:
        raise ValueError("Unexpected recovery mode")


if __name__ == "__main__":
    main()
