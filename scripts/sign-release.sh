#!/bin/sh
# Podepíše balíčky vydání: do složky zapíše SHA256SUMS a SHA256SUMS.sig.
# Aplikace nainstaluje aktualizaci jen s platným podpisem tohoto seznamu.
# Použití: scripts/sign-release.sh v1.0.9 dist [klíč.pem]
# Klíč je mimo repozitář (výchozí ~/.config/datovka-ng/release-signing-key.pem);
# stejný je v GitHub secrets jako RELEASE_SIGNING_KEY.
set -e
tag=$1
dir=$2
key=${3:-$HOME/.config/datovka-ng/release-signing-key.pem}
[ -n "$tag" ] && [ -d "$dir" ] && [ -f "$key" ] || {
  echo "Použití: $0 <značka> <složka s balíčky> [klíč.pem]" >&2
  exit 1
}
cd "$dir"
{
  echo "# Datovka NG $tag"
  for f in DatovkaNG-*; do
    shasum -a 256 "$f"
  done
} > SHA256SUMS
openssl dgst -sha256 -sign "$key" -out SHA256SUMS.sig SHA256SUMS
cat SHA256SUMS
