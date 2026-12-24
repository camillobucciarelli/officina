#!/bin/bash
# Carica lo zip di un'estensione sul Chrome Web Store (API v2) e la manda in revisione. Si può rilanciare con lo stesso
# tag: una versione già in revisione o pubblicata non si ricarica.
# L'API v2 non sceglie il pubblico: vale la visibilità salvata nell'elemento. La beta ha quindi un elemento proprio,
# privato, e lo script si ferma prima di caricare se la visibilità non è quella del canale.
# Uso: VERSION=X.Y.Z BUILD=N CHANNEL=<beta|release> CHROME_WEB_STORE_{CLIENT_ID,CLIENT_SECRET,REFRESH_TOKEN,PUBLISHER_ID}=...
#      CHROME_WEB_STORE_EXTENSION_ID=<elemento del canale> chrome_upload.sh <zip>
# CWS_ENDPOINT, CWS_TOKEN_URL e CWS_ATTESA (secondi fra due letture dello stato) servono ai test; i primi due valgono
# solo verso 127.0.0.1, perché ricevono le credenziali.
set -euo pipefail

errore() {
  echo "::error::Chrome Web Store: $1" >&2
  exit 1
}

[ $# -eq 1 ] && [ -f "$1" ] || errore "serve un solo zip: $*"
zip=$1
: "${VERSION:?}" "${BUILD:?}" "${CHANNEL:?}" "${CHROME_WEB_STORE_CLIENT_ID:?}" "${CHROME_WEB_STORE_CLIENT_SECRET:?}"
: "${CHROME_WEB_STORE_REFRESH_TOKEN:?}" "${CHROME_WEB_STORE_PUBLISHER_ID:?}" "${CHROME_WEB_STORE_EXTENSION_ID:?}"
case "$CHANNEL" in
  beta) visibile=PUBLISHED_TO_TESTERS ;;
  release) visibile=PUBLISHED ;;
  *) errore "canale «${CHANNEL}» sconosciuto." ;;
esac
# Finiscono negli URL.
[[ $CHROME_WEB_STORE_PUBLISHER_ID =~ ^[A-Za-z0-9_-]+$ ]] || errore "CHROME_WEB_STORE_PUBLISHER_ID non è un ID."
[[ $CHROME_WEB_STORE_EXTENSION_ID =~ ^[a-p]{32}$ ]] || errore "l'ID dell'estensione non ha 32 lettere da a a p."

for url in "${CWS_ENDPOINT:-}" "${CWS_TOKEN_URL:-}"; do
  [[ $url =~ ^(http://127\.0\.0\.1:[0-9]+(/[a-z]*)?)?$ ]] || errore "CWS_ENDPOINT e CWS_TOKEN_URL valgono solo per 127.0.0.1."
done

versione=$VERSION.$BUILD
IFS=. read -r -a parti <<< "$versione"
for parte in "${parti[@]}"; do
  [ "$parte" -le 65535 ] || errore "versione $versione: Chrome accetta parti fino a 65535."
done
nel_manifest=$(unzip -p "$zip" manifest.json | jq -er .version) || errore "manifest.json illeggibile nello zip."
[ "$nel_manifest" = "$versione" ] || errore "il manifest ha la versione $nel_manifest, il tag $versione."

elemento=v2/publishers/$CHROME_WEB_STORE_PUBLISHER_ID/items/$CHROME_WEB_STORE_EXTENSION_ID
api=${CWS_ENDPOINT:-https://chromewebstore.googleapis.com}
attesa=${CWS_ATTESA:-5}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# chiama <che cosa> <argomenti di curl...>: il corpo resta in $tmp/risposta. Conta la risposta, non l'exit code di curl:
# va bene solo un 200 con un oggetto JSON senza `error`. In caso di errore il corpo non contiene credenziali.
chiama() {
  local cosa=$1 stato
  shift
  : > "$tmp/risposta"
  stato=$(curl --silent --show-error --max-time 600 --output "$tmp/risposta" --write-out '%{http_code}' "$@") || true
  if [ "$stato" != 200 ] || ! jq -e 'type == "object" and (has("error") | not)' "$tmp/risposta" > /dev/null 2>&1; then
    jq -r '(.error_description // empty), (.error | if type == "object" then
        .message, (.details[]? | .reason // empty, (.fieldViolations[]? | "\(.reason // ""): \(.description // "")"))
      else . // empty end)' "$tmp/risposta" >&2 2> /dev/null || head -c 2000 "$tmp/risposta" >&2
    errore "$cosa non riuscito (HTTP $stato)."
  fi
}
campo() { jq -r "$1 // \"\"" "$tmp/risposta"; }
# Le credenziali passano da un descrittore, non dagli argomenti di curl.
autorizzato() {
  local cosa=$1
  shift
  chiama "$cosa" -H @<(printf 'Authorization: Bearer %s\n' "$token") "$@"
}
# Riempie pubblicato/stato_pubblicato e inviato/stato_inviato: versione e stato delle due revisioni dell'elemento.
leggi_stato() {
  autorizzato "lettura dello stato" --retry 3 "$api/$elemento:fetchStatus"
  stato_pubblicato=$(campo .publishedItemRevisionStatus.state)
  pubblicato=$(campo '.publishedItemRevisionStatus.distributionChannels[0].crxVersion')
  stato_inviato=$(campo .submittedItemRevisionStatus.state)
  inviato=$(campo '.submittedItemRevisionStatus.distributionChannels[0].crxVersion')
}

chiama "accesso con il refresh token" --retry 3 \
  --data-urlencode client_id@<(printf %s "$CHROME_WEB_STORE_CLIENT_ID") \
  --data-urlencode client_secret@<(printf %s "$CHROME_WEB_STORE_CLIENT_SECRET") \
  --data-urlencode refresh_token@<(printf %s "$CHROME_WEB_STORE_REFRESH_TOKEN") \
  --data-urlencode grant_type=refresh_token "${CWS_TOKEN_URL:-https://oauth2.googleapis.com/token}"
token=$(campo .access_token)
[ -n "$token" ] || errore "nessun access token nella risposta."
echo "::add-mask::$token"

leggi_stato
[ "$(campo .takenDown)" != true ] || errore "l'elemento è stato rimosso per una violazione: vedi la dashboard."
[ "$(campo .warned)" != true ] || echo "::warning::Chrome Web Store: l'elemento ha un avviso di violazione, vedi la dashboard."
[ -n "$stato_pubblicato" ] || errore "elemento mai pubblicato: la prima versione si pubblica a mano dalla dashboard."
[ "$stato_pubblicato" = "$visibile" ] ||
  errore "l'elemento è $stato_pubblicato, il canale $CHANNEL richiede $visibile: controlla l'ID e la visibilità."

if [ "$pubblicato" = "$versione" ]; then
  echo "La versione $versione è già pubblicata."
  exit
fi
carica=1
case "$stato_inviato" in
  "" | CANCELLED) ;;
  PENDING_REVIEW)
    [ "$inviato" = "$versione" ] ||
      errore "la versione $inviato è in revisione: attendi l'esito, o annullala dalla dashboard, e rilancia il job."
    echo "La versione $versione è già in revisione."
    exit
    ;;
  STAGED)
    [ "$inviato" = "$versione" ] ||
      errore "la versione $inviato è approvata e non pubblicata: pubblicala o annullala dalla dashboard e rilancia il job."
    carica=
    ;;
  REJECTED)
    [ "$inviato" != "$versione" ] || errore "la versione $versione è stata respinta: correggi e crea un nuovo tag."
    ;;
  *) errore "stato della revisione inviata non previsto: $stato_inviato." ;;
esac

if [ -n "$carica" ]; then
  [ "$(campo .lastAsyncUploadState)" != IN_PROGRESS ] ||
    errore "un caricamento precedente è ancora in elaborazione: rilancia il job tra qualche minuto."
  autorizzato "caricamento della versione $versione" -X POST -T "$zip" "$api/upload/$elemento:upload"
  stato=$(campo .uploadState)
  caricata=$(campo .crxVersion)
  for _ in $(seq 60); do
    [ "$stato" = IN_PROGRESS ] || break
    sleep "$attesa"
    leggi_stato
    stato=$(campo .lastAsyncUploadState)
  done
  [ "$stato" != IN_PROGRESS ] || errore "caricamento ancora in elaborazione: rilancia il job tra qualche minuto."
  [ "$stato" = SUCCEEDED ] || errore "caricamento non riuscito: ${stato:-stato assente}."
  [ -z "$caricata" ] || [ "$caricata" = "$versione" ] || errore "lo store ha letto la versione $caricata, non $versione."
fi

autorizzato "invio della versione $versione (il caricamento è riuscito)" -X POST -H 'Content-Type: application/json' \
  --data '{"publishType":"DEFAULT_PUBLISH"}' "$api/$elemento:publish"
jq -r '.warningInfo.warnings[]? | "::warning::Chrome Web Store: \(.reason): \(.description)"' "$tmp/risposta"
stato=$(campo .state)
[ "$stato" = PENDING_REVIEW ] || [ "$stato" = "$visibile" ] || errore "invio con esito inatteso: ${stato:-stato assente}."

# La risposta non dice quale versione è partita: lo dice lo stato dell'elemento, che può arrivare con un po' di ritardo.
for _ in $(seq 6); do
  leggi_stato
  if [ "$inviato" = "$versione" ] || [ "$pubblicato" = "$versione" ]; then
    echo "Versione $versione inviata: $stato."
    exit
  fi
  sleep "$attesa"
done
errore "invio riuscito, ma lo stato dell'elemento non riporta la versione $versione: controlla la dashboard."
