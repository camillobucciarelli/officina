#!/bin/bash
# Prova desktop_build.sh con flutter e controlli di Windows finti; 7z è finto solo dove manca.
# Uso: script/release/desktop_build_test.sh
set -euo pipefail
origine=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/script"

# I due controlli di Windows hanno il loro test: qui si guarda solo che ricevano i file giusti.
cp "$origine/desktop_build.sh" "$tmp/script/"
printf '#!/bin/bash\n[ -f "$1" ] && echo "$1" > versione.args\n' > "$tmp/script/windows_version_check.sh"
printf '#!/bin/bash\n(cd "$1" && ls) > runtime.args\n' > "$tmp/script/windows_runtime_check.sh"
command -v 7z > /dev/null ||
  printf '#!/bin/bash\n[ "$1 $2" = "a -tzip" ] && zip -qr "$3" "$4"\n' > "$tmp/bin/7z"
cat > "$tmp/bin/flutter" <<'FINTO'
#!/bin/bash
set -euo pipefail
echo "$*" > flutter.args
for a in "$@"; do case $a in --dart-define-from-file=*) cp "${a#*=}" definizioni ;; esac; done
case "$2" in windows) b=build/windows/x64/runner/Release e=prova_app.exe ;; linux) b=build/linux/x64/release/bundle e=prova_app ;; esac
mkdir -p "$b/data/flutter_assets"
echo '#!/bin/bash' > "$b/$e" # Git Bash riconosce gli eseguibili dal contenuto
chmod +x "$b/$e"
# Su Windows Flutter non scrive questo file.
[ "$2" = windows ] || echo "{\"version\":\"1.2.3\",\"build_number\":\"${FALSA_BUILD:-45}\"}" > "$b/data/flutter_assets/version.json"
FINTO
chmod +x "$tmp"/bin/* "$tmp"/script/*

compila() { # <piattaforma> [VAR=valore...], in una cartella nuova; con l'hook dell'app se EXTRA=1
  local piattaforma=$1
  shift
  rm -rf "$tmp/app"
  mkdir -p "$tmp/app/tool/ci" "$tmp/app/windows"
  cd "$tmp/app"
  printf 'project(x)\nset(BINARY_NAME "prova_app")\n' > windows/CMakeLists.txt
  if [ -n "${EXTRA:-}" ]; then
    printf '#!/bin/bash\necho "$1 $VERSION $BUILD $CHANNEL" > extra.args\nmkdir "$2/host"\necho extra > "$2/host/extra.txt"\n' \
      > tool/ci/release_extra.sh
    chmod +x tool/ci/release_extra.sh
  fi
  env PATH="$tmp/bin:$PATH" RUNNER_TEMP="$tmp" VERSION=1.2.3 BUILD=45 CHANNEL=beta PUBLIC=1.2.3-beta.45 APP=Prova \
    SITE_URL=https://prova.test "$@" "$tmp/script/desktop_build.sh" "$piattaforma" "$tmp/app/fuori" > log 2>&1
}
errore() {
  echo "FALLITO: $1"
  cat "$tmp/app/log"
  exit 1
}
contiene() { grep -qF -- "$2" "$tmp/app/$1" || errore "$1 non contiene «${2}»: $(cat "$tmp/app/$1")"; }
rifiuta() { # <testo atteso> <argomenti di compila...>
  local testo=$1
  shift
  if compila "$@"; then errore "accettato: $*"; fi
  contiene log "$testo"
  [ ! -e "$tmp/app/fuori/version.json" ] || errore "file preparati lo stesso: $*"
}

EXTRA=1 compila linux ENV_DART_DEFINE='{"A":"b"}' || errore "linux"
contiene flutter.args 'build linux --release --build-number=45 --dart-define=APP_VERSION=1.2.3 --dart-define=APP_BUILD=45 --dart-define=APP_CHANNEL=beta'
contiene definizioni '{"A":"b"}'
contiene extra.args 'linux 1.2.3 45 beta'
[ "$(ls fuori | paste -sd ' ' -)" = "Prova-1.2.3-beta.45.tar.gz version.json" ] || errore "file: $(ls fuori)"
[ "$(cat fuori/version.json)" = '{"version":"1.2.3","build":45,"url":"https://prova.test/linux/1.2.3-beta.45/Prova-1.2.3-beta.45.tar.gz"}' ] ||
  errore "version.json: $(cat fuori/version.json)"
tar -xzf fuori/Prova-1.2.3-beta.45.tar.gz
[ -x Prova-1.2.3-beta.45/prova_app ] && [ -f Prova-1.2.3-beta.45/host/extra.txt ] || errore "contenuto del tar.gz"

EXTRA=1 compila windows || errore "windows"
contiene log 'ENV_DART_DEFINE vuoto'
contiene versione.args 'runner/Release/prova_app.exe'
contiene runtime.args host # il controllo del runtime vede anche gli extra
contiene fuori/version.json 'https://prova.test/windows/1.2.3-beta.45/Prova-1.2.3-beta.45.zip'
# Sul runner Windows c'è 7z e può mancare unzip.
if command -v unzip > /dev/null; then unzip -q fuori/*.zip; else 7z x fuori/*.zip > /dev/null; fi
[ -f Prova-1.2.3-beta.45/prova_app.exe ] && [ -f Prova-1.2.3-beta.45/host/extra.txt ] || errore "contenuto dello zip"

compila linux || errore "senza hook"
rifiuta 'non è la 1.2.3+45' linux FALSA_BUILD=44
rifiuta 'sconosciuta' macos
rifiuta 'non adatto a un URL' linux APP='Con spazi'
rifiuta 'SITE_URL' linux SITE_URL=http://prova.test
rifiuta 'SITE_URL' linux SITE_URL=https://prova.test/
printf '#!/bin/bash\nexit 1\n' > "$tmp/script/windows_runtime_check.sh"
rifiuta '' windows
echo "desktop_build.sh ok"
