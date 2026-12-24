#!/bin/bash
# Controlla la versione scritta nell'eseguibile Windows. Le quattro parti di FILEVERSION sono a 16 bit e il numero di
# build può superarle: Flutter passa N intero a Runner.rc e il compilatore di risorse ne tiene i 16 bit bassi, cioè
# N mod 65536, la regola di officina. Questo controllo ferma la release se un giorno non fosse più così.
# Il testo `FileVersion`, che Windows mostra nelle proprietà, resta X.Y.Z+N.
# Uso, su Windows: VERSION=X.Y.Z BUILD=N windows_version_check.sh <file.exe>
set -euo pipefail
exe=${1:?uso: windows_version_check.sh <file.exe>}
: "${VERSION:?}" "${BUILD:?}"
[ -f "$exe" ] || { echo "::error::$exe non esiste." >&2; exit 1; }

attesa="$VERSION.$((BUILD % 65536)) $VERSION+$BUILD"
# Il percorso passa dall'ambiente, non dentro il comando.
trovata=$(EXE=$(cygpath -w "$exe") powershell.exe -NoProfile -Command '
  $v = (Get-Item -LiteralPath $env:EXE).VersionInfo
  "{0}.{1}.{2}.{3} {4}" -f $v.FileMajorPart, $v.FileMinorPart, $v.FileBuildPart, $v.FilePrivatePart, $v.FileVersion' |
  tr -d '\r')
[ "$trovata" = "$attesa" ] ||
  { echo "::error::FILEVERSION di ${exe##*/} è «${trovata}», attesa «${attesa}»." >&2; exit 1; }
echo "FILEVERSION di ${exe##*/}: $trovata"
