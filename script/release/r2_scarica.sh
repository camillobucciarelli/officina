#!/bin/bash
# Da includere con `.`: la funzione `scarica`, usata da pubblica.sh e pubblica_sito.sh. Chi la include definisce `errore`
# e ha le variabili R2_* (R2_ENDPOINT sostituisce l'indirizzo di R2, per i test).

# Scarica un oggetto dall'API S3 di R2, non dal dominio pubblico che ha una cache. Esce con 1 se non esiste (404);
# ogni altra risposta ferma tutto: uno stato ignoto non vuol dire "mai pubblicato".
# Credenziali su stdin come in r2_upload.sh; lo sha256 è quello del corpo vuoto.
scarica() { # <chiave> <file> [--head: solo se esiste, senza il corpo]
  local stato
  stato=$(printf 'user = "%s:%s"\n' "$R2_ACCESS_KEY_ID" "$R2_SECRET_ACCESS_KEY" |
    curl --config - --silent --show-error --output "$2" --write-out '%{http_code}' \
      --retry 3 --max-time 600 ${3:+"$3"} \
      --aws-sigv4 'aws:amz:auto:s3' \
      -H 'x-amz-content-sha256: e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855' \
      "${R2_ENDPOINT:-https://$R2_ACCOUNT_ID.r2.cloudflarestorage.com}/$R2_BUCKET/$1") || errore "Impossibile leggere $1 da R2."
  case "$stato" in
    200) return 0 ;;
    404) return 1 ;;
    *) errore "Impossibile leggere $1 da R2 (HTTP $stato)." ;;
  esac
}
