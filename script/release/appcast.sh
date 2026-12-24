#!/bin/bash
# Writes the Sparkle appcast (postino#122) of a notarized DMG: one item whose enclosure is <download url prefix><dmg name>,
# sparkle:version and sparkle:shortVersionString read from the app inside (CFBundleVersion, X.Y.Z), the DMG's
# EdDSA signature and, since the app sets SURequireSignedFeed, the feed's own. Then checks the result as Sparkle
# would: a feed that does not verify never leaves the job.
# The private key goes from SPARKLE_ED_PRIVATE_KEY to the tools' stdin: never on disk, never in argv.
# Sparkle's tools are downloaded here at a fixed checksum, not taken from the app's build: they see the private key.
# SPARKLE_BIN overrides them, for the self-check.
# Usage: SPARKLE_ED_PRIVATE_KEY=<key> appcast.sh <dmg> <download url prefix> <appcast out>
set -euo pipefail
dmg=${1:?usage: appcast.sh <dmg> <download url prefix> <appcast out>}
prefix=${2:?usage: appcast.sh <dmg> <download url prefix> <appcast out>}
out=${3:?usage: appcast.sh <dmg> <download url prefix> <appcast out>}
if [ -z "${SPARKLE_ED_PRIVATE_KEY:-}" ]; then
  echo "::error::SPARKLE_ED_PRIVATE_KEY is not set" >&2
  exit 1
fi
key() { printf '%s' "$SPARKLE_ED_PRIVATE_KEY"; }

# A folder with this DMG alone: generate_appcast lists every archive it finds there.
work=$(mktemp -d)
tools=$(mktemp -d)
finito= # bash 3.2 con un trap EXIT esce con 0 dopo un errore di `set -u`: vale solo una fine dichiarata
trap 'esito=$?; rm -rf "$work" "$tools"; [ -n "$finito" ] || exit $((esito ? esito : 1))' EXIT
bin=${SPARKLE_BIN:-$tools/sparkle/bin}
if [ -z "${SPARKLE_BIN:-}" ]; then
  # The archive and checksum of Sparkle's Package.swift, 2.11.0.
  curl -fsSL --retry 3 -o "$tools/sparkle.zip" \
    https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-for-Swift-Package-Manager.zip
  echo "f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15  $tools/sparkle.zip" | shasum -a 256 -c - > /dev/null
  ditto -x -k "$tools/sparkle.zip" "$tools/sparkle"
fi
cp "$dmg" "$work/"
key | "$bin/generate_appcast" --ed-key-file - --download-url-prefix "$prefix" -o "$work/appcast.xml" "$work"

grep -q "url=\"$prefix$(basename "$dmg")\"" "$work/appcast.xml" || { echo "::error::Appcast enclosure is not $prefix$(basename "$dmg")" >&2; exit 1; }
grep -q 'sparkle-signatures' "$work/appcast.xml" || { echo "::error::Appcast is not signed (SURequireSignedFeed)" >&2; exit 1; }
key | "$bin/sign_update" --verify --ed-key-file - "$work/appcast.xml"
signature=$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' "$work/appcast.xml")
# generate_appcast only warns, and leaves the DMG unsigned, when the key is not the app's SUPublicEDKey.
test -n "$signature" || { echo "::error::DMG not signed: SPARKLE_ED_PRIVATE_KEY does not match SUPublicEDKey?" >&2; exit 1; }
key | "$bin/sign_update" --verify --ed-key-file - "$dmg" "$signature"
cp "$work/appcast.xml" "$out"
finito=1
