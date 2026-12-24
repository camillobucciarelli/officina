#!/bin/bash
# Prova pubblica.sh contro un server HTTP locale al posto di R2 e un gh finto. Uso: script/release/pubblica_test.sh
# shellcheck disable=SC2086 # $latest e $beta sono elenchi di chiavi senza spazi
set -euo pipefail
script=$(cd "$(dirname "$0")" && pwd)/pubblica.sh
tmp=$(mktemp -d)
server=
trap '[ -z "$server" ] || kill "$server" 2> /dev/null || true; rm -rf "$tmp"' EXIT

# GET e PUT su $tmp/r2, con l'elenco dei PUT in $tmp/put. Le chiavi elencate in $tmp/rotte rispondono 403.
cat > "$tmp/server.py" <<'EOF'
import http.server, os, socketserver, sys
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
# Non HTTPServer: all'avvio cerca il nome della macchina nel DNS, e sui runner macOS può metterci troppo.
server = socketserver.TCPServer(("127.0.0.1", 0), R2)
with open(radice + "/porta.tmp", "w") as f:
    f.write(str(server.server_address[1]))
os.rename(radice + "/porta.tmp", radice + "/porta")
server.serve_forever()
EOF
python3 -I "$tmp/server.py" "$tmp" 2> /dev/null &
server=$!
for _ in $(seq 100); do [ -f "$tmp/porta" ] && break; sleep 0.1; done
export R2_ACCESS_KEY_ID=test R2_SECRET_ACCESS_KEY=test R2_ACCOUNT_ID=test R2_BUCKET=bucket
R2_ENDPOINT=http://127.0.0.1:$(cat "$tmp/porta")
export R2_ENDPOINT

# La logica della GitHub Release è in github_release_test.sh: qui la release non esiste mai e si guarda come viene creata.
mkdir "$tmp/bin"
cat > "$tmp/bin/gh" <<'EOF'
#!/bin/bash
[ "$2" = create ] || { echo "release not found" >&2; exit 1; }
for a in "${@:3}"; do echo "${a##*/}"; done | paste -sd ' ' - > "$CREATA"
EOF
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" CREATA="$tmp/creata" GH_TOKEN=test GH_REPO=prova/prova

nuovo() { rm -rf "$tmp/r2" "$tmp/rotte"; }
esegui() { # <tag> <piattaforma>: pubblica $tmp/dist
  rm -f "$tmp/creata"
  : > "$tmp/put"
  TAG=$1 "$script" "$2" "$tmp/dist" > "$tmp/log" 2>&1
}
pubblica() { # <X.Y.Z> <N> <canale> [contenuto del DMG]
  local pub=$1.$2 tag=v$1+$2
  [ "$3" = release ] || { pub=$1-beta.$2 tag=v$1-beta+$2; }
  rm -rf "$tmp/dist"
  mkdir "$tmp/dist"
  echo "${4:-dmg $pub}" > "$tmp/dist/Prova-$pub.dmg"
  echo "{\"version\":\"$1\",\"build\":$2,\"url\":\"https://prova.test/macos/$pub/Prova-$pub.dmg\"}" > "$tmp/dist/version.json"
  echo "appcast $pub" > "$tmp/dist/appcast.xml"
  esegui "$tag" macos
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
[[ $(cat "$tmp/creata") == "v1.10.0+14 Prova-1.10.0.14.dmg --"* ]] || errore "la GitHub Release riceve solo il DMG"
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

# Un'altra piattaforma, con un file extra dal nome fisso e senza appcast.
prepara() { # <piattaforma nell'url>
  rm -rf "$tmp/dist"
  mkdir "$tmp/dist"
  echo app > "$tmp/dist/Prova-2.0.0.20.tar.gz"
  echo extra > "$tmp/dist/Supporto.pkg"
  echo "{\"version\":\"2.0.0\",\"build\":20,\"url\":\"https://prova.test/$1/2.0.0.20/Prova-2.0.0.20.tar.gz\"}" \
    > "$tmp/dist/version.json"
}
rifiuta() { # <nome> <testo atteso> [tag] [piattaforma]
  if esegui "${3:-v2.0.0+20}" "${4:-linux}"; then errore "$1: doveva fermarsi"; fi
  grep -qF "$2" "$tmp/log" || errore "$1: manca «$2»"
  [ ! -e "$tmp/creata" ] || errore "$1: GitHub Release creata"
  caricati "$1"
}
alias_linux="linux/latest/Prova.tar.gz linux/latest/Supporto.pkg linux/latest/version.json"
alias_linux="$alias_linux ${alias_linux//latest/beta-latest}"
nuovo
prepara linux
esegui v2.0.0+20 linux || errore "linux"
caricati "linux: file ed extra, version.json per ultimo" \
  linux/2.0.0.20/Prova-2.0.0.20.tar.gz linux/2.0.0.20/Supporto.pkg $alias_linux
[[ $(cat "$tmp/creata") == "v2.0.0+20 Prova-2.0.0.20.tar.gz Supporto.pkg --"* ]] || errore "linux: allegati della GitHub Release"
rm "$tmp/r2/bucket/linux/2.0.0.20/Prova-2.0.0.20.tar.gz"
esegui v2.0.0+20 linux || errore "ripresa di linux"
caricati "ripresa: dei file versionati carica solo quello che manca" linux/2.0.0.20/Prova-2.0.0.20.tar.gz $alias_linux
rm "$tmp/r2/bucket/linux/2.0.0.20/Prova-2.0.0.20.tar.gz"
echo altro > "$tmp/dist/Supporto.pkg"
rifiuta "un extra diverso ferma tutto prima dei caricamenti" "contenuto diverso"
nuovo
prepara linux
SOLO_BETA=true esegui v2.0.0+20 linux || errore "solo beta"
caricati "solo beta: una release non tocca latest" linux/2.0.0.20/Prova-2.0.0.20.tar.gz linux/2.0.0.20/Supporto.pkg \
  ${alias_linux#*latest/version.json }
nuovo
prepara windows
rifiuta "url di un'altra piattaforma" "non corrisponde"
prepara linux
rifiuta "version.json di un altro tag" "non corrisponde" v2.0.0+21
rifiuta "tag non valido" "Tag non valido" 2.0.0
rifiuta "piattaforma sconosciuta" "sconosciuta" v2.0.0+20 ios
echo x > "$tmp/dist/con spazi.zip"
rifiuta "nome non adatto a un URL" "non adatto"
prepara linux
echo x > "$tmp/dist/appcast.xml"
rifiuta "appcast fuori da macos" "solo per macos"

kill "$server"
wait "$server" 2> /dev/null || true
server=
fallisce "R2 irraggiungibile" "Impossibile leggere" 1.0.0 1 release
caricati "R2 irraggiungibile: fermo"
echo "pubblica.sh ok"
