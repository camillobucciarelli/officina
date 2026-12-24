#!/bin/bash
# Prova gitleaks.sh, con il gitleaks vero, su un repo temporaneo. Uso: script/gate/gitleaks_test.sh
set -euo pipefail
script=$(cd "$(dirname "$0")" && pwd)/gitleaks.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_{AUTHOR,COMMITTER}_NAME=prova GIT_{AUTHOR,COMMITTER}_EMAIL=prova@example.com

# Un finto token GitHub, composto qui: scritto intero farebbe scattare gli scanner su questo repo.
prefisso=gh
segreto="${prefisso}p_$(printf officina | shasum | cut -c1-36)"

commit() { # <testo>: aggiunge una riga a file.txt
  echo "$1" >> file.txt
  git add file.txt
  git commit -qm commit
}
prova() { # <trova|pulito|errore> <descrizione> <base> <head>
  local out rc=0 esito=errore
  out=$("$script" "$3" "$4" 2>&1) || rc=$?
  if [ "$rc" -eq 0 ] && [[ $out == *'no leaks found'* ]]; then esito=pulito; fi
  if [ "$rc" -ne 0 ] && [[ $out == *'leaks found: '* ]]; then esito=trova; fi
  [ "$esito" = "$1" ] || { echo "$2: atteso $1, ottenuto $esito (exit $rc)"; echo "${out//$segreto/SEGRETO}"; exit 1; }
  [[ $out != *"$segreto"* ]] || { echo "$2: segreto in chiaro nel log"; exit 1; }
}

git init -q -b main "$tmp/repo"
cd "$tmp/repo"
commit base
base=$(git rev-parse HEAD)
git switch -qc pr
for i in {1..34}; do commit "riga $i"; done
pulito=$(git rev-parse HEAD)
prova pulito '34 commit puliti' "$base" HEAD

commit "token=$segreto"
trovato=$(git rev-parse HEAD)
commit fine
prova trova 'segreto nel commit 35 di 36' "$base" HEAD
prova pulito 'segreto già nella base' "$trovato" HEAD
for assente in '' 0000000000000000000000000000000000000000 1111111111111111111111111111111111111111; do
  prova trova "base assente «${assente}»" "$assente" HEAD
done
prova errore 'head inesistente' "$base" 1111111111111111111111111111111111111111

echo "$trovato:file.txt:github-pat:36" > .gitleaksignore
prova pulito '.gitleaksignore del repo' "$base" HEAD
rm .gitleaksignore

# Un ramo unito nella PR: il segreto sta in un suo commit, o solo nel merge.
git switch -qc ramo "$pulito"
commit "token=$segreto"
git switch -qC pr "$pulito"
git merge -q --no-ff -m merge ramo
prova trova 'segreto in un ramo unito' "$base" HEAD
git switch -qC pr "$pulito"
commit nostro
git switch -qC ramo "$pulito"
commit loro
git switch -q pr
if git merge -q ramo > /dev/null 2>&1; then echo "il merge doveva andare in conflitto"; exit 1; fi
echo "token=$segreto" > file.txt
git commit -qam merge
prova trova 'segreto nella risoluzione del conflitto' "$base" HEAD

git clone -q --depth 1 "file://$tmp/repo" "$tmp/shallow"
cd "$tmp/shallow"
prova errore 'storia incompleta' "$base" HEAD
echo "gitleaks.sh ok"
