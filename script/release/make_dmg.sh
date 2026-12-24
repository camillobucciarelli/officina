#!/bin/bash
# Packs the app into a compressed DMG with an Applications link for drag-and-drop install, then signs it.
# Usage: SIGNING_IDENTITY=<hash> make_dmg.sh <app> <dmg>
set -euo pipefail
app=${1:?usage: make_dmg.sh <app> <dmg>}
dmg=${2:?usage: make_dmg.sh <app> <dmg>}
identity=${SIGNING_IDENTITY:?}

staging=$(mktemp -d)
finito= # bash 3.2 con un trap EXIT esce con 0 dopo un errore di `set -u`: vale solo una fine dichiarata
trap 'esito=$?; rm -rf "$staging"; [ -n "$finito" ] || exit $((esito ? esito : 1))' EXIT
ditto "$app" "$staging/$(basename "$app")"
ln -s /Applications "$staging/Applications"
mkdir -p "$(dirname "$dmg")"
hdiutil create -volname "$(basename "$app" .app)" -srcfolder "$staging" -fs HFS+ -format UDZO -ov "$dmg"
codesign --force --timestamp --sign "$identity" "$dmg"
finito=1
