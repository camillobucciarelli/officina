#!/bin/bash
# Installa i pacchetti apt per compilare un'app Flutter per Linux: elenco e comandi sono quelli del passo «Dipendenze di
# build Linux» di pr.yml, che resta l'unica fonte. Lì lo script sta nel workflow perché quei job non estraggono officina.
# Uso, su un runner Ubuntu: linux_packages.sh
set -euo pipefail
workflow=$(cd "$(dirname "$0")/../.." && pwd)/.github/workflows/pr.yml
passo='explode(.) | .jobs.build.steps[] | select(.name == "Dipendenze di build Linux")'
PACCHETTI=$(yq -e "$passo | .env.PACCHETTI" "$workflow")
export PACCHETTI
comandi=$(yq -e "$passo | .run" "$workflow")
bash -eo pipefail -c "$comandi"
