"""Verify release archive profiles and, when requested, their upload signatures."""
import argparse
import os
import re
import subprocess
import sys
import zipfile


def run(*command):
    return subprocess.check_output(
        command, stderr=subprocess.STDOUT, text=True,
        env={**os.environ, "LC_ALL": "C"},
    )


def verify_profiles(path, prefix):
    with zipfile.ZipFile(path) as archive:
        for suffix in ("prof", "profm"):
            entry = prefix + "baseline." + suffix
            try:
                size = archive.getinfo(entry).file_size
            except KeyError:
                size = 0
            if not size:
                raise ValueError(f"Missing or empty profile: {entry} in {path}")
            print(f"OK: {entry} ({size} bytes)")


def normalize_fingerprint(value):
    normalized = value.replace(":", "").strip().lower()
    if not re.fullmatch(r"[a-f0-9]{64}", normalized):
        raise ValueError("Invalid SHA-256 certificate fingerprint")
    return normalized


def verify_signatures(apk, aab, apksigner, jarsigner, keytool):
    bundle_verification = run(jarsigner, "-J-Duser.language=en", "-J-Duser.country=US",
                              "-verify", "-certs", aab)
    if ("jar verified" not in bundle_verification
            or "jar is unsigned" in bundle_verification
            or "unsigned entries" in bundle_verification):
        raise ValueError("AAB is unsigned or signature verification failed")
    with zipfile.ZipFile(aab) as archive:
        if not any(re.fullmatch(r"META-INF/[^/]+\.(RSA|DSA|EC)", entry, re.I)
                   for entry in archive.namelist()):
            raise ValueError("AAB signature block missing")

    apk_verification = run(apksigner, "verify", "--print-certs", apk)
    apk_fingerprints = re.findall(
        r"(?:Signer #\d+|V\d+ Signer:) certificate SHA-256 digest:\s*([a-fA-F0-9:]+)",
        apk_verification,
    )
    # Recent build-tools report the same signing certificate once per signature scheme.
    unique_apk_fingerprints = {normalize_fingerprint(value) for value in apk_fingerprints}
    bundle_certificates = run(keytool, "-J-Duser.language=en", "-J-Duser.country=US",
                              "-printcert", "-jarfile", aab)
    # keytool lists a signer's certificate chain. Only the leaf is the upload identity.
    signers = re.split(r"(?m)^Signer #\d+:\s*$", bundle_certificates)[1:]
    bundle_fingerprints = [re.search(r"SHA256:\s*([a-fA-F0-9:]+)", signer)
                           for signer in signers]
    if len(unique_apk_fingerprints) != 1 or len(bundle_fingerprints) != 1 or not bundle_fingerprints[0]:
        raise ValueError("Expected exactly one identifiable APK and AAB signer")
    apk_fingerprint = next(iter(unique_apk_fingerprints))
    bundle_fingerprint = normalize_fingerprint(bundle_fingerprints[0].group(1))
    if apk_fingerprint != bundle_fingerprint:
        raise ValueError("APK and AAB signer SHA-256 fingerprints differ")
    expected = os.environ.get("SHINPHONY_EXPECTED_UPLOAD_CERT_SHA256")
    if expected is not None and apk_fingerprint != normalize_fingerprint(expected):
        raise ValueError("Release signer differs from expected upload certificate")
    print(f"OK: APK and AAB signer SHA-256 match ({apk_fingerprint})")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("apk")
    parser.add_argument("aab")
    parser.add_argument("--apksigner")
    parser.add_argument("--jarsigner")
    parser.add_argument("--keytool", default="keytool")
    args = parser.parse_args()
    try:
        if args.apksigner or args.jarsigner:
            if not (args.apksigner and args.jarsigner):
                raise ValueError("Both APK and AAB signature verifiers are required")
            verify_signatures(args.apk, args.aab, args.apksigner, args.jarsigner, args.keytool)
        verify_profiles(args.apk, "assets/dexopt/")
        verify_profiles(args.aab, "BUNDLE-METADATA/com.android.tools.build.profiles/")
    except (ValueError, OSError, zipfile.BadZipFile, subprocess.CalledProcessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
