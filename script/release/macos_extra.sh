#!/bin/bash
# Fa i .pkg extra di un'app macOS dal contenuto preparato da tool/ci/release_extra.sh (README.md): firma gli eseguibili con
# Developer ID, crea il pacchetto, lo notarizza e lo mette accanto al DMG. Il codice dell'app non vede i certificati.
# Ogni extra è una cartella <nome>.pkg/<identificatore del pacchetto>/, e dentro ciò che va installato a partire da /.
# Uso: PUBLIC=... VERSION=... BUILD=... SIGNING_IDENTITY=... INSTALLER_IDENTITY=... APP_STORE_CONNECT_...=...
#      macos_extra.sh <cartella degli extra> <cartella da pubblicare>
set -euo pipefail
extra=${1:?uso: macos_extra.sh <extra> <release>}
release=${2:?uso: macos_extra.sh <extra> <release>}
: "${PUBLIC:?}" "${VERSION:?}" "${BUILD:?}" "${SIGNING_IDENTITY:?}" "${INSTALLER_IDENTITY:?}"
qui=$(cd "$(dirname "$0")" && pwd)

errore() {
  echo "::error::$1" >&2
  exit 1
}

# Il nome con cui pubblica.sh scriverà l'alias, senza badare alle maiuscole.
alias_di() { printf '%s\n' "${1/-$PUBLIC./.}" | tr '[:upper:]' '[:lower:]'; }
usati=$'\nversion.json\nappcast.xml\n'
for f in "$release"/*; do usati+=$(alias_di "${f##*/}")$'\n'; done

# Prima tutti i controlli, poi le firme.
shopt -s nullglob dotglob
pacchetti=("$extra"/*)
[ "${#pacchetti[@]}" -gt 0 ] || errore "tool/ci/release_extra.sh non ha lasciato extra."
for p in "${pacchetti[@]}"; do
  nome=${p##*/}
  [[ $nome =~ ^[A-Za-z0-9][A-Za-z0-9._-]*\.pkg$ ]] || errore "L'extra «${nome}» non è <nome>.pkg."
  a=$(alias_di "$nome")
  [[ $usati != *$'\n'"$a"$'\n'* ]] || errore "L'extra $nome si confonde con un altro file della release."
  usati+=$a$'\n'
  [ -d "$p" ] && [ ! -L "$p" ] || errore "L'extra $nome non è una cartella: lo firma e lo crea officina."
  radice=("$p"/*)
  [ "${#radice[@]}" -eq 1 ] && [ -d "${radice[0]}" ] && [ ! -L "${radice[0]}" ] &&
    [[ ${radice[0]##*/} =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]] ||
    errore "L'extra $nome deve contenere solo la cartella <identificatore del pacchetto>."
done

for p in "${pacchetti[@]}"; do
  radice=("$p"/*)
  pkg=$release/${p##*/}
  # ponytail: eseguibili sciolti. Per una .app dentro un pacchetto servirebbe l'ordine di sign_app.sh.
  # Gli entitlement sono quelli della firma ad hoc lasciata dall'app, come per la .app.
  while IFS= read -r -d '' f; do
    [[ $(file -b "$f") == *Mach-O* ]] || continue
    codesign --force --options runtime --timestamp --preserve-metadata=identifier,entitlements \
      --sign "$SIGNING_IDENTITY" "$f"
    codesign --verify --strict "$f"
  done < <(find "${radice[0]}" -type f -print0)
  xattr -cr "${radice[0]}"
  COPYFILE_DISABLE=1 pkgbuild --root "${radice[0]}" --identifier "${radice[0]##*/}" --version "$VERSION.$BUILD" \
    --install-location / --ownership recommended --sign "$INSTALLER_IDENTITY" --timestamp "$pkg"
  "$qui/notarize.sh" "$pkg"
  xcrun stapler validate "$pkg"
  spctl --assess --type install --verbose=2 "$pkg"
done
