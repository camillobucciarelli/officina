#!/bin/bash
# Apre in un job con i segreti il tar preparato dal job di build. Là ha girato il codice dell'app, quindi nomi e contenuto
# si ricontrollano qui: il tar deve contenere una sola cartella, <voce>, e nessun collegamento che ne esca.
# Stampa il percorso della voce estratta.
# Uso: ricevi.sh <file.tar.gz> <cartella da creare> <voce>
#      ricevi.sh --url <base>   controlla soltanto la base degli URL
set -euo pipefail

errore() {
  echo "::error::$1" >&2
  exit 1
}

# In bash `$` è la fine della stringa, non della riga: un valore con un a capo non passa.
if [ "${1:-}" = --url ]; then
  [[ ${2:-} =~ ^https://[A-Za-z0-9][A-Za-z0-9./_-]*$ ]] || errore "La base degli URL ricevuta dalla build non è valida."
  exit
fi
tar=${1:?uso: ricevi.sh <file.tar.gz> <cartella da creare> <voce>}
cartella=${2:?uso: ricevi.sh <file.tar.gz> <cartella da creare> <voce>}
voce=${3:-}
[[ $voce =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || errore "Il nome ricevuto dalla build non è valido."

mkdir "$cartella" || errore "$cartella esiste già."
# Senza -P tar rifiuta da solo i percorsi assoluti, quelli con `..` e le scritture attraverso un collegamento.
tar -xzf "$tar" -C "$cartella" || errore "$(basename "$tar") non si apre."
[ "$(ls -A "$cartella")" = "$voce" ] || errore "$(basename "$tar") deve contenere solo $voce."
[ -d "$cartella/$voce" ] && [ ! -L "$cartella/$voce" ] || errore "$voce non è una cartella."
# I framework usano solo collegamenti relativi verso il basso.
while IFS= read -r -d '' link; do
  destinazione=$(readlink "$link")
  case "/$destinazione/" in //* | */../*) errore "Un collegamento in $voce porta fuori: ${link#"$cartella"/}" ;; esac
done < <(find "$cartella/$voce" -type l -print0)
printf '%s\n' "$cartella/$voce"
