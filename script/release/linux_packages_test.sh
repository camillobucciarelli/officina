#!/bin/bash
# Prova linux_packages.sh sul vero pr.yml, con un sudo finto che registra i comandi invece di eseguirli.
# Uso: script/release/linux_packages_test.sh   (serve yq)
set -euo pipefail
script=$(cd "$(dirname "$0")" && pwd)/linux_packages.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
printf '#!/bin/bash\necho "$*" >> "%s/comandi"\n' "$tmp" > "$tmp/bin/sudo"
chmod +x "$tmp/bin/sudo"
PATH="$tmp/bin:$PATH" "$script"
# L'ultimo comando installa i pacchetti già scaricati, tutti nella stessa riga.
grep -qE '^apt-get install .*--no-download clang .*libgtk-3-dev .*libnotify-dev$' <<< "$(tail -n 1 "$tmp/comandi")" ||
  { echo "FALLITO:"; cat "$tmp/comandi"; exit 1; }
echo "linux_packages.sh ok"
