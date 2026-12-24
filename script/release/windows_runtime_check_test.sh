#!/bin/bash
# Prova windows_runtime_check.sh con un dumpbin finto e, su Windows, anche con quello vero.
# Uso: script/release/windows_runtime_check_test.sh
set -euo pipefail
script=$(cd "$(dirname "$0")" && pwd)/windows_runtime_check.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/app"

finto() { printf '#!/bin/bash\n%s\n' "$1" > "$tmp/dumpbin"; chmod +x "$tmp/dumpbin"; }
passa() { DUMPBIN="$tmp/dumpbin" "$script" "$tmp/app" > "$tmp/log" 2>&1 || { echo "FALLITO: $1"; cat "$tmp/log"; exit 1; }; }
rifiuta() { # <nome> <testo atteso>
  if DUMPBIN="$tmp/dumpbin" "$script" "$tmp/app" > "$tmp/log" 2>&1; then echo "FALLITO, accettato: $1"; exit 1; fi
  grep -qF "$2" "$tmp/log" || { echo "FALLITO: $1"; cat "$tmp/log"; exit 1; }
}

finto 'printf "Dump of file %s\r\n\r\n  Image has the following dependencies:\r\n\r\n" "$3"
printf "    %s\r\n" flutter_windows.dll MSVCP140.dll VCRUNTIME140.dll KERNEL32.dll
printf "\r\n  Summary\r\n\r\n        1000 .data\r\n"'
rifiuta "cartella vuota" "Nessun .exe o .dll"
touch "$tmp/app/prova.exe" "$tmp/app/plugin.dll"
rifiuta "runtime assente" "MSVCP140.dll"
touch "$tmp/app/MSVCP140.dll"
rifiuta "runtime a metà" "VCRUNTIME140.dll"
touch "$tmp/app/VCRUNTIME140.dll"
passa "runtime presente, le DLL di sistema non servono"
finto 'echo "    KERNEL32.dll"'
rifiuta "output senza runtime" "non letto"
finto 'echo rotto >&2; exit 1'
rifiuta "dumpbin fallisce" "rotto"

case "$(uname -s)" in
  MINGW* | MSYS*)
    # msvcp140.dll dipende da vcruntime140.dll: da sola non basta, insieme sì.
    rm "$tmp"/app/*
    cp /c/Windows/System32/msvcp140.dll "$tmp/app/"
    if "$script" "$tmp/app" > "$tmp/log" 2>&1; then echo "FALLITO: dumpbin vero, runtime a metà accettato"; exit 1; fi
    grep -qi 'vcruntime140' "$tmp/log" || { cat "$tmp/log"; exit 1; }
    cp /c/Windows/System32/vcruntime140*.dll "$tmp/app/"
    "$script" "$tmp/app"
    ;;
esac
echo "windows_runtime_check.sh ok"
