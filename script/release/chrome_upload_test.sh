#!/bin/bash
# Prova chrome_upload.sh contro un server HTTP locale al posto di Google. Uso: script/release/chrome_upload_test.sh
set -euo pipefail
script=$(cd "$(dirname "$0")" && pwd)/chrome_upload.sh
tmp=$(mktemp -d)
server=
trap '[ -z "$server" ] || kill "$server" 2> /dev/null || true; rm -rf "$tmp"' EXIT

# Risponde con le righe di $tmp/risposte, in ordine: «<azione> <stato HTTP> <corpo>». Una richiesta diversa da quella
# attesa, o senza le credenziali o il corpo giusti, riceve 599. Le azioni ricevute finiscono in $tmp/chiamate.
cat > "$tmp/server.py" <<'PY'
import http.server, os, socketserver, sys, urllib.parse
radice = sys.argv[1]
ELEMENTO = "v2/publishers/editore-1/items/" + "abcdefgh" * 4
class Store(http.server.BaseHTTPRequestHandler):
    def servi(self):
        corpo = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        azione = {
            "POST /token": "token",
            f"GET /{ELEMENTO}:fetchStatus": "stato",
            f"POST /upload/{ELEMENTO}:upload": "carica",
            f"POST /{ELEMENTO}:publish": "invia",
        }.get(f"{self.command} {self.path}", self.path)
        if azione == "token":
            valido = urllib.parse.parse_qs(corpo.decode()) == {
                "client_id": ["id"], "client_secret": ["se&g+reto"], "refresh_token": ["1//r"],
                "grant_type": ["refresh_token"]}
        else:
            valido = self.headers.get("Authorization") == "Bearer accesso"
        if azione == "carica":
            valido = valido and corpo == open(radice + "/estensione.zip", "rb").read()
        if azione == "invia":
            valido = valido and corpo == b'{"publishType":"DEFAULT_PUBLISH"}'
        with open(radice + "/chiamate", "a") as f:
            f.write(azione + "\n")
        righe = open(radice + "/risposte").read().splitlines()
        attesa, stato, testo = righe[0].split(" ", 2) if righe else ("", "", "")
        if not valido or attesa != azione:
            stato, testo = "599", "richiesta inattesa: " + azione
        else:
            open(radice + "/risposte", "w").write("".join(r + "\n" for r in righe[1:]))
        self.send_response(int(stato))
        self.send_header("Content-Length", str(len(testo.encode())))
        self.end_headers()
        self.wfile.write(testo.encode())
    do_GET = do_POST = servi
# Non HTTPServer: all'avvio cerca il nome della macchina nel DNS, e sui runner macOS può metterci troppo.
server = socketserver.TCPServer(("127.0.0.1", 0), Store)
with open(radice + "/porta.tmp", "w") as f:
    f.write(str(server.server_address[1]))
os.rename(radice + "/porta.tmp", radice + "/porta")
server.serve_forever()
PY
python3 -I "$tmp/server.py" "$tmp" 2> /dev/null &
server=$!
for _ in $(seq 100); do [ -f "$tmp/porta" ] && break; sleep 0.1; done
CWS_ENDPOINT=http://127.0.0.1:$(cat "$tmp/porta")
export CWS_ENDPOINT CWS_TOKEN_URL=$CWS_ENDPOINT/token CWS_ATTESA=0
export CHROME_WEB_STORE_CLIENT_ID=id CHROME_WEB_STORE_CLIENT_SECRET='se&g+reto' CHROME_WEB_STORE_REFRESH_TOKEN=1//r
export CHROME_WEB_STORE_PUBLISHER_ID=editore-1 CHROME_WEB_STORE_EXTENSION_ID=abcdefghabcdefghabcdefghabcdefgh

manifest() {
  rm -f "$tmp/estensione.zip"
  printf '{"version":"%s"}' "$1" > "$tmp/manifest.json"
  (cd "$tmp" && zip -q estensione.zip manifest.json)
}
revisione() { echo "{\"state\":\"$1\",\"distributionChannels\":[{\"deployPercentage\":100,\"crxVersion\":\"$2\"}]}"; }
# stato <stato pubblicato> <versione> [stato inviato] [versione] [ultimo caricamento]
stato() {
  echo "stato 200 {\"publishedItemRevisionStatus\":$(revisione "$1" "$2")${3:+,\"submittedItemRevisionStatus\":$(revisione "$3" "$4")}${5:+,\"lastAsyncUploadState\":\"$5\"}}"
}
# prova <nome> <canale> <exit atteso> <testo atteso> <chiamate attese> [risposte...]
prova() {
  local nome=$1 canale=$2 atteso=$3 testo=$4 chiamate=$5 esito=0
  shift 5
  : > "$tmp/chiamate"
  printf '%s\n' "$@" > "$tmp/risposte"
  VERSION=1.2.0 BUILD=${BUILD:-7} CHANNEL=$canale "$script" "$tmp/estensione.zip" > "$tmp/log" 2>&1 || esito=$?
  if [ "$esito" -ne "$atteso" ] || ! grep -qF -- "$testo" "$tmp/log" ||
    [ "$(paste -sd ' ' "$tmp/chiamate")" != "$chiamate" ]; then
    echo "FALLITO: $nome (exit $esito, chiamate «$(paste -sd ' ' "$tmp/chiamate")»)"
    cat "$tmp/log"
    exit 1
  fi
  if grep -qF -e 'se&g+reto' -e '1//r' "$tmp/log"; then echo "FALLITO: $nome: segreto nel log"; exit 1; fi
  echo "ok: $nome"
}
token='token 200 {"access_token":"accesso","expires_in":3599}'
caricato='carica 200 {"crxVersion":"1.2.0.7","uploadState":"SUCCEEDED"}'
in_corso='carica 200 {"uploadState":"IN_PROGRESS"}'
in_revisione='invia 200 {"state":"PENDING_REVIEW"}'
vecchia=$(stato PUBLISHED 1.1.0.5)
nuova=$(stato PUBLISHED 1.1.0.5 PENDING_REVIEW 1.2.0.7)
tutto="token stato carica invia stato"
manifest 1.2.0.7

prova "release" release 0 "Versione 1.2.0.7 inviata: PENDING_REVIEW" "$tutto" \
  "$token" "$vecchia" "$caricato" "$in_revisione" "$nuova"
prova "beta su un elemento privato, pubblicata subito" beta 0 "inviata: PUBLISHED_TO_TESTERS" "$tutto" \
  "$token" "$(stato PUBLISHED_TO_TESTERS 1.1.0.5)" "$caricato" 'invia 200 {"state":"PUBLISHED_TO_TESTERS"}' \
  "$(stato PUBLISHED_TO_TESTERS 1.2.0.7)"
prova "beta su un elemento pubblico: fermo prima di caricare" beta 1 "richiede PUBLISHED_TO_TESTERS" "token stato" \
  "$token" "$vecchia"
prova "release su un elemento privato: fermo prima di caricare" release 1 "richiede PUBLISHED:" "token stato" \
  "$token" "$(stato PUBLISHED_TO_TESTERS 1.1.0.5)"
prova "elemento mai pubblicato" beta 1 "mai pubblicato" "token stato" "$token" 'stato 200 {}'
prova "elemento rimosso" release 1 "violazione" "token stato" "$token" 'stato 200 {"takenDown":true}'

prova "ripresa: già in revisione" release 0 "già in revisione" "token stato" "$token" "$nuova"
prova "ripresa: già pubblicata" release 0 "già pubblicata" "token stato" "$token" "$(stato PUBLISHED 1.2.0.7)"
prova "ripresa: approvata, da pubblicare" release 0 "inviata: PUBLISHED" "token stato invia stato" \
  "$token" "$(stato PUBLISHED 1.1.0.5 STAGED 1.2.0.7)" 'invia 200 {"state":"PUBLISHED"}' "$(stato PUBLISHED 1.2.0.7)"
prova "ripresa dopo un annullamento" release 0 "inviata" "$tutto" \
  "$token" "$(stato PUBLISHED 1.1.0.5 CANCELLED 1.2.0.7)" "$caricato" "$in_revisione" "$nuova"
prova "un'altra versione in revisione" release 1 "1.1.1.6 è in revisione" "token stato" \
  "$token" "$(stato PUBLISHED 1.1.0.5 PENDING_REVIEW 1.1.1.6)"
prova "un'altra versione approvata" release 1 "1.1.1.6 è approvata" "token stato" \
  "$token" "$(stato PUBLISHED 1.1.0.5 STAGED 1.1.1.6)"
prova "questa versione respinta" release 1 "respinta" "token stato" "$token" "$(stato PUBLISHED 1.1.0.5 REJECTED 1.2.0.7)"
prova "la precedente respinta non blocca" release 0 "inviata" "$tutto" \
  "$token" "$(stato PUBLISHED 1.1.0.5 REJECTED 1.1.1.6)" "$caricato" "$in_revisione" "$nuova"

prova "caricamento in elaborazione, poi riuscito" release 0 "inviata" "token stato carica stato stato invia stato" \
  "$token" "$vecchia" "$in_corso" "$(stato PUBLISHED 1.1.0.5 '' '' IN_PROGRESS)" \
  "$(stato PUBLISHED 1.1.0.5 '' '' SUCCEEDED)" "$in_revisione" "$nuova"
prova "caricamento in elaborazione, poi fallito" release 1 "non riuscito: FAILED" "token stato carica stato" \
  "$token" "$vecchia" "$in_corso" "$(stato PUBLISHED 1.1.0.5 '' '' FAILED)"
prova "caricamento fallito con HTTP 200" release 1 "non riuscito: FAILED" "token stato carica" \
  "$token" "$vecchia" 'carica 200 {"uploadState":"FAILED"}'
prova "caricamento senza stato" release 1 "stato assente" "token stato carica" "$token" "$vecchia" 'carica 200 {}'
prova "caricamento precedente ancora in corso" release 1 "caricamento precedente" "token stato" \
  "$token" "$(stato PUBLISHED 1.1.0.5 '' '' IN_PROGRESS)"
prova "pacchetto rifiutato: motivo nel log" release 1 "PKG_MANIFEST_PARSE_ERROR: Manifest rotto" "token stato carica" \
  "$token" "$vecchia" 'carica 400 {"error":{"code":400,"message":"Non valido","details":[{"reason":"INVALID_PACKAGE"},{"fieldViolations":[{"description":"Manifest rotto","reason":"PKG_MANIFEST_PARSE_ERROR"}]}]}}'

prova "invio rifiutato" release 1 "Verifica in due passaggi" "token stato carica invia" \
  "$token" "$vecchia" "$caricato" 'invia 403 {"error":{"code":403,"message":"Verifica in due passaggi"}}'
prova "errore con HTTP 200" release 1 "Non valido" "token stato carica invia" \
  "$token" "$vecchia" "$caricato" 'invia 200 {"error":{"message":"Non valido"}}'
prova "invio con esito inatteso" release 1 "esito inatteso: REJECTED" "token stato carica invia" \
  "$token" "$vecchia" "$caricato" 'invia 200 {"state":"REJECTED"}'
prova "beta finita al pubblico" beta 1 "esito inatteso: PUBLISHED." "token stato carica invia" \
  "$token" "$(stato PUBLISHED_TO_TESTERS 1.1.0.5)" "$caricato" 'invia 200 {"state":"PUBLISHED"}'
prova "partita un'altra versione" release 1 "non riporta la versione" "token stato carica invia stato stato stato stato stato stato" \
  "$token" "$vecchia" "$caricato" "$in_revisione" "$vecchia" "$vecchia" "$vecchia" "$vecchia" "$vecchia" "$vecchia"
prova "avviso dello store" release 0 "::warning::Chrome Web Store: PERMESSI: Troppi" "$tutto" \
  "$token" "$vecchia" "$caricato" \
  'invia 200 {"state":"PENDING_REVIEW","warningInfo":{"warnings":[{"reason":"PERMESSI","description":"Troppi"}]}}' "$nuova"

prova "refresh token revocato" release 1 "Token revocato" "token" \
  'token 400 {"error":"invalid_grant","error_description":"Token revocato"}'
prova "risposta non JSON" release 1 "<html>" "token stato" "$token" 'stato 200 <html>'
CWS_ENDPOINT=https://example.com prova "API altrove" release 1 "solo per 127.0.0.1" ""
CWS_ENDPOINT=http://127.0.0.1:80@example.com prova "API altrove, mascherata" release 1 "solo per 127.0.0.1" ""
CWS_TOKEN_URL=http://127.0.0.1.example.com/token prova "token altrove" release 1 "solo per 127.0.0.1" ""
BUILD=65536 prova "numero di build oltre il limite di Chrome" release 1 "65535" ""
manifest 1.2.0.6
prova "versione del manifest diversa dal tag" release 1 "il manifest ha la versione 1.2.0.6" ""
echo "chrome_upload.sh ok"
