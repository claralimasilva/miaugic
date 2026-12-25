"""One-time recovery of already signed Miaugic 1.0.17. No compilation, signing or release creation."""
import base64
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
EARLIER = {**OLD, "tag": "v1.0.14", "versionCode": 2014}
PREVIOUS_TAG = "v1.0.16"
PREVIOUS_RELEASE = 491891544
PREVIOUS_SOURCE_RELEASE = 491891123
PREVIOUS_SOURCE_MANIFEST = (917994330, 304, "0161cdb8c0f7bc1d45eea3cfbbb434f2ccefacd26b46a2602a1e06263373fdb4")
PREVIOUS_PUBLIC = {
    "Miaugic-arm64-v8a-v1.0.16.apk": (37427390, "sha256:2a419960eac81d56aa120986e7ee12f4fad69a5ce26b4bf8efaf5d5794cd78e2"),
    "Miaugic-armeabi-v7a-v1.0.16.apk": (30611656, "sha256:593006b5d4dd70e3bf641a6f0fd3323b3face2095633f7038e4d2ad97e055da9"),
    "Miaugic-v1.0.16.apk": (104254393, "sha256:25b07018a1a5b9eae0c02ce3d3ce259f7952bd56fadb1b9fd947a7169481bf5b"),
    "Miaugic-x86_64-v1.0.16.apk": (39798959, "sha256:cb7d810e0254aa8684fbb150ba94f045cddce617c27bcdf80c92bec76f3ab75b"),
}
FEED_ENDPOINT = "https://miaugic-versao.vercel.app/version.json"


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
    preflight(cert)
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


def public_identity():
    repo = api(f"repos/{mirror.REPO}")
    if repo.get("id") != mirror.REPO_ID or repo.get("full_name") != mirror.REPO or repo.get("private") is not False:
        raise ValueError("Unexpected public downloads repository")
    release = api(f"repos/{mirror.REPO}/releases/latest")
    public_metadata(release)
    exact = api(f"repos/{mirror.REPO}/releases/{DEST_RELEASE}")
    public_metadata(exact)
    if exact.get("target_commitish") != release.get("target_commitish"):
        raise ValueError("Public target changed between exact and latest reads")
    main = api(f"repos/{mirror.REPO}/git/ref/heads/main")["object"]["sha"]
    target = mirror.checked_target(release, main)
    if not mirror.tag_matches(TAG, target):
        raise ValueError("Published tag missing")
    return release


def public_verified():
    public_identity()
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
    public_identity()


def feed_decision(old, deployed):
    if old == NEW and deployed in (OLD, NEW):
        return False
    if old not in (EARLIER, OLD) or deployed != OLD:
        raise ValueError("GitHub and deployed feed are not approved recovery states")
    return True


def graphql(query, variables):
    payload = json.dumps({"query": query, "variables": variables})
    result = json.loads(subprocess.check_output(
        ["gh", "api", "graphql", "--input", "-"], input=payload, text=True, timeout=30))
    if result.get("errors") or not isinstance(result.get("data"), dict):
        raise ValueError("GraphQL operation not authorized or failed")
    return result["data"]


def feed_snapshot():
    # Fail closed if this token cannot prove it can mutate the exact branch
    # using createCommitOnBranch's expectedHeadOid.
    data = graphql("""
      query {
        repository(owner:"claralimasilva",name:"miaugic") {
          viewerPermission
          ref(qualifiedName:"refs/heads/version-feed"){target{oid}}
        }
        __type(name:"CreateCommitOnBranchInput"){inputFields{name}}
      }
    """, {})
    repo = data.get("repository") or {}
    names = {f["name"] for f in (data.get("__type") or {}).get("inputFields", [])}
    if repo.get("viewerPermission") not in ("WRITE", "MAINTAIN", "ADMIN") or "expectedHeadOid" not in names:
        raise ValueError("Recovery token cannot prove write/CAS capability")
    ref = f"repos/{SOURCE}/git/ref/heads/version-feed"
    parent = mirror.sha(api(ref)["object"]["sha"])
    if (repo.get("ref") or {}).get("target", {}).get("oid") != parent:
        raise ValueError("Feed ref changed during permission check")
    base = mirror.sha(api(f"repos/{SOURCE}/git/commits/{parent}")["tree"]["sha"])
    tree = api(f"repos/{SOURCE}/git/trees/{base}")
    if tree.get("truncated") or [[e["path"], e["type"], e["mode"]] for e in tree["tree"]] != [["version.json", "blob", "100644"]]:
        raise ValueError("Feed contains unexpected files")
    old = json.loads(mirror.gh("api", f"repos/{SOURCE}/contents/version.json?ref={parent}", "-H", "Accept: application/vnd.github.raw+json"))
    return parent, old


def deployed_feed():
    request = urllib.request.Request(FEED_ENDPOINT, headers={"Cache-Control": "no-cache"})
    with urllib.request.urlopen(request, timeout=30) as stream:
        raw = stream.read(4097)
    if len(raw) > 4096:
        raise ValueError("Unexpected deployed feed size")
    return json.loads(raw)


def previous_proof(cert):
    prior = api(f"repos/{mirror.REPO}/releases/tags/{PREVIOUS_TAG}")
    if (prior.get("id") != PREVIOUS_RELEASE or prior.get("tag_name") != PREVIOUS_TAG or
            prior.get("draft") is not False or prior.get("prerelease") is not False or
            mirror.asset_plan(prior, PREVIOUS_PUBLIC)):
        raise ValueError("Previous public release differs")
    target = mirror.checked_target(prior, api(f"repos/{mirror.REPO}/git/ref/heads/main")["object"]["sha"])
    if not mirror.tag_matches(PREVIOUS_TAG, target):
        raise ValueError("Previous public tag missing")
    source = api(f"repos/{SOURCE}/releases/{PREVIOUS_SOURCE_RELEASE}")
    if (source.get("id") != PREVIOUS_SOURCE_RELEASE or source.get("tag_name") != PREVIOUS_TAG or
            source.get("draft") is not False or source.get("prerelease") is not False):
        raise ValueError("Previous source identity differs")
    assets = {a["name"]: a for a in source["assets"]}
    if len(assets) != len(source["assets"]):
        raise ValueError("Duplicate previous source asset")
    for name, (size, digest) in PREVIOUS_PUBLIC.items():
        private = name.replace("Miaugic", "miaugic").replace("-v1.0.16", "")
        asset = assets.get(private, {})
        if (asset.get("size"), asset.get("digest"), asset.get("state")) != (size, digest, "uploaded"):
            raise ValueError("Previous signed source/public digest mismatch")
    asset = assets.get("version.json", {})
    identifier, size, digest = PREVIOUS_SOURCE_MANIFEST
    if (asset.get("id"), asset.get("size"), asset.get("digest"), asset.get("state")) != (identifier, size, "sha256:" + digest, "uploaded"):
        raise ValueError("Previous source manifest differs")
    payload = subprocess.check_output(["gh", "api", f"repos/{SOURCE}/releases/assets/{identifier}",
                                       "-H", "Accept: application/octet-stream"], timeout=30)
    if len(payload) != size or hashlib.sha256(payload).hexdigest() != digest:
        raise ValueError("Previous source manifest bytes differ")
    previous = json.loads(payload)
    ref = api(f"repos/{SOURCE}/git/ref/tags/{PREVIOUS_TAG}")
    if (previous.get("version"), previous.get("versionCode"), previous.get("signingCertificateSha256"),
            previous.get("sourceCommit")) != ("1.0.16", 2016, cert, ref.get("object", {}).get("sha")) or ref.get("object", {}).get("type") != "commit":
        raise ValueError("Previous release version/signer differs")
    latest = api(f"repos/{mirror.REPO}/releases/latest")
    if latest.get("id") == DEST_RELEASE:
        public_identity()
    elif latest.get("id") != PREVIOUS_RELEASE or latest.get("tag_name") != PREVIOUS_TAG:
        raise ValueError("A different public release is latest")


def preflight(cert):
    if not re.fullmatch(r"[0-9a-f]{64}", cert):
        raise ValueError("Invalid certificate")
    parent, old = feed_snapshot()
    deployed = deployed_feed()
    update = feed_decision(old, deployed)
    previous_proof(cert)
    require_current()
    return parent, old, update


def advance(cert):
    require_current()
    parent, old, update = preflight(cert)
    public_verified()
    require_current()
    if not update:
        return
    # Check GitHub and the deployed predecessor again after slow downloads.
    current, current_old = feed_snapshot()
    if current != parent or current_old != old or not feed_decision(current_old, deployed_feed()):
        raise ValueError("Feed advanced concurrently")
    # Final target identity read precedes the atomic, one-file CAS mutation.
    require_current()
    public_identity()
    data = graphql("""
      mutation($input:CreateCommitOnBranchInput!){
        createCommitOnBranch(input:$input){commit{oid parents(first:1){nodes{oid}}}}
      }
    """, {"input": {"branch": {"repositoryNameWithOwner": SOURCE, "branchName": "version-feed"},
                      "expectedHeadOid": parent,
                      "message": {"headline": "Recover Miaugic 1.0.17 public version metadata"},
                      "fileChanges": {"additions": [{"path": "version.json",
                          "contents": base64.b64encode((json.dumps(NEW, indent=2) + "\n").encode()).decode()}]}}})
    committed = (data.get("createCommitOnBranch") or {}).get("commit") or {}
    commit = mirror.sha(committed.get("oid"))
    if committed.get("parents", {}).get("nodes") != [{"oid": parent}]:
        raise ValueError("Unexpected CAS commit parent")
    new_head, actual = feed_snapshot()
    if new_head != commit or actual != NEW:
        raise ValueError("Could not verify new feed commit")


def main():
    authorized(os.environ)
    mode = sys.argv[1]
    cert = os.environ["CERT_SHA256"].replace(":", "").lower()
    if mode == "preflight":
        preflight(cert)
        return
    if mode == "feed":
        advance(cert)
        return
    directory, tools = map(Path, sys.argv[2:4])
    if mode == "obtain":
        obtain(directory, tools, cert)
    elif mode == "mirror":
        verify_local(directory, tools, cert)
        mirror.mirror(directory, TAG, CODE, cert, tools, required_release_id=DEST_RELEASE)
    else:
        raise ValueError("Unexpected recovery mode")


if __name__ == "__main__":
    main()
