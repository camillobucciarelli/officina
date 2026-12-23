#!/bin/bash
# Scompone il tag creato da versione.sh in righe CHIAVE=valore, da accodare a $GITHUB_ENV:
# VERSION (X.Y.Z), BUILD (N), CHANNEL (beta o release) e PUBLIC, la versione nei nomi e negli URL (X.Y.Z[-beta].N).
# Uso: tag.sh <vX.Y.Z+N|vX.Y.Z-beta+N> >> "$GITHUB_ENV"
set -euo pipefail

parte='(0|[1-9][0-9]*)'
if ! [[ ${1:-} =~ ^v($parte\.$parte\.$parte)(-beta)?\+([1-9][0-9]*)$ ]]; then
  echo "::error::Tag non valido: serve vX.Y.Z+N o vX.Y.Z-beta+N." >&2
  exit 1
fi
canale=release
[ -z "${BASH_REMATCH[5]}" ] || canale=beta
echo "VERSION=${BASH_REMATCH[1]}"
echo "BUILD=${BASH_REMATCH[6]}"
echo "CHANNEL=$canale"
echo "PUBLIC=${BASH_REMATCH[1]}${BASH_REMATCH[5]}.${BASH_REMATCH[6]}"
