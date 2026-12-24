#!/bin/bash
# Carica un AAB su Google Play e lo mette nel track di GOOGLE_PLAY_TRACK con lo stato di GOOGLE_PLAY_RELEASE_STATUS, come
# account di servizio, con la Google Play Developer API v3. L'app è quella del package scritto nell'AAB.
# - Si può rilanciare con lo stesso AAB: se il suo versionCode è già in un track non cambia nulla; se Play ha già il file
#   ma in nessun track, lo assegna senza ricaricarlo. Lo stesso versionCode con byte diversi è un errore.
# - Se il track ha già un versionCode più alto si ferma con un avviso: assegnarlo riporterebbe indietro i tester.
# - Un solo edit, valido per intero al commit. L'API modifica solo un'app che ha già un AAB: il primo si carica a mano dalla
#   Play Console, che finché l'app è in bozza accetta solo release `draft`: in quel caso l'edit si rifà come bozza.
# - Stato: completed (predefinito) o draft, anche scritto COMPLETED o DRAFT. I rilasci graduali e il track production, che
#   si promuove a mano dalla Play Console, sono rifiutati prima di ogni richiesta.
# Uso: ANDROID_HOME=... PLAY_SERVICE_ACCOUNT_JSON_BASE64=... [GOOGLE_PLAY_TRACK=internal] [GOOGLE_PLAY_RELEASE_STATUS=completed]
#      play_upload.sh <aab>
# PLAY_ENDPOINT sostituisce gli indirizzi di Google nel test; vale solo verso 127.0.0.1, perché riceve le credenziali.
set -euo pipefail
qui=$(cd "$(dirname "$0")" && pwd)

errore() {
  echo "::error::Google Play: $1" >&2
  exit 1
}

aab=${1:?uso: play_upload.sh <aab>}
: "${PLAY_SERVICE_ACCOUNT_JSON_BASE64:?}"
# Una variabile di repo non impostata arriva vuota.
track=${GOOGLE_PLAY_TRACK:-}
[[ $track =~ [^[:space:]] ]] || track=internal
stato=$(tr 'A-Z' 'a-z' <<< "${GOOGLE_PLAY_RELEASE_STATUS:-}")
[[ $stato =~ [^[:space:]] ]] || stato=completed
case "$stato" in
  completed | draft) ;;
  *) errore "GOOGLE_PLAY_RELEASE_STATUS deve essere completed o draft." ;;
esac
[[ $track =~ ^[A-Za-z0-9:_-]+$ ]] || errore "GOOGLE_PLAY_TRACK non è il nome di un track."
[ "$track" != production ] || errore "GOOGLE_PLAY_TRACK è production, che si promuove a mano dalla Play Console."
[[ ${PLAY_ENDPOINT:-} =~ ^(http://127\.0\.0\.1:[0-9]+)?$ ]] || errore "PLAY_ENDPOINT vale solo per 127.0.0.1."
api=${PLAY_ENDPOINT:-https://androidpublisher.googleapis.com}
manifest=$("$qui/android_manifest.sh" "$aab")
read -r package codice nome <<< "$manifest"

tmp=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/play.XXXXXX")
edit=
# Un edit senza commit si elimina, così non resta aperto. Un job annullato riceve SIGTERM: la chiave non deve restare.
abbandona() {
  [ -z "$edit" ] || curl --silent --max-time 60 -H @"$tmp/auth" -X DELETE "$base/$edit" > /dev/null 2>&1 || true
  edit=
}
trap 'abbandona; rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
umask 077

{ printf '%s' "$PLAY_SERVICE_ACCOUNT_JSON_BASE64" | base64 -d > "$tmp/account.json"; } 2> /dev/null &&
  email=$(jq -er .client_email "$tmp/account.json" 2> /dev/null) &&
  jq -er .private_key "$tmp/account.json" > "$tmp/key.pem" 2> /dev/null ||
  errore "PLAY_SERVICE_ACCOUNT_JSON_BASE64 non è la chiave JSON di un account di servizio, in base64."

# chiama <che cosa> <argomenti di curl...>: il corpo resta in $tmp/risposta. Conta la risposta, non l'exit code di curl: va
# bene solo un 200 con un oggetto JSON senza `error`. Altrimenti stampa il motivo di Google ed esce con 1.
chiama() {
  local cosa=$1 http
  shift
  : > "$tmp/risposta"
  http=$(curl --silent --show-error --connect-timeout 30 --max-time 1800 --output "$tmp/risposta" --write-out '%{http_code}' "$@") || true
  if [ "$http" != 200 ] || ! jq -e 'type == "object" and (has("error") | not)' "$tmp/risposta" > /dev/null 2>&1; then
    jq -er '.error_description // .error.message' "$tmp/risposta" >&2 2> /dev/null || head -c 2000 "$tmp/risposta" >&2
    echo "::error::Google Play: $cosa non riuscito (HTTP $http)." >&2
    return 1
  fi
}
play() { # <che cosa> <argomenti di curl...>
  local cosa=$1
  shift
  chiama "$cosa" -H @"$tmp/auth" "$@"
}
# controlla <espressione jq vera se la risposta è quella attesa> <messaggio>
controlla() {
  jq -e --arg c "$codice" --arg t "$track" --arg s "$stato" --arg e "$edit" --arg h "${sha:-}" "$1" "$tmp/risposta" > /dev/null || {
    echo "::error::Google Play: $2" >&2
    return 1
  }
}

# Token OAuth: un JWT firmato RS256 con la chiave dell'account. JWT, chiave e token passano da file 0600, mai dagli argomenti.
b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
dati=$(jq -cn --arg iss "$email" --argjson iat "$(date +%s)" '{iss: $iss, iat: $iat, exp: ($iat + 600),
  scope: "https://www.googleapis.com/auth/androidpublisher", aud: "https://oauth2.googleapis.com/token"}')
jwt="$(printf '%s' '{"alg":"RS256","typ":"JWT"}' | b64url).$(printf '%s' "$dati" | b64url)"
firma=$(printf '%s' "$jwt" | openssl dgst -sha256 -sign "$tmp/key.pem" -binary | b64url) || errore "chiave dell'account non valida."
printf '%s.%s' "$jwt" "$firma" > "$tmp/jwt"
token_url=https://oauth2.googleapis.com/token
[ -z "${PLAY_ENDPOINT:-}" ] || token_url=$PLAY_ENDPOINT/token
chiama "accesso dell'account di servizio" --retry 3 --data-urlencode grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer \
  --data-urlencode assertion@"$tmp/jwt" "$token_url" || exit 1
token=$(jq -r '.access_token // ""' "$tmp/risposta")
[ -n "$token" ] || errore "nessun access token nella risposta."
echo "::add-mask::$token"
printf 'Authorization: Bearer %s\n' "$token" > "$tmp/auth"

base=$api/androidpublisher/v3/applications/$package/edits
sha=$(openssl dgst -sha256 -r "$aab" | cut -d ' ' -f 1)

# pubblica: un edit, dall'apertura al commit. Usa $stato; ritorna 1 a ogni errore e lascia l'edit da abbandonare.
# Senza corpo un POST manda comunque Content-Length: 0, che Google pretende.
pubblica() {
  local caricato alto
  play "apertura dell'edit" -X POST -H 'Content-Length: 0' "$base" || return 1
  edit=$(jq -r '.id // ""' "$tmp/risposta")
  [[ $edit =~ ^[A-Za-z0-9_-]+$ ]] || { edit=; echo "::error::Google Play: edit senza ID." >&2; return 1; }

  play "elenco degli AAB" --retry 3 "$base/$edit/bundles" || return 1
  caricato=$(jq -r --argjson c "$codice" '.bundles[]? | select(.versionCode == $c) | .sha256' "$tmp/risposta") || return 1
  if [ -n "$caricato" ] && [ "$caricato" != "$sha" ]; then
    echo "::error::Google Play: il versionCode $codice è già caricato con un contenuto diverso: serve un nuovo tag." >&2
    return 1
  fi
  play "elenco dei track" --retry 3 "$base/$edit/tracks" || return 1
  if controlla 'any(.tracks[]?.releases[]?.versionCodes[]?; . == $c)' '' 2> /dev/null; then
    esito="versionCode $codice ($nome) è già su Google Play: nessuna modifica."
    return 0
  fi
  alto=$(jq -r --arg t "$track" '[.tracks[]? | select(.track == $t) | .releases[]?.versionCodes[]? | tonumber] | max // 0' "$tmp/risposta") || return 1
  if [ "$alto" -gt "$codice" ]; then
    esito="::warning::Google Play: il track ha già il versionCode $alto, più alto di $codice: nessuna modifica."
    return 0
  fi

  if [ -z "$caricato" ]; then
    play "caricamento dell'AAB" -X POST -H 'Content-Type: application/octet-stream' -T "$aab" \
      "$api/upload/androidpublisher/v3/applications/$package/edits/$edit/bundles?uploadType=media" || return 1
    controlla '(.versionCode | tostring) == $c and .sha256 == $h' "l'AAB ricevuto non è quello inviato ($codice)." || return 1
  fi
  jq -cn --arg n "$nome" --arg c "$codice" --arg s "$stato" --arg t "$track" \
    '{track: $t, releases: [{name: $n, versionCodes: [$c], status: $s}]}' > "$tmp/track.json"
  play "aggiornamento del track" -X PUT -H 'Content-Type: application/json' --data-binary @"$tmp/track.json" \
    "$base/$edit/tracks/$track" || return 1
  controlla '.track == $t and any(.releases[]?; .status == $s and any(.versionCodes[]?; . == $c))' \
    "il track non riporta il versionCode $codice." || return 1
  play "commit dell'edit" -X POST -H 'Content-Length: 0' "$base/$edit:commit" || return 1
  controlla '.id == $e' "commit con una risposta inattesa: controlla la Play Console e rilancia il job." || return 1
  edit=
  esito="versionCode $codice ($nome) nel track, stato $stato."
}

# Il rifiuto di un'app in bozza può arrivare dal track o dal commit: in entrambi i casi l'edit si rifà da capo.
if ! pubblica 2> "$tmp/errori"; then
  cat "$tmp/errori" >&2
  [ "$stato" != draft ] && grep -Fq 'Only releases with status draft may be created on draft app' "$tmp/errori" || exit 1
  abbandona
  echo "::warning::Google Play: l'app è ancora in bozza, la release $nome resta una bozza da pubblicare dalla Play Console."
  stato=draft
  pubblica || exit 1
fi
echo "$esito"
