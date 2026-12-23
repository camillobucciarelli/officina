#!/bin/bash
# Prova macos_pubblica.sh contro un server HTTP locale al posto di R2. Uso: script/release/macos_pubblica_test.sh
# shellcheck disable=SC2086 # $latest e $beta sono elenchi di chiavi senza spazi
set -euo pipefail
script=$(cd "$(dirname "$0")" && pwd)/macos_pubblica.sh
tmp=$(mktemp -d)
server=
trap '[ -z "$server" ] || kill "$server" 2> /dev/null || true; rm -rf "$tmp"' EXIT

# GET e PUT su $tmp/r2, con l'elenco dei PUT in $tmp/put. Le chiavi elencate in $tmp/rotte rispondono 403.
cat > "$tmp/server.py" <<'EOF'
import http.server, os, sys
radice = sys.argv[1]
class R2(http.server.BaseHTTPRequestHandler):
    def rispondi(self, stato, corpo=b""):
        self.send_response(stato)
        self.send_header("Content-Length", str(len(corpo)))
        self.end_headers()
        self.wfile.write(corpo)
    def rotta(self):
        try:
            return f"{self.command} {self.path}" in open(radice + "/rotte").read().splitlines()
        except FileNotFoundError:
            return False
    def do_GET(self):
        file = radice + "/r2" + self.path
        if self.rotta():
            self.rispondi(403)
        elif os.path.isfile(file):
            self.rispondi(200, open(file, "rb").read())
        else:
            self.rispondi(404)
    def do_PUT(self):
        corpo = self.rfile.read(int(self.headers["Content-Length"]))
        if self.rotta():
            return self.rispondi(403)
        file = radice + "/r2" + self.path
        os.makedirs(os.path.dirname(file), exist_ok=True)
        open(file, "wb").write(corpo)
        with open(radice + "/put", "a") as f:
            f.write(self.path.removeprefix("/bucket/") + "\n")
        self.rispondi(200)
server = http.server.HTTPServer(("127.0.0.1", 0), R2)
with open(radice + "/porta.tmp", "w") as f:
    f.write(str(server.server_port))
os.rename(radice + "/porta.tmp", radice + "/porta")
server.serve_forever()
EOF
python3 -I "$tmp/server.py" "$tmp" 2> /dev/null &
server=$!
for _ in $(seq 100); do [ -f "$tmp/porta" ] && break; sleep 0.1; done
export R2_ACCESS_KEY_ID=test R2_SECRET_ACCESS_KEY=test R2_ACCOUNT_ID=test R2_BUCKET=bucket
R2_ENDPOINT=http://127.0.0.1:$(cat "$tmp/porta")
export R2_ENDPOINT

nuovo() { rm -rf "$tmp/r2" "$tmp/rotte"; }
pubblica() { # <X.Y.Z> <N> <canale> [contenuto del DMG]
  local pub=$1.$2
  [ "$3" = release ] || pub=$1-beta.$2
  rm -rf "$tmp/dist" "$tmp/put"
  mkdir "$tmp/dist"
  : > "$tmp/put"
  echo "${4:-dmg $pub}" > "$tmp/dist/Prova-$pub.dmg"
  echo "{\"version\":\"$1\",\"build\":$2,\"url\":\"https://prova.test/$pub\"}" > "$tmp/dist/version.json"
  echo "appcast $pub" > "$tmp/dist/appcast.xml"
  VERSION=$1 BUILD=$2 CHANNEL=$3 PUBLIC=$pub "$script" "$tmp/dist" > "$tmp/log" 2>&1
}
errore() {
  echo "FALLITO: $1"
  cat "$tmp/log"
  exit 1
}
caricati() { # <nome> [chiavi attese, in ordine...]
  local nome=$1
  shift
  [ "$(paste -sd ' ' "$tmp/put")" = "$*" ] || errore "$nome: caricati «$(paste -sd ' ' "$tmp/put")»"
  echo "ok: $nome"
}
fallisce() { # <nome> <testo atteso> <argomenti di pubblica...>
  local nome=$1 testo=$2
  shift 2
  if pubblica "$@"; then errore "$nome: doveva fermarsi"; fi
  grep -qF "$testo" "$tmp/log" || errore "$nome: manca «${testo}»"
}
alias_di() { echo "macos/$1/Prova.dmg macos/$1/version.json $2"; }
latest=$(alias_di latest macos/appcast.xml)
beta=$(alias_di beta-latest macos/beta-latest/appcast.xml)

nuovo
pubblica 1.8.0 10 beta || errore "prima beta"
caricati "la beta non tocca latest, appcast per ultimo" macos/1.8.0-beta.10/Prova-1.8.0-beta.10.dmg $beta
pubblica 1.7.1 11 release || errore "hotfix"
caricati "un hotfix non sostituisce la beta di una linea più nuova" macos/1.7.1.11/Prova-1.7.1.11.dmg $latest
pubblica 1.8.0 12 release || errore "release"
caricati "la release supera la sua beta" macos/1.8.0.12/Prova-1.8.0.12.dmg $latest $beta
pubblica 1.7.2 13 release || errore "linea vecchia"
caricati "una linea vecchia esce solo con il file versionato" macos/1.7.2.13/Prova-1.7.2.13.dmg
pubblica 1.10.0 14 release || errore "1.10.0"
caricati "1.10.0 supera 1.8.0" macos/1.10.0.14/Prova-1.10.0.14.dmg $latest $beta
pubblica 1.11.0 9 release || errore "build più bassa"
caricati "una build più bassa non sposta gli alias" macos/1.11.0.9/Prova-1.11.0.9.dmg

pubblica 1.10.0 14 release || errore "ripresa"
caricati "ripresa con gli stessi byte" $latest $beta
fallisce "byte diversi" "contenuto diverso" 1.10.0 14 release altro
caricati "byte diversi: fermo, nessun file toccato"

nuovo
echo 'PUT /bucket/macos/appcast.xml' > "$tmp/rotte"
fallisce "appcast rifiutato" "403" 1.0.0 1 release
rm "$tmp/rotte"
pubblica 1.0.0 1 release || errore "ripresa a metà"
caricati "ripresa dopo un appcast rifiutato" $latest $beta

nuovo
echo 'GET /bucket/macos/latest/version.json' > "$tmp/rotte"
fallisce "stato ignoto" "HTTP 403" 1.0.0 1 release
caricati "alias illeggibile: fermo" macos/1.0.0.1/Prova-1.0.0.1.dmg
nuovo
mkdir -p "$tmp/r2/bucket/macos/latest"
echo '{}' > "$tmp/r2/bucket/macos/latest/version.json"
fallisce "version.json non valido" "non è valido" 1.0.0 1 release
caricati "version.json non valido: fermo" macos/1.0.0.1/Prova-1.0.0.1.dmg
kill "$server"
wait "$server" 2> /dev/null || true
server=
fallisce "R2 irraggiungibile" "Impossibile leggere" 1.0.0 1 release
caricati "R2 irraggiungibile: fermo"
echo "macos_pubblica.sh ok"
