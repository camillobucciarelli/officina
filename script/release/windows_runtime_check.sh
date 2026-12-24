#!/bin/bash
# Si ferma se un .exe o una .dll nella cartella ha bisogno di una DLL del runtime Visual C++ (msvcp*, vcruntime*, concrt*,
# vcomp*, vccorlib*) che nella cartella non c'è: su un PC senza il Visual C++ Redistributable l'app non partirebbe. Il
# runner ha il runtime installato, quindi una build riuscita non lo dimostra.
# Uso: windows_runtime_check.sh <cartella>   (DUMPBIN sostituisce quello trovato con vswhere, per il test)
set -euo pipefail
cartella=${1:?uso: windows_runtime_check.sh <cartella>}

if [ -z "${DUMPBIN:-}" ]; then
  # Percorso fisso di vswhere con ogni Visual Studio; stampa un percorso Windows, da convertire per il glob.
  vs=$("C:/Program Files (x86)/Microsoft Visual Studio/Installer/vswhere.exe" -latest -products '*' \
    -property installationPath | tr -d '\r')
  vs=$(cygpath -u "$vs")
  trovati=("$vs"/VC/Tools/MSVC/*/bin/Hostx64/x64/dumpbin.exe)
  DUMPBIN=${trovati[${#trovati[@]} - 1]}
fi

manca=0
controllati=0
runtime=0
for file in "$cartella"/*.exe "$cartella"/*.dll; do
  [ -e "$file" ] || continue
  # dumpbin scrive ogni dipendenza da sola in una riga rientrata; un suo errore ferma il controllo (pipefail). Opzioni
  # con «-» e non «/»: Git Bash trasformerebbe /nologo in un percorso.
  dipendenze=$("$DUMPBIN" -nologo -dependents "$file" | tr -d '\r' | sed -n 's/^ *\([^ ]*\.[dD][lL][lL]\)$/\1/p')
  controllati=$((controllati + 1))
  for dll in $dipendenze; do
    case "$(tr '[:upper:]' '[:lower:]' <<< "$dll")" in
      msvcp* | vcruntime* | concrt* | vcomp* | vccorlib*)
        runtime=$((runtime + 1))
        [ -e "$cartella/$dll" ] || { echo "::error::${file##*/} ha bisogno di $dll, che non è nel pacchetto." >&2; manca=1; }
        ;;
    esac
  done
done
[ "$controllati" -gt 0 ] || { echo "::error::Nessun .exe o .dll in $cartella." >&2; exit 1; }
# L'app usa il runtime come DLL: se non se ne trova nessuna è l'output di dumpbin che non è stato letto.
[ "$runtime" -gt 0 ] || { echo "::error::Nessuna dipendenza dal runtime Visual C++: output di dumpbin non letto." >&2; exit 1; }
[ "$manca" = 0 ] || exit 1
echo "Runtime Visual C++ nel pacchetto: $runtime dipendenze in $controllati file."
