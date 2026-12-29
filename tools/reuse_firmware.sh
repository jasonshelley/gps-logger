#!/bin/bash
# Finds the logger firmware the last release on this line of history carried,
# and takes it as it is if nothing that goes into the firmware has changed
# since. The logger's version then only moves when its firmware does
# (docs/releases.md, "Two version numbers").
#
#   tools/reuse_firmware.sh owner/repo OUT_DIR
#
# Exit 0: OUT_DIR holds firmware.bin, .sig and .json. Exit 1: build a new one.
# Anything in doubt is a new build: that costs one logger update nobody
# needed, while reusing wrongly would leave a change out.
set -uo pipefail
repo=$1 out=$2

# Everything the firmware is built from.
inputs=(src include lib boards platformio.ini '*.csv' 'sdkconfig*' keys tools/fw_version.py)

fresh() { echo "New firmware: $1"; rm -rf "$out"; exit 1; }

# Only releases this commit already contains count, and only the newest one.
# An older match isn't good enough: after undoing a change, the logger has the
# higher number, so what was undone has to go out as a new version.
tag=$(git tag --merged HEAD | sed -nE 's/^(firmware-|.*-b)([0-9]+)$/\2 &/p' | sort -k1,1nr -k2,2r | head -1 | cut -d' ' -f2)
[ -n "$tag" ] || fresh "no earlier release in this branch's history"

rm -rf "$out"; mkdir -p "$out"
for f in firmware.bin firmware.sig firmware.json; do
  curl -sSfL --retry 3 --max-time 60 -o "$out/$f" "https://github.com/$repo/releases/download/$tag/$f" \
    || fresh "$tag has no $f to download"
done

read -r commit build sha < <(python3 -I -c '
import json, sys
j = json.load(open(sys.argv[1]))
print(j["commit"], int(j["build"]), j["sha256"])' "$out/firmware.json") || fresh "can't read $tag's firmware.json"
[[ $commit =~ ^[0-9a-f]{40}$ ]] && git cat-file -e "$commit^{commit}" 2>/dev/null || fresh "$tag's commit isn't here"

changed=$(git diff --name-only "$commit" HEAD -- "${inputs[@]}") || fresh "can't compare with $tag"
[ -z "$changed" ] || fresh "changed since version $build ($tag):
$changed"

# The same checks the logger makes.
[ "$(sha256sum "$out/firmware.bin" | cut -d' ' -f1)" = "$sha" ] || fresh "$tag's firmware doesn't match its checksum"
python3 -I -c '
import hashlib, struct, sys
d = open(sys.argv[1], "rb").read()
open(sys.argv[3], "wb").write(hashlib.sha256(d).digest() + struct.pack("<I", int(sys.argv[2])))' \
  "$out/firmware.bin" "$build" "$out/manifest.bin"
openssl dgst -sha256 -verify keys/firmware-signing.pub.pem -signature "$out/firmware.sig" "$out/manifest.bin" \
  || fresh "$tag's firmware signature doesn't check out"
rm "$out/manifest.bin"
echo "Same firmware as $tag: version $build"
