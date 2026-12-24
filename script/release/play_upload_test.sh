#!/bin/bash
# Prova play_upload.sh contro un server HTTP locale al posto di Google, con una chiave RSA usa e getta e un AAB minimo.
# Uso: ANDROID_HOME=... script/release/play_upload_test.sh
set -euo pipefail
script=$(cd "$(dirname "$0")" && pwd)/play_upload.sh
: "${ANDROID_HOME:?}"
tmp=$(mktemp -d)
server=
finito= # bash 3.2 esce con 0 da una trap dopo una variabile non definita
trap '[ -z "$server" ] || kill "$server" 2> /dev/null || true; rm -rf "$tmp"; [ -n "$finito" ] || exit 1' EXIT
mkdir -p "$tmp/runner" "$tmp/aab/base/manifest"

echo "<manifest xmlns:android='http://schemas.android.com/apk/res/android' package='test.prova' android:versionCode='7'
  android:versionName='1.2.0'/>" > "$tmp/AndroidManifest.xml"
"$(printf '%s\n' "$ANDROID_HOME"/build-tools/*/aapt2 | sort -V | tail -n 1)" link --proto-format --manifest "$tmp/AndroidManifest.xml" \
  -I "$(printf '%s\n' "$ANDROID_HOME"/platforms/*/android.jar | sort -V | tail -n 1)" -o "$tmp/proto.zip"
unzip -q "$tmp/proto.zip" -d "$tmp/aab/base"
mv "$tmp/aab/base/AndroidManifest.xml" "$tmp/aab/base/manifest/"
(cd "$tmp/aab" && zip -qr ../app.aab .)
sha=$(openssl dgst -sha256 -r "$tmp/app.aab" | cut -d ' ' -f 1)
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$tmp/key.pem" 2> /dev/null
openssl pkey -in "$tmp/key.pem" -pubout -out "$tmp/pub.pem"
account=$(jq -n --rawfile k "$tmp/key.pem" '{client_email: "ci@prova.test", private_key: $k}' | base64)

# Risponde con le righe di $tmp/risposte, in ordine: «<azione> <stato HTTP> <corpo>». Una richiesta diversa da quella
# attesa, o senza il token o il file giusto, riceve 599. Le azioni ricevute finiscono in $tmp/chiamate.
cat > "$tmp/server.py" <<'PY'
import http.server, os, socketserver, sys, urllib.parse
radice = sys.argv[1]
E = "/androidpublisher/v3/applications/test.prova/edits"
class Play(http.server.BaseHTTPRequestHandler):
    def servi(self):
        # Come Google, un POST senza Content-Length non va bene.
        senza = self.command == "POST" and "Content-Length" not in self.headers
        corpo = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        azione = {
            "POST /token": "token", f"POST {E}": "apri", f"GET {E}/e1/bundles": "aab", f"GET {E}/e1/tracks": "tracks",
            f"POST /upload{E}/e1/bundles?uploadType=media": "carica", f"POST {E}/e1:commit": "commit",
            f"PUT {E}/e1/tracks/internal": "internal", f"PUT {E}/e1/tracks/alpha": "alpha", f"DELETE {E}/e1": "elimina",
        }.get(f"{self.command} {self.path}", f"{self.command} {self.path}")
        with open(radice + "/chiamate", "a") as f:
            f.write(azione + "\n")
        valido = not senza and (azione == "token" or self.headers.get("Authorization") == "Bearer accesso")
        if azione == "token":
            open(radice + "/jwt", "w").write(urllib.parse.parse_qs(corpo.decode())["assertion"][0])
        if azione == "carica":
            valido = valido and corpo == open(radice + "/app.aab", "rb").read()
        if self.command == "PUT":
            open(radice + "/track", "ab").write(corpo)
        righe = open(radice + "/risposte").read().splitlines()
        attesa, stato, testo = righe[0].split(" ", 2) if righe else ("", "", "")
        if azione == "elimina" and valido:
            stato, testo = "204", ""
        elif not valido or attesa != azione:
            stato, testo = "599", "richiesta inattesa: " + azione
        else:
            open(radice + "/risposte", "w").write("".join(r + "\n" for r in righe[1:]))
        self.send_response(int(stato))
        self.send_header("Content-Length", str(len(testo.encode())))
        self.end_headers()
        self.wfile.write(testo.encode())
    do_GET = do_POST = do_PUT = do_DELETE = servi
# Non HTTPServer: all'avvio cerca il nome della macchina nel DNS, e sui runner macOS può metterci troppo.
server = socketserver.TCPServer(("127.0.0.1", 0), Play)
with open(radice + "/porta.tmp", "w") as f:
    f.write(str(server.server_address[1]))
os.rename(radice + "/porta.tmp", radice + "/porta")
server.serve_forever()
PY
python3 -I "$tmp/server.py" "$tmp" 2> /dev/null &
server=$!
for _ in $(seq 100); do [ -f "$tmp/porta" ] && break; sleep 0.1; done
PLAY_ENDPOINT=http://127.0.0.1:$(cat "$tmp/porta")
export PLAY_ENDPOINT PLAY_SERVICE_ACCOUNT_JSON_BASE64=$account RUNNER_TEMP=$tmp/runner
unset GOOGLE_PLAY_TRACK GOOGLE_PLAY_RELEASE_STATUS

fallito() {
  echo "FALLITO: $1"
  cat "$tmp/log"
  exit 1
}
# prova <nome> <exit atteso> <testo atteso> <chiamate attese> [risposte...]
prova() {
  local nome=$1 atteso=$2 testo=$3 chiamate=$4 esito=0
  shift 4
  rm -f "$tmp/track"
  : > "$tmp/chiamate"
  printf '%s\n' "$@" > "$tmp/risposte"
  "$script" "$tmp/app.aab" > "$tmp/log" 2>&1 || esito=$?
  [ "$esito" -eq "$atteso" ] && grep -qF -- "$testo" "$tmp/log" && [ "$(paste -sd ' ' "$tmp/chiamate")" = "$chiamate" ] ||
    fallito "$nome (exit $esito, chiamate «$(paste -sd ' ' "$tmp/chiamate")»)"
  ! grep -q 'PRIVATE KEY' "$tmp/log" || fallito "$nome: chiave nel log"
  [ -z "$(ls -A "$tmp/runner")" ] || fallito "$nome: restano file temporanei"
  echo "ok: $nome"
}
corpi() { [ "$(jq -c '[.track, .releases[0].status, .releases[0].versionCodes[0], .releases[0].name]' "$tmp/track" | paste -sd ' ' -)" = "$1" ] || fallito "track: $(cat "$tmp/track")"; }
releases() { echo "{\"track\":\"$1\",\"releases\":[{\"versionCodes\":[\"$2\"],\"status\":\"${3:-completed}\"}]}"; }
token='token 200 {"access_token":"accesso"}'
apri='apri 200 {"id":"e1"}'
vuoto='aab 200 {}'
vecchio="tracks 200 {\"tracks\":[$(releases internal 6),$(releases production 5)]}"
caricato="carica 200 {\"versionCode\":7,\"sha256\":\"$sha\"}"
assegnato="internal 200 $(releases internal 7)"
commit='commit 200 {"id":"e1"}'
bozza='400 {"error":{"code":400,"message":"Only releases with status draft may be created on draft app."}}'
inizio="token apri aab tracks"
tutto="$inizio carica internal commit"

prova "caricamento" 0 "versionCode 7 (1.2.0) nel track, stato completed" "$tutto" \
  "$token" "$apri" "$vuoto" "$vecchio" "$caricato" "$assegnato" "$commit"
corpi '["internal","completed","7","1.2.0"]'
# Il JWT: emittente, destinatario e firma.
b64() { local s; s=$(tr '_-' '/+' <<< "$1"); while [ $((${#s} % 4)) -ne 0 ]; do s=$s=; done; base64 -d <<< "$s"; }
IFS=. read -r testa dati firma < "$tmp/jwt" || true
b64 "$dati" | jq -e '.iss == "ci@prova.test" and .aud == "https://oauth2.googleapis.com/token" and .exp - .iat == 600 and
  .scope == "https://www.googleapis.com/auth/androidpublisher"' > /dev/null || fallito "contenuto del JWT"
b64 "$firma" > "$tmp/firma"
printf '%s' "$testa.$dati" | openssl dgst -sha256 -verify "$tmp/pub.pem" -signature "$tmp/firma" > /dev/null || fallito "firma del JWT"

for s in COMPLETED Completed ' '; do
  GOOGLE_PLAY_TRACK=$([ "$s" = ' ' ] && echo ' ' || echo internal) GOOGLE_PLAY_RELEASE_STATUS=$s prova "stato «${s}»" 0 "stato completed" "$tutto" \
    "$token" "$apri" "$vuoto" "$vecchio" "$caricato" "$assegnato" "$commit"
  corpi '["internal","completed","7","1.2.0"]'
done
for s in DRAFT draft; do
  GOOGLE_PLAY_TRACK=alpha GOOGLE_PLAY_RELEASE_STATUS=$s prova "track alpha, stato $s" 0 "stato draft" "$inizio carica alpha commit" \
    "$token" "$apri" "$vuoto" "$vecchio" "$caricato" "alpha 200 $(releases alpha 7 draft)" "$commit"
  corpi '["alpha","draft","7","1.2.0"]'
done
for s in inProgress IN_PROGRESS HALTED altro; do
  GOOGLE_PLAY_RELEASE_STATUS=$s prova "stato $s rifiutato" 1 "completed o draft" ""
done
GOOGLE_PLAY_TRACK=production prova "production rifiutato" 1 "a mano" ""
GOOGLE_PLAY_TRACK=alpha/../x prova "track non valido" 1 "nome di un track" ""

gia="aab 200 {\"bundles\":[{\"versionCode\":6,\"sha256\":\"altro\"},{\"versionCode\":7,\"sha256\":\"$sha\"}]}"
prova "ripresa: già nel track" 0 "nessuna modifica" "$inizio elimina" \
  "$token" "$apri" "$gia" "tracks 200 {\"tracks\":[$(releases internal 7)]}"
prova "ripresa: già promosso in un altro track" 0 "nessuna modifica" "$inizio elimina" \
  "$token" "$apri" "$gia" "tracks 200 {\"tracks\":[$(releases internal 8),$(releases production 7)]}"
prova "ripresa: caricato ma in nessun track" 0 "nel track" "$inizio internal commit" \
  "$token" "$apri" "$gia" "$vecchio" "$assegnato" "$commit"
prova "stesso versionCode, altri byte" 1 "serve un nuovo tag" "token apri aab elimina" \
  "$token" "$apri" 'aab 200 {"bundles":[{"versionCode":7,"sha256":"altro"}]}'
prova "il track è più avanti" 0 "::warning::Google Play: il track ha già il versionCode 10" "$inizio elimina" \
  "$token" "$apri" "$vuoto" "tracks 200 {\"tracks\":[$(releases internal 10)]}"
prova "app nuova, track vuoti" 0 "nel track" "$tutto" "$token" "$apri" "$vuoto" 'tracks 200 {}' "$caricato" "$assegnato" "$commit"

di_nuovo="apri aab tracks carica internal commit"
in_bozza="internal 200 $(releases internal 7 draft)"
prova "app in bozza, rifiuto del track" 0 "stato draft" "$inizio carica internal elimina $di_nuovo" \
  "$token" "$apri" "$vuoto" 'tracks 200 {}' "$caricato" "internal $bozza" \
  "$apri" "$vuoto" 'tracks 200 {}' "$caricato" "$in_bozza" "$commit"
corpi '["internal","completed","7","1.2.0"] ["internal","draft","7","1.2.0"]'
prova "app in bozza, rifiuto del commit" 0 "stato draft" "$tutto elimina $di_nuovo" \
  "$token" "$apri" "$vuoto" 'tracks 200 {}' "$caricato" "$assegnato" "commit $bozza" \
  "$apri" "$vuoto" 'tracks 200 {}' "$caricato" "$in_bozza" "$commit"

prova "versionCode già usato: motivo nel log" 1 "Version code 7 has already been used" "$inizio carica elimina" \
  "$token" "$apri" "$vuoto" "$vecchio" 'carica 403 {"error":{"message":"Version code 7 has already been used."}}'
prova "Play ha letto un altro file" 1 "non è quello inviato" "$inizio carica elimina" \
  "$token" "$apri" "$vuoto" "$vecchio" 'carica 200 {"versionCode":7,"sha256":"altro"}'
prova "track senza la release" 1 "non riporta il versionCode" "$inizio carica internal elimina" \
  "$token" "$apri" "$vuoto" "$vecchio" "$caricato" "internal 200 $(releases internal 6)"
prova "commit rifiutato" 1 "Policy" "$tutto elimina" \
  "$token" "$apri" "$vuoto" "$vecchio" "$caricato" "$assegnato" 'commit 403 {"error":{"message":"Policy"}}'
prova "commit con una risposta inattesa" 1 "risposta inattesa" "$tutto elimina" \
  "$token" "$apri" "$vuoto" "$vecchio" "$caricato" "$assegnato" 'commit 200 {}'
prova "errore con HTTP 200" 1 "elenco dei track non riuscito" "$inizio elimina" \
  "$token" "$apri" "$vuoto" 'tracks 200 {"error":{"message":"rotto"}}'
prova "risposta non JSON" 1 "apertura dell'edit non riuscito" "token apri" "$token" 'apri 200 <html>'
prova "account rifiutato" 1 "Account sconosciuto" "token" 'token 400 {"error":"invalid_grant","error_description":"Account sconosciuto"}'
PLAY_SERVICE_ACCOUNT_JSON_BASE64=$(printf '{}' | base64) prova "chiave JSON non valida" 1 "account di servizio" ""
PLAY_ENDPOINT=https://example.com prova "API altrove" 1 "solo per 127.0.0.1" ""
PLAY_ENDPOINT=http://127.0.0.1:80@example.com prova "API altrove, mascherata" 1 "solo per 127.0.0.1" ""
finito=1
echo "play_upload.sh ok"
