#!/bin/bash
# Prova controlli.sh. Uso: script/release/controlli_test.sh
set -euo pipefail
qui=$(cd "$(dirname "$0")" && pwd)
script=$qui/controlli.sh
workflow=$qui/../../.github/workflows/release.yml
tmp=$(mktemp -d)
finito= # bash 3.2 esce con 0 da una trap dopo una variabile non definita
trap 'rm -rf "$tmp"; [ -n "$finito" ] || exit 1' EXIT
cd "$tmp"

r2='R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY R2_ACCOUNT_ID R2_BUCKET'
segreti_di() { # <piattaforma>: i segreti di repo senza i quali la release non parte
  case "$1" in
    macos) echo "APPLE_TEAM_ID MACOS_CERTIFICATE_P12_BASE64 MACOS_CERTIFICATE_PASSWORD MACOS_PROVISION_PROFILE_BASE64
      APP_STORE_CONNECT_API_KEY_BASE64 APP_STORE_CONNECT_KEY_ID APP_STORE_CONNECT_ISSUER_ID SPARKLE_ED_PRIVATE_KEY $r2" ;;
    ios) echo APPLE_TEAM_ID APP_STORE_CONNECT_API_KEY_BASE64 APP_STORE_CONNECT_KEY_ID APP_STORE_CONNECT_ISSUER_ID ;;
    android) echo "ANDROID_KEYSTORE_BASE64 ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_ALIAS ANDROID_KEY_PASSWORD $r2" ;;
    windows | linux) echo "$r2" ;;
  esac
}
variabili_di() { # <piattaforma>
  case "$1" in
    android) echo APP SITE_URL ANDROID_CERT_SHA256 ;;
    windows | linux) echo APP SITE_URL ;;
  esac
}
cert=$(printf 'AB:%.0s' {1..31})AB
valori=(APP=Prova SITE_URL=https://prova.example ANDROID_CERT_SHA256="$cert")

lancia() { # [VAR=valore...]: una release di macos, con tutto a posto tranne quello che cambia
  local s pronti=()
  for s in $(segreti_di macos); do pronti+=("$s=true"); done
  env "${pronti[@]}" PLATFORMS=macos GITHUB_REF=refs/heads/main DEFAULT_BRANCH=main "$@" "$script" > out 2> err
}
fallito() {
  echo "$1"
  cat out err
  exit 1
}
accetta() { # <uscita attesa> [VAR=valore...]
  local atteso=$1
  shift
  lancia "$@" || fallito "rifiutato: $*"
  [ "$(paste -sd ' ' out)" = "$atteso" ] || fallito "uscita inattesa: $*"
}
rifiuta() { # <testo atteso> <numero di errori> [VAR=valore...]
  local testo=$1 numero=$2
  shift 2
  if lancia "$@"; then fallito "accettato: $*"; fi
  [ ! -s out ] || fallito "uscita non vuota: $*"
  grep -qF -- "$testo" err || fallito "manca «${testo}»"
  [ "$(wc -l < err | tr -d ' ')" = "$numero" ] || fallito "attesi $numero errori: $*"
  ! grep -q VALORE err || fallito "un valore è finito nel log"
}

ok='piattaforme=["macos"] solo_beta=[] sito=false'
accetta "$ok"
accetta "$ok" PLATFORMS=$'  macos\n'

# Ramo.
rifiuta 'ramo predefinito' 1 GITHUB_REF=refs/heads/altro
rifiuta 'ramo predefinito' 1 GITHUB_REF=refs/tags/main

# Piattaforme.
rifiuta 'Nessuna piattaforma' 1 PLATFORMS=
rifiuta 'Nessuna piattaforma' 1 PLATFORMS=$' \n'
for p in amiga macOS macos,ios '*'; do rifiuta "«${p}» sconosciuta" 1 PLATFORMS="macos $p"; done
# Una piattaforma accettata senza job verrebbe saltata in silenzio dopo il tag.
for p in macos ios android windows linux chrome; do
  grep -qF "uses: ./.github/workflows/$p.yml" "$workflow" || fallito "$p non ha il job in release.yml"
  # Solo ciò che serve a lei: i segreti e le variabili delle altre piattaforme non devono bloccarla.
  pronti=(PLATFORMS="$p")
  for s in $(segreti_di macos); do pronti+=("$s="); done
  for s in $(segreti_di "$p"); do pronti+=("$s=true"); done
  for v in $(variabili_di "$p"); do
    for coppia in "${valori[@]}"; do [ "${coppia%%=*}" != "$v" ] || pronti+=("$coppia"); done
  done
  accetta "piattaforme=[\"$p\"] solo_beta=[] sito=false" "${pronti[@]}"
  for s in $(segreti_di "$p"); do
    rifiuta "Segreto $s non impostato" 1 "${pronti[@]}" "$s=false"
    grep -qF "$s: \${{ secrets.$s != '' }}" "$workflow" || fallito "release.yml non passa $s ai controlli"
  done
  for v in $(variabili_di "$p"); do
    rifiuta "Variabile $v non impostata" 1 "${pronti[@]}" "$v="
    rifiuta "La variabile $v non è" 1 "${pronti[@]}" "$v=VALORE/"
    grep -qF "$v: \${{ vars.$v }}" "$workflow" || fallito "release.yml non passa $v ai controlli"
  done
  # Senza, le pagine download uscirebbero prima che la piattaforma abbia finito.
  sed -n '/^  pagina:/,$p' "$workflow" | grep -E '^    needs: ' | grep -qw "$p" || fallito "pagina non aspetta $p"
done

# Più piattaforme insieme: un errore per nome, anche se serve a tutte.
accetta 'piattaforme=["macos","windows","linux"] solo_beta=["windows","linux"] sito=false' \
  PLATFORMS='macos windows linux' SOLO_BETA='windows linux' "${valori[@]}"
rifiuta 'Segreto R2_BUCKET' 1 PLATFORMS='macos windows linux' "${valori[@]}" R2_BUCKET=
rifiuta 'Variabile APP non' 1 PLATFORMS='windows linux' "${valori[@]}" APP=
rifiuta 'Segreto R2_BUCKET' 2 R2_BUCKET= APPLE_TEAM_ID=false

# In prova possono stare solo le piattaforme che hanno `solo-beta`.
for p in macos android VALORE '*'; do rifiuta 'SOLO_BETA accetta solo' 1 SOLO_BETA="$p"; done
for p in windows linux; do
  grep -qF "solo-beta: \${{ contains(fromJSON(needs.controlli.outputs.solo_beta), '$p') }}" "$workflow" ||
    fallito "release.yml non passa solo-beta a $p"
done
grep -qF 'SOLO_BETA: ${{ vars.SOLO_BETA }}' "$workflow" || fallito "release.yml non passa SOLO_BETA ai controlli"

# Il sito: la pagina lo pubblica su R2 anche se l'app ha solo l'estensione Chrome.
mkdir site
accetta 'piattaforme=["chrome"] solo_beta=[] sito=true' PLATFORMS=chrome
rifiuta 'Segreto R2_BUCKET' 1 PLATFORMS=chrome R2_BUCKET=
rmdir site
mkdir -p tool/ci
touch tool/ci/site.sh
accetta 'piattaforme=["chrome"] solo_beta=[] sito=true' PLATFORMS=chrome
rm -r tool

# ENV_DART_DEFINE conta solo se l'app ha il file di esempio.
accetta "$ok" ENV_DART_DEFINE='non JSON'
echo '{"CLIENTE": "il-tuo-cliente", "CHIAVE": "la-tua-chiave", "ATTIVO": true}' > .env.dart.define.example.json
accetta "$ok" ENV_DART_DEFINE='{"CLIENTE": "a", "CHIAVE": "b", "ATTIVO": false, "IN_PIU": "c"}'
rifiuta 'ENV_DART_DEFINE non impostato' 1
rifiuta 'non è un oggetto JSON' 1 ENV_DART_DEFINE='CLIENTE=VALORE'
rifiuta 'non è un oggetto JSON' 1 ENV_DART_DEFINE='["VALORE"]'
rifiuta 'non è un oggetto JSON' 1 ENV_DART_DEFINE='"VALORE"'
rifiuta 'CHIAVE manca' 1 ENV_DART_DEFINE='{"CLIENTE": "VALORE", "ATTIVO": false}'
rifiuta 'CHIAVE manca' 1 ENV_DART_DEFINE='{"CLIENTE": "VALORE", "CHIAVE": "", "ATTIVO": false}'
rifiuta 'CLIENTE manca' 1 ENV_DART_DEFINE='{"CLIENTE": "il-tuo-cliente", "CHIAVE": "VALORE", "ATTIVO": false}'
rifiuta 'CLIENTE manca' 3 ENV_DART_DEFINE='{}'
echo '[' > .env.dart.define.example.json
rifiuta 'example.json non è un oggetto JSON' 1 ENV_DART_DEFINE='{"CLIENTE": "VALORE"}'
finito=1
echo "controlli.sh ok"
