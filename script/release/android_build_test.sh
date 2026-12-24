#!/bin/bash
# Prova android_build.sh con un flutter e un tool/ci/release.sh finti. Uso: script/release/android_build_test.sh
set -euo pipefail
script=$(cd "$(dirname "$0")" && pwd)/android_build.sh
tmp=$(mktemp -d)
finito= # bash 3.2 esce con 0 da una trap dopo una variabile non definita
trap 'rm -rf "$tmp"; [ -n "$finito" ] || exit 1' EXIT
mkdir "$tmp/bin"

# Crea il file che la build avrebbe prodotto: <variante>.
cat > "$tmp/bin/crea" <<'FINTO'
#!/bin/bash
[ -z "${NIENTE:-}" ] || exit 0
mkdir -p build/app/outputs/{flutter-apk,bundle/storeRelease}
case "$1" in
  site) echo apk > build/app/outputs/flutter-apk/app-site-release.apk ;;
  store) echo aab > build/app/outputs/bundle/storeRelease/app-store-release.aab ;;
esac
FINTO
cat > "$tmp/bin/flutter" <<'FINTO'
#!/bin/bash
echo "$*" > flutter.args
for a in "$@"; do case $a in --dart-define-from-file=*) cp "${a#*=}" definizioni ;; esac; done
case "$*" in 'build apk '*'--flavor site'*) crea site ;; 'build appbundle '*'--flavor store'*) crea store ;; esac
FINTO
chmod +x "$tmp"/bin/*

# compila <variante> [VAR=valore...], in una cartella nuova; con uno script dell'app se SCRIPT=1.
compila() {
  local variante=$1
  shift
  rm -rf "$tmp/app" "$tmp/runner"
  mkdir -p "$tmp/app/tool/ci" "$tmp/runner"
  cd "$tmp/app"
  if [ -n "${SCRIPT:-}" ]; then
    printf '#!/bin/bash\necho "$* $VERSION $BUILD $CHANNEL" > script.args\ncrea "$2"\n' > tool/ci/release.sh
    chmod +x tool/ci/release.sh
  fi
  env PATH="$tmp/bin:$PATH" RUNNER_TEMP="$tmp/runner" VERSION=1.2.3 BUILD=45 CHANNEL=beta "$@" "$script" "$variante" dist > log 2>&1
}
errore() {
  echo "FALLITO: $1"
  cat "$tmp/app/log"
  exit 1
}
contiene() { grep -qxF -- "$2" "$tmp/app/$1" || errore "$1 non contiene «${2}»: $(cat "$tmp/app/$1")"; }

definizioni='--build-number=45 --dart-define=APP_VERSION=1.2.3 --dart-define=APP_BUILD=45 --dart-define=APP_CHANNEL=beta'
compila site || errore site
contiene flutter.args "build apk --release --flavor site $definizioni"
contiene log '::warning::ENV_DART_DEFINE vuoto: build senza --dart-define-from-file.'
contiene dist/site.apk apk
compila store ENV_DART_DEFINE='{"A":"b"}' || errore store
grep -qF "build appbundle --release --flavor store $definizioni --dart-define-from-file=" flutter.args || errore "argomenti store"
contiene definizioni '{"A":"b"}'
contiene dist/store.aab aab
[ -z "$(ls -A "$tmp/runner")" ] || errore "resta il file delle definizioni"
SCRIPT=1 compila store || errore "script dell'app"
contiene script.args 'android store 1.2.3 45 beta'
contiene dist/store.aab aab

if compila altra; then errore "variante sconosciuta accettata"; fi
grep -q Variante log || errore "variante sconosciuta"
if compila site NIENTE=1; then errore "build senza file accettata"; fi
grep -q 'non ha prodotto' log || errore "build senza file"
finito=1
echo "android_build.sh ok"
