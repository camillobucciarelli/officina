#!/bin/bash
# Controlla un APK o un AAB firmato prima di pubblicarlo: firma valida di ogni parte del file, un solo firmatario con il
# certificato atteso (mai la chiave di debug), versione e numero di build del tag, nessuna build di debug.
# Uso: ANDROID_HOME=... VERSION=X.Y.Z BUILD=N android_verifica.sh <file.apk|file.aab> <SHA-256 del certificato, con o senza «:»>
set -euo pipefail
qui=$(cd "$(dirname "$0")" && pwd)

errore() {
  echo "::error::$1" >&2
  exit 1
}

file=${1:?uso: android_verifica.sh <file> <sha256 del certificato>}
normale() { tr -d ':' | tr 'A-F' 'a-f'; }
atteso=$(normale <<< "${2:?uso: android_verifica.sh <file> <sha256 del certificato>}")
: "${ANDROID_HOME:?}" "${VERSION:?}" "${BUILD:?}"
[[ $atteso =~ ^[0-9a-f]{64}$ ]] || errore "android-cert-sha256 non è l'impronta SHA-256 di un certificato."

case "$file" in
  *.apk)
    apksigner=$(printf '%s\n' "$ANDROID_HOME"/build-tools/*/apksigner | sort -V | tail -n 1)
    [ -x "$apksigner" ] || errore "Manca apksigner in $ANDROID_HOME/build-tools."
    certificati=$("$apksigner" verify --print-certs "$file") || errore "$file: firma non valida."
    # «Signer #1 certificate ...» o «V2 Signer: certificate ...» secondo i build-tools: una riga per schema di firma.
    firmatari=$(sed -n 's/^.*Signer.* certificate SHA-256 digest: //p' <<< "$certificati")
    ;;
  *.aab)
    # Senza -strict jarsigner accetta anche file aggiunti dopo la firma. L'exit è una maschera di bit: 4 è la catena non
    # verificabile, normale per una chiave di upload autofirmata; ogni altro bit è un errore.
    esito=0
    verifica=$(LC_ALL=C jarsigner -J-Duser.language=en -verify -strict "$file" 2>&1) || esito=$?
    grep -q '^jar verified' <<< "$verifica" && [ $((esito & ~4)) -eq 0 ] ||
      { echo "$verifica" >&2; errore "$file: non firmato, o non in ogni sua parte (jarsigner $esito)."; }
    firmatari=$(keytool -J-Duser.language=en -printcert -jarfile "$file" | sed -n 's/^[[:space:]]*SHA256: //p')
    ;;
  *) errore "$file non è un APK né un AAB." ;;
esac
firmatari=$(normale <<< "$firmatari" | sort -u)
[ "$firmatari" = "$atteso" ] || errore "$file è firmato da ${firmatari:-nessuno}, non da $atteso."

manifest=$("$qui/android_manifest.sh" "$file")
read -r package codice nome <<< "$manifest"
[ "$codice" = "$BUILD" ] || errore "versionCode di $file è $codice, non $BUILD."
[ "$nome" = "$VERSION" ] || errore "versionName di $file è $nome, non $VERSION."
echo "${file##*/}: $package $nome+$codice, firmato da $atteso"
