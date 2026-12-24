#!/bin/bash
# Cerca segreti con gitleaks in ogni commit da <base> escluso a <head>, nel repo della cartella corrente, con i suoi
# .gitleaks.toml e .gitleaksignore. Serve la storia completa (`fetch-depth: 0`).
# Senza base (vuota, zeri o non più nel repo: primo push, force-push, avvio manuale) controlla tutta la storia di <head>.
# Uso: gitleaks.sh <base> <head>
set -euo pipefail

VERSION=8.30.1
case "$(uname -s)-$(uname -m)" in # SHA-256 da gitleaks_8.30.1_checksums.txt
  Linux-x86_64) file=linux_x64 sha256=551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb ;;
  Darwin-arm64) file=darwin_arm64 sha256=b40ab0ae55c505963e365f271a8d3846efbc170aa17f2607f13df610a9aeb6a5 ;;
  *) echo "::error::Nessun gitleaks per $(uname -sm)." >&2; exit 1 ;;
esac

# Con un intervallo sbagliato gitleaks controlla zero commit ed esce con 0: base e head si verificano qui.
if [ "$(git rev-parse --is-shallow-repository)" != false ]; then
  echo "::error::Storia incompleta: serve fetch-depth: 0." >&2
  exit 1
fi
head=$(git rev-parse --verify --end-of-options "${2:?manca head}^{commit}")
if base=$(git rev-parse --verify --quiet --end-of-options "${1-}^{commit}"); then
  range="$base..$head"
else
  range=$head
  echo "Base assente: controllo tutta la storia."
fi
echo "Commit da controllare: $(git rev-list --count "$range") ($range)"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 -o "$tmp/gitleaks.tar.gz" \
  "https://github.com/gitleaks/gitleaks/releases/download/v$VERSION/gitleaks_${VERSION}_$file.tar.gz"
echo "$sha256  $tmp/gitleaks.tar.gz" | shasum -a 256 -c -
tar xzf "$tmp/gitleaks.tar.gz" -C "$tmp" gitleaks
# --remerge-diff: di un merge mostra solo ciò che è stato scritto a mano; senza, `git log` non mostra nulla.
"$tmp/gitleaks" git --no-banner --redact --verbose --log-opts="--remerge-diff $range" .
