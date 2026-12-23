#!/bin/bash
# Stampa il tag della prossima release dell'app: vX.Y.Z+N (release) o vX.Y.Z-beta+N (beta). Non crea nulla.
# N è un contatore unico per app: max(+N del file di versione, +N più alto fra i tag v* di origin) + 1.
# Uso, dalla radice dell'app: tag=$(versione.sh <beta|release>)
set -euo pipefail

errore() {
  echo "::error::$1" >&2
  exit 1
}

canale=${1:-}
case "$canale" in
  beta) suffisso=-beta ;;
  release) suffisso= ;;
  *) errore "Canale «${canale}» sconosciuto: usa beta o release." ;;
esac

if [ -f pubspec.yaml ]; then
  file=pubspec.yaml
  completa=$(sed -n 's/^version:[[:space:]]*//p' "$file")
elif [ -f Info.plist ]; then
  file=Info.plist
  # python3 e non plutil o PlistBuddy, che su Linux non esistono.
  completa=$(python3 -I -c '
import plistlib
with open("Info.plist", "rb") as f:
    p = plistlib.load(f)
print(p.get("CFBundleShortVersionString", ""), p.get("CFBundleVersion", ""), sep="+")') || errore "Info.plist illeggibile."
else
  errore "Né pubspec.yaml né Info.plist nella cartella corrente."
fi

# Niente zeri iniziali in X.Y.Z: v01.7.0 sfuggirebbe al confronto con v1.7.0.
parte='(0|[1-9][0-9]*)'
[[ $completa =~ ^($parte\.$parte\.$parte)\+([0-9]+)$ ]] ||
  errore "Versione «${completa}» in $file non valida: serve X.Y.Z+N, con N numerico (in Info.plist N è CFBundleVersion)."
versione=${BASH_REMATCH[1]}
n_file=${BASH_REMATCH[5]}

# Senza l'elenco dei tag ci si ferma: un errore di rete non vuol dire "nessun tag".
remoti=$(git ls-remote --tags --refs origin 'refs/tags/v*') || errore "Impossibile leggere i tag di origin."
tag=$(sed 's|^.*[[:space:]]refs/tags/||' <<< "$remoti")

if [ "$canale" = beta ] && awk -v v="v$versione" '$0 == v || index($0, v "+") == 1 { r = 1 } END { exit !r }' <<< "$tag"; then
  errore "La $versione è già rilasciata: niente beta. Alza X.Y.Z in $file."
fi

n_tag=$(sed -n 's/^v.*+\([0-9][0-9]*\)$/\1/p' <<< "$tag" | sort -n | tail -n 1)
# 10#: con uno zero iniziale bash leggerebbe un numero ottale.
n_file=$((10#$n_file))
n_tag=$((10#${n_tag:-0}))
echo "v$versione$suffisso+$(((n_file > n_tag ? n_file : n_tag) + 1))"
