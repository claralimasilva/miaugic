"""Build or verify integrity metadata for the signed Miaugic APK family."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import zipfile

ABIS = ("arm64-v8a", "armeabi-v7a", "x86_64")
APK_LAYOUTS = {"miaugic.apk": set(ABIS), **{
    f"miaugic-{abi}.apk": {abi} for abi in ABIS
}}
METADATA = "apk-variants.json"
LEGACY_ASSETS = {"miaugic.apk", "miaugic.apk.sha256", "version.json"}
RELEASE_ASSETS = LEGACY_ASSETS | set(APK_LAYOUTS) | {METADATA}


def verify_apks(directory, tools, package, version, code, cert):
    variants = {}
    for name, expected_abis in APK_LAYOUTS.items():
        apk = directory / name
        result = subprocess.check_output(
            [str(tools / "apksigner"), "verify", "--print-certs", str(apk)], text=True,
        )
        signers = [
            line.rsplit(": ", 1)[-1].lower() for line in result.splitlines()
            if "certificate SHA-256 digest:" in line and not line.startswith("Source Stamp ")
        ]
        if signers != [cert]:
            raise ValueError(f"Unexpected signer in {name}")
        badging = subprocess.check_output(
            [str(tools / "aapt"), "dump", "badging", str(apk)], text=True,
        )
        header = next((line for line in badging.splitlines() if line.startswith("package: ")), "")
        prefix = f"package: name='{package}' versionCode='{code}' versionName='{version}'"
        if header != prefix and not header.startswith(prefix + " "):
            raise ValueError(f"Unexpected package or version in {name}")
        with zipfile.ZipFile(apk) as archive:
            libraries = [entry for entry in archive.namelist() if re.fullmatch(r"lib/[^/]+/[^/]+\.so", entry)]
        if {entry.split("/")[1] for entry in libraries} != expected_abis:
            raise ValueError(f"Unexpected native ABIs in {name}")
        if any(libraries.count(f"lib/{abi}/{lib}") != 1
               for abi in expected_abis for lib in ("libapp.so", "libflutter.so")):
            raise ValueError(f"Missing or duplicate Flutter library in {name}")
        with apk.open("rb") as fp:
            digest = hashlib.file_digest(fp, "sha256").hexdigest()
        variants[name] = {"abis": sorted(expected_abis), "sha256": digest, "size": apk.stat().st_size}
    return {"schema": 1, "package": package, "version": version, "versionCode": int(code),
            "signingCertificateSha256": cert, "apks": variants}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=("write", "check"))
    parser.add_argument("directory", type=Path)
    parser.add_argument("tools", type=Path)
    for field in ("package", "version", "code", "cert"):
        parser.add_argument(field)
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9a-f]{64}", args.cert):
        raise ValueError("Invalid expected signer")
    result = verify_apks(args.directory, args.tools, args.package, args.version, args.code, args.cert)
    metadata = args.directory / METADATA
    if args.mode == "write":
        metadata.write_text(json.dumps(result, sort_keys=True, indent=2) + "\n")
    elif json.loads(metadata.read_text()) != result:
        raise ValueError("APK integrity metadata does not match")
    if {file.name for file in args.directory.iterdir()} != RELEASE_ASSETS:
        raise ValueError("Unexpected release asset set")


if __name__ == "__main__":
    main()
