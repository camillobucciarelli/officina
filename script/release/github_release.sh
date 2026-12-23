#!/bin/bash
# Carica i file nella GitHub Release del tag, creandola se manca (la beta come prerelease). Si può rilanciare.
# Prima si prova a crearla e poi si guarda se c'è: così due job insieme non si ostacolano.
# Uso: GH_TOKEN=... GH_REPO=<owner/repo> CHANNEL=<beta|release> github_release.sh <tag> <file...>
set -euo pipefail
tag=${1:?uso: github_release.sh <tag> <file...>}
shift
opzioni=(--verify-tag --title "$tag" --generate-notes)
[ "${CHANNEL:?}" != beta ] || opzioni+=(--prerelease)
gh release create "$tag" "${opzioni[@]}" || gh release view "$tag" > /dev/null
gh release upload "$tag" "$@" --clobber
