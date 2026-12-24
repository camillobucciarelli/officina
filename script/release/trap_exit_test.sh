#!/bin/bash
# In bash 3.2, quello di macOS, uno script con `set -u` e un trap EXIT esce con 0 se incontra una variabile non definita,
# anche con ${VAR:?}: il job prosegue come se fosse riuscito. Prova il trap di ogni script che gira su macOS, che esce
# con 0 solo se lo script ha messo `finito=1`. Uso: script/release/trap_exit_test.sh
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Girano solo su Linux o in Git Bash, con bash 5, che esce con 1. Uno script nuovo si controlla finché non è qui.
altrove=" android_build android_firma android_manifest chrome_upload desktop_build github_release gitleaks play_upload pubblica pubblica_sito "

# esce <atteso> <righe>: l'exit di uno script con quelle righe, dove le variabili usate dal trap hanno un valore.
esce() {
  local rc=0
  { printf '#!/bin/bash\nset -euo pipefail\n%s\n' "$2"; } > "$tmp/prova.sh"
  /bin/bash "$tmp/prova.sh" > /dev/null 2>&1 || rc=$?
  [ "$rc" -eq "$1" ] || { echo "FALLITO: exit $rc invece di $1:"; cat "$tmp/prova.sh"; exit 1; }
}
# Il difetto: se un giorno questa riga fallisce, la cautela non serve più.
[ "${BASH_VERSINFO[0]}" -ne 3 ] || esce 0 $'trap true EXIT\necho "$inesistente"'

controllati=0
for f in */*.sh; do
  nome=$(basename "$f" .sh)
  [[ $nome != *_test && $altrove != *" $nome "* ]] || continue
  trap_exit=$(sed -n 's/^ *\(trap .* EXIT\)$/\1/p' "$f")
  [ -n "$trap_exit" ] || continue
  grep -qE '^ *finito=1$|finito=1 && exit 0' "$f" || { echo "FALLITO: $f non mette mai finito=1"; exit 1; }
  if grep -nE '(^ *|(&&|\|\|) )exit( 0)?$' "$f" | grep -v 'finito=1'; then echo "FALLITO: $f esce con 0 senza finito=1"; exit 1; fi
  variabili=
  for v in $(grep -oE '\$[a-z_][a-z0-9_]*' <<< "$trap_exit" | tr -d '$' | grep -vxE 'esito|finito' | sort -u); do
    variabili+="$v=$tmp/niente"$'\n'
  done
  inizio=$variabili$'finito=\n'$trap_exit$'\n'
  esce 1 "$inizio"'echo "$inesistente"'
  esce 1 "$inizio"': "${INESISTENTE:?}"'
  esce 1 "$inizio"false
  esce 7 "$inizio"'exit 7'
  esce 0 "$inizio"finito=1
  controllati=$((controllati + 1))
done
[ "$controllati" -gt 0 ] || { echo "FALLITO: nessuno script controllato"; exit 1; }
echo "trap EXIT di $controllati script ok"
