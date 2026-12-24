#!/bin/bash
# Uploads an IPA (or, with macos, the Mac App Store .pkg, postino#325) to App Store Connect (TestFlight) with the API key. altool reads AuthKey_<id>.p8 from
# API_PRIVATE_KEYS_DIR, a temporary directory deleted on exit. App Store Connect refuses a build number already
# uploaded for the version, so a rerun of a released version fails here: that is the only duplicate guard.
# Usage: testflight_upload.sh <ipa|pkg> [ios|macos]
set -euo pipefail
package=${1:?usage: testflight_upload.sh <ipa|pkg> [ios|macos]}
platform=${2:-ios}
[[ $platform == ios || $platform == macos ]] || { echo "::error::Not ios or macos: $platform" >&2; exit 1; }
: "${APP_STORE_CONNECT_API_KEY_BASE64:?}" "${APP_STORE_CONNECT_KEY_ID:?}" "${APP_STORE_CONNECT_ISSUER_ID:?}"
[ -f "$package" ] || { echo "::error::Nothing to upload at $package" >&2; exit 1; }

keys=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/asc-key.XXXXXX")
# A cancelled job gets SIGTERM, which skips an EXIT-only trap: the decoded key must not outlive the run.
finito= # bash 3.2 con un trap EXIT esce con 0 dopo un errore di `set -u`: vale solo una fine dichiarata
trap 'esito=$?; rm -rf "$keys"; [ -n "$finito" ] || exit $((esito ? esito : 1))' EXIT
trap 'exit 1' HUP INT TERM
(umask 077 && printf '%s' "$APP_STORE_CONNECT_API_KEY_BASE64" | base64 -d > "$keys/AuthKey_$APP_STORE_CONNECT_KEY_ID.p8")
# altool sometimes times out fetching Defaults.properties from Apple (packet loss, postino#299): only that error is retried,
# 4 attempts in all, waiting 30/60/120 s (UPLOAD_RETRY_WAIT_UNIT overrides the 30 s, for the self-check).
log="$keys/upload.log"
wait=${UPLOAD_RETRY_WAIT_UNIT:-30}
for attempt in 1 2 3 4; do
  rc=0
  API_PRIVATE_KEYS_DIR=$keys xcrun altool --upload-app -t "$platform" -f "$package" \
    --apiKey "$APP_STORE_CONNECT_KEY_ID" --apiIssuer "$APP_STORE_CONNECT_ISSUER_ID" 2>&1 | tee "$log" || rc=${PIPESTATUS[0]}
  [ "$rc" -eq 0 ] && finito=1 && exit 0
  if [ "$attempt" -lt 4 ] && grep -Fq 'Defaults.properties' "$log"; then
    echo "::warning::altool could not fetch Defaults.properties (attempt $attempt of 4), retrying in ${wait}s" >&2
    sleep "$wait"
    wait=$((wait * 2))
  else
    exit "$rc"
  fi
done
