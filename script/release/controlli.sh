#!/bin/bash
# Controlla che la release possa partire, prima che versione.yml crei il tag: ramo, piattaforme, variabili e segreti di
# repo, chiavi di ENV_DART_DEFINE. Segnala tutti gli errori insieme e solo per nome, mai con un valore.
# I segreti di un environment qui non si leggono: li controlla il job che li usa.
# Stampa, da accodare a $GITHUB_OUTPUT: piattaforme=<elenco JSON>, solo_beta=<elenco JSON> e sito=<true|false>.
# Uso, dalla radice dell'app: PLATFORMS='macos ...' [SOLO_BETA='windows ...'] [APP=... SITE_URL=... ANDROID_CERT_SHA256=...]
#      GITHUB_REF=... DEFAULT_BRANCH=... [ENV_DART_DEFINE=...] <SEGRETO>=<true|false>... controlli.sh
set -euo pipefail

errori=0
errore() {
  echo "::error::$1" >&2
  errori=1
}

[ "${GITHUB_REF:-}" = "refs/heads/${DEFAULT_BRANCH:?}" ] ||
  errore "La release parte solo dal ramo predefinito ($DEFAULT_BRANCH), non da ${GITHUB_REF:-un riferimento vuoto}."

r2='R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY R2_ACCOUNT_ID R2_BUCKET'
apple='APPLE_TEAM_ID APP_STORE_CONNECT_API_KEY_BASE64 APP_STORE_CONNECT_KEY_ID APP_STORE_CONNECT_ISSUER_ID'
segreti=
variabili=
# Separate da spazi o a capo; `read` non espande gli asterischi.
read -r -d '' -a piattaforme <<< "${PLATFORMS:-}" || true
[ "${#piattaforme[@]}" -gt 0 ] || errore "Nessuna piattaforma nella variabile PLATFORMS."
for p in ${piattaforme[@]+"${piattaforme[@]}"}; do
  case "$p" in
    # Una piattaforma collegata ha qui i segreti e le variabili di repo che le servono e in release.yml il suo job.
    macos)
      segreti="$segreti $apple $r2 MACOS_CERTIFICATE_P12_BASE64 MACOS_CERTIFICATE_PASSWORD
        MACOS_PROVISION_PROFILE_BASE64 SPARKLE_ED_PRIVATE_KEY"
      ;;
    android)
      segreti="$segreti $r2 ANDROID_KEYSTORE_BASE64 ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_ALIAS ANDROID_KEY_PASSWORD"
      variabili="$variabili APP SITE_URL ANDROID_CERT_SHA256"
      ;;
    windows | linux)
      segreti="$segreti $r2"
      variabili="$variabili APP SITE_URL"
      ;;
    chrome) ;; # solo segreti di environment
    ios) errore "Piattaforma «${p}» non ancora collegata a release.yml." ;;
    *) errore "Piattaforma «${p}» sconosciuta: usa macos, ios, android, windows, linux o chrome." ;;
  esac
done

# Un'altra piattaforma qui uscirebbe per tutti, contro ciò che l'elenco promette.
read -r -d '' -a solo_beta <<< "${SOLO_BETA:-}" || true
for p in ${solo_beta[@]+"${solo_beta[@]}"}; do
  case "$p" in
    windows | linux) ;;
    *) errore "La variabile SOLO_BETA accetta solo windows e linux, separati da spazi." ;;
  esac
done

for nome in $(printf '%s\n' $variabili | sort -u); do
  valore=${!nome:-}
  case "$nome" in
    APP) forma='^[A-Za-z0-9][A-Za-z0-9._-]*$' attesa="un nome adatto a un URL: lettere, cifre, punto, _ e -" ;;
    SITE_URL) forma='^https://[A-Za-z0-9./_-]*[A-Za-z0-9]$' attesa="https://<dominio>, senza / finale" ;;
    ANDROID_CERT_SHA256) forma='^[0-9A-Fa-f]{64}$' attesa="un'impronta SHA-256" valore=${valore//:/} ;;
  esac
  if [ -z "$valore" ]; then
    errore "Variabile $nome non impostata."
  elif ! [[ $valore =~ $forma ]]; then
    errore "La variabile $nome non è $attesa."
  fi
done

# Senza sito il job `pagina` si salta. Un'app può averne uno anche se nessuna sua piattaforma usa R2.
sito=false
if [ -d site ] || [ -e tool/ci/site.sh ]; then
  sito=true
  segreti="$segreti $r2"
fi

# Una volta sola anche se più piattaforme usano lo stesso segreto.
for nome in $(printf '%s\n' $segreti | sort -u); do
  [ "${!nome:-}" = true ] || errore "Segreto $nome non impostato."
done

esempio=.env.dart.define.example.json
if [ -f "$esempio" ]; then
  # Gli errori di jq possono citare il contenuto: non si stampano. Il segreto arriva da env, non dagli argomenti.
  if ! jq -e 'type == "object"' "$esempio" > /dev/null 2>&1; then
    errore "$esempio non è un oggetto JSON."
  elif [ -z "${ENV_DART_DEFINE:-}" ]; then
    errore "Segreto ENV_DART_DEFINE non impostato: serve per le chiavi di $esempio."
  elif ! chiavi=$(jq -r '(env.ENV_DART_DEFINE | fromjson) as $d | to_entries[] | $d[.key] as $v
      | select($v == null or $v == "" or $v == .value) | .key' "$esempio" 2> /dev/null); then
    errore "Il segreto ENV_DART_DEFINE non è un oggetto JSON."
  else
    while IFS= read -r chiave; do
      [ -z "$chiave" ] || errore "ENV_DART_DEFINE: $chiave manca, è vuota o ha ancora il valore d'esempio."
    done <<< "$chiavi"
  fi
fi

[ "$errori" = 0 ] || exit 1
printf 'piattaforme=%s\n' "$(jq -cn '$ARGS.positional' --args "${piattaforme[@]}")"
printf 'solo_beta=%s\n' "$(jq -cn '$ARGS.positional' --args ${solo_beta[@]+"${solo_beta[@]}"})"
echo "sito=$sito"
