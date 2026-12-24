#!/bin/bash
# Notarizes an .app (zipped for upload) or a .dmg with the App Store Connect API key, waits for the
# verdict, prints Apple's log on rejection, then staples the ticket to the given path.
# Usage: notarize.sh <app|dmg>
set -euo pipefail
target=${1:?usage: notarize.sh <app|dmg>}
: "${APP_STORE_CONNECT_API_KEY_BASE64:?}" "${APP_STORE_CONNECT_KEY_ID:?}" "${APP_STORE_CONNECT_ISSUER_ID:?}"

# In RUNNER_TEMP, which the runner empties: the decoded key must not outlive a cancelled job, whose SIGTERM skips an
# EXIT-only trap.
work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/notarize.XXXXXX")
finito= # bash 3.2 con un trap EXIT esce con 0 dopo un errore di `set -u`: vale solo una fine dichiarata
trap 'esito=$?; rm -rf "$work"; [ -n "$finito" ] || exit $((esito ? esito : 1))' EXIT
trap 'exit 1' HUP INT TERM
key="$work/AuthKey.p8"
(umask 077 && printf '%s' "$APP_STORE_CONNECT_API_KEY_BASE64" | base64 -d > "$key")
auth=(--key "$key" --key-id "$APP_STORE_CONNECT_KEY_ID" --issuer "$APP_STORE_CONNECT_ISSUER_ID")

upload=$target
if [[ $target == *.app ]]; then
  upload="$work/$(basename "$target").zip"
  ditto -c -k --keepParent "$target" "$upload"
fi

result=$(xcrun notarytool submit "$upload" "${auth[@]}" --wait --output-format json)
status=$(plutil -extract status raw -o - - <<< "$result")
if [ "$status" != Accepted ]; then
  echo "::error::Notarization of $(basename "$target"): $status" >&2
  xcrun notarytool log "$(plutil -extract id raw -o - - <<< "$result")" "${auth[@]}" >&2 || true
  exit 1
fi
xcrun stapler staple "$target"
finito=1
