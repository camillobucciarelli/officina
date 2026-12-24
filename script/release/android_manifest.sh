#!/bin/bash
# Stampa «<package> <versionCode> <versionName>» di un APK o di un AAB. Si ferma se l'app è compilata in debug.
# Uso: ANDROID_HOME=... android_manifest.sh <file.apk|file.aab>
set -euo pipefail

errore() {
  echo "::error::$1" >&2
  exit 1
}

file=${1:?uso: android_manifest.sh <file.apk|file.aab>}
: "${ANDROID_HOME:?}"
aapt2=$(printf '%s\n' "$ANDROID_HOME"/build-tools/*/aapt2 | sort -V | tail -n 1)
[ -x "$aapt2" ] || errore "Manca aapt2 in $ANDROID_HOME/build-tools."

if [[ $file == *.aab ]]; then
  # Il manifest di un AAB è in protobuf: aapt2 lo legge se il modulo base ha la forma di un APK. `unzip -p` scrive solo
  # il contenuto: un link simbolico nell'archivio non porta fuori dalla cartella.
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  { unzip -p "$file" base/manifest/AndroidManifest.xml > "$tmp/AndroidManifest.xml" &&
    unzip -p "$file" base/resources.pb > "$tmp/resources.pb"; } || errore "$file non è un AAB."
  (cd "$tmp" && zip -q base.apk AndroidManifest.xml resources.pb)
  file=$tmp/base.apk
fi
dati=$("$aapt2" dump badging "$file") || errore "Manifest illeggibile in $1."
! grep -q '^application-debuggable' <<< "$dati" || errore "$1 è una build di debug."
riga=$(sed -n "s/^package: name='\([A-Za-z0-9._]*\)' versionCode='\([0-9]*\)' versionName='\([^' ]*\)'.*/\1 \2 \3/p" <<< "$dati")
[[ $riga =~ ^[^\ ]+\ [0-9]+\ [^\ ]+$ ]] || errore "Package o versione illeggibili in $1."
echo "$riga"
