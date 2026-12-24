#!/bin/bash
# Prova controlli.sh. Uso: script/release/controlli_test.sh
set -euo pipefail
qui=$(cd "$(dirname "$0")" && pwd)
script=$qui/controlli.sh
workflow=$qui/../../.github/workflows/release.yml
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"

segreti=(APPLE_TEAM_ID MACOS_CERTIFICATE_P12_BASE64 MACOS_CERTIFICATE_PASSWORD MACOS_PROVISION_PROFILE_BASE64
  APP_STORE_CONNECT_API_KEY_BASE64 APP_STORE_CONNECT_KEY_ID APP_STORE_CONNECT_ISSUER_ID SPARKLE_ED_PRIVATE_KEY
  R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY R2_ACCOUNT_ID R2_BUCKET)

lancia() { # [VAR=valore...]: tutto a posto, tranne quello che cambia
  env "${segreti[@]/%/=true}" PLATFORMS=macos GITHUB_REF=refs/heads/main DEFAULT_BRANCH=main "$@" "$script" > out 2> err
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
  [ "$(cat out)" = "$atteso" ] || fallito "uscita inattesa: $*"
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

ok='piattaforme=["macos"]'
accetta "$ok"
accetta "$ok" PLATFORMS=$'  macos\n'

# Ramo.
rifiuta 'ramo predefinito' 1 GITHUB_REF=refs/heads/altro
rifiuta 'ramo predefinito' 1 GITHUB_REF=refs/tags/main

# Piattaforme.
rifiuta 'Nessuna piattaforma' 1 PLATFORMS=
rifiuta 'Nessuna piattaforma' 1 PLATFORMS=$' \n'
for p in amiga macOS macos,ios '*'; do rifiuta "«${p}» sconosciuta" 1 PLATFORMS="macos $p"; done
# Una piattaforma accettata senza job verrebbe saltata in silenzio dopo il tag; una con il job deve essere accettata.
for p in macos ios android windows linux chrome; do
  if grep -qF "uses: ./.github/workflows/$p.yml" "$workflow"; then
    lancia PLATFORMS="$p" || fallito "$p ha il job in release.yml ma controlli.sh la rifiuta"
  else
    rifiuta "«${p}» non ancora collegata" 1 PLATFORMS=$'macos\n'"$p"
  fi
done

# Segreti: ognuno è obbligatorio, e release.yml lo passa allo script.
for s in "${segreti[@]}"; do
  rifiuta "Segreto $s non impostato" 1 "$s=false"
  grep -qF "$s: \${{ secrets.$s != '' }}" "$workflow" || fallito "release.yml non passa $s ai controlli"
done
rifiuta 'Segreto R2_BUCKET' 2 R2_BUCKET= APPLE_TEAM_ID=false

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
echo "controlli.sh ok"
