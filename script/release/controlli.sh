#!/bin/bash
# Controlla che la release possa partire, prima che versione.yml crei il tag: ramo, piattaforme, segreti di repo e
# chiavi di ENV_DART_DEFINE. Segnala tutti gli errori insieme e solo per nome, mai con un valore.
# I segreti di un environment qui non si leggono: li controlla il job che li usa.
# Stampa piattaforme=<elenco JSON>, da accodare a $GITHUB_OUTPUT.
# Uso, dalla radice dell'app: PLATFORMS='macos ...' GITHUB_REF=... DEFAULT_BRANCH=... [ENV_DART_DEFINE=...]
#      <SEGRETO>=<true|false>... controlli.sh
set -euo pipefail

errori=0
errore() {
  echo "::error::$1" >&2
  errori=1
}

[ "${GITHUB_REF:-}" = "refs/heads/${DEFAULT_BRANCH:?}" ] ||
  errore "La release parte solo dal ramo predefinito ($DEFAULT_BRANCH), non da ${GITHUB_REF:-un riferimento vuoto}."

segreti=
# Separate da spazi o a capo; `read` non espande gli asterischi.
read -r -d '' -a piattaforme <<< "${PLATFORMS:-}" || true
[ "${#piattaforme[@]}" -gt 0 ] || errore "Nessuna piattaforma in platforms."
for p in ${piattaforme[@]+"${piattaforme[@]}"}; do
  case "$p" in
    # Una piattaforma collegata ha qui i suoi segreti di repo obbligatori e in release.yml il suo job.
    macos)
      segreti="$segreti APPLE_TEAM_ID MACOS_CERTIFICATE_P12_BASE64 MACOS_CERTIFICATE_PASSWORD
        MACOS_PROVISION_PROFILE_BASE64 APP_STORE_CONNECT_API_KEY_BASE64 APP_STORE_CONNECT_KEY_ID
        APP_STORE_CONNECT_ISSUER_ID SPARKLE_ED_PRIVATE_KEY R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY R2_ACCOUNT_ID R2_BUCKET"
      ;;
    chrome) ;; # solo segreti di environment
    ios | android | windows | linux) errore "Piattaforma «${p}» non ancora collegata a release.yml." ;;
    *) errore "Piattaforma «${p}» sconosciuta: usa macos, ios, android, windows, linux o chrome." ;;
  esac
done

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
