#!/bin/bash
# Prova windows_version_check.sh su DLL di sole risorse, fatte con rc.exe e link.exe veri e la stessa forma di Runner.rc.
# Fuori da Windows non c'è nulla da provare. Uso, in Git Bash: script/release/windows_version_check_test.sh
set -euo pipefail
case "$(uname -s)" in
  MINGW* | MSYS*) ;;
  *) echo "windows_version_check.sh: saltato, serve Windows"; exit 0 ;;
esac
script=$(cd "$(dirname "$0")" && pwd)/windows_version_check.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"

vs=$(cygpath -u "$("C:/Program Files (x86)/Microsoft Visual Studio/Installer/vswhere.exe" -latest -products '*' \
  -property installationPath | tr -d '\r')")
link=("$vs"/VC/Tools/MSVC/*/bin/Hostx64/x64/link.exe)
rc=("/c/Program Files (x86)/Windows Kits/10/bin"/10.*/x64/rc.exe)
cat > versione.rc <<'RC'
1 VERSIONINFO
FILEVERSION PARTI
BEGIN
  BLOCK "StringFileInfo"
  BEGIN
    BLOCK "040904e4"
    BEGIN
      VALUE "FileVersion", TESTO "\0"
    END
  END
  BLOCK "VarFileInfo"
  BEGIN
    VALUE "Translation", 0x409, 1252
  END
END
RC
crea() { # <N>: 1.7.1+N in prova.dll
  printf '#define PARTI 1,7,1,%s\n#define TESTO "1.7.1+%s"\n#include "versione.rc"\n' "$1" "$1" > prova.rc
  "${rc[${#rc[@]} - 1]}" -nologo -fo prova.res prova.rc
  "${link[${#link[@]} - 1]}" -nologo -dll -noentry -machine:x64 -out:prova.dll prova.res
}
for n in 23 65535 65536 1007001; do
  crea "$n"
  VERSION=1.7.1 BUILD=$n "$script" prova.dll
done
# prova.dll è ancora la 1007001.
for altra in "1.7.2 1007001" "1.7.1 23961"; do
  if VERSION=${altra% *} BUILD=${altra#* } "$script" prova.dll > log 2>&1; then
    echo "FALLITO: 1.7.1+1007001 accettata come $altra"
    exit 1
  fi
  grep -qF 'attesa' log || { cat log; exit 1; }
done
echo "windows_version_check.sh ok"
