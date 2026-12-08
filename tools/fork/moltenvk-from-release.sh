#!/usr/bin/env bash
# MoltenVK in the nightly is the libMoltenVK.dylib the Madeira devs shipped in the official v0.2.0 IPA, with its licence
# texts: the author's build-runtime-component.sh runs ~/madeira-shims/moltenvk-from-release.sh for it. Same steps here,
# for a Mac runner (shasum instead of sha256sum, the cache in RUNNER_TEMP, the repository from this script's place).
set -euo pipefail
R="${ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
C="${RUNNER_TEMP:-/tmp}/madeira-cache"; mkdir -p "$C"
IPA="$C/Madeira-0.2.0.ipa"
if [ ! -f "$IPA" ]; then
  curl -fL --retry 3 -o "$IPA.part" https://github.com/willfaust/Madeira/releases/download/v0.2.0/Madeira-0.2.0.ipa
  curl -fsL https://github.com/willfaust/Madeira/releases/download/v0.2.0/Madeira-0.2.0.ipa.sha256 -o "$IPA.sha256"
  want=$(cut -d' ' -f1 "$IPA.sha256"); got=$(shasum -a 256 "$IPA.part" | cut -d' ' -f1)
  [ "$want" = "$got" ] || { echo "checksum mismatch: $got != $want" >&2; exit 1; }
  mv "$IPA.part" "$IPA"
fi
X="$C/official-0.2.0"; rm -rf "$X"; mkdir -p "$X"
unzip -q "$IPA" 'Payload/Madeira.app/gl/*' 'Payload/Madeira.app/licenses/*' -d "$X"
A="$X/Payload/Madeira.app"
mkdir -p "$R/app/Madeira/gl" "$R/app/Madeira/licenses"
cp "$A/gl/libMoltenVK.dylib" "$R/app/Madeira/gl/"
[ -f "$A/gl/libMoltenVK.version" ] && cp "$A/gl/libMoltenVK.version" "$R/app/Madeira/gl/"
cp "$A/licenses/MoltenVK-Apache-2.0.txt" "$R/app/Madeira/licenses/"
# The 0.2.0 IPA predates these three licence copies; take them from the projects themselves.
get() { curl -fsSL --retry 3 "$1" -o "$R/app/Madeira/licenses/$2"; }
get https://raw.githubusercontent.com/KhronosGroup/SPIRV-Cross/main/LICENSE SPIRV-Cross-Apache-2.0.txt
get https://raw.githubusercontent.com/KhronosGroup/SPIRV-Tools/main/LICENSE SPIRV-Tools-Apache-2.0.txt
get https://raw.githubusercontent.com/USCiLab/cereal/master/LICENSE cereal-BSD-3-Clause.txt
ls -l "$R/app/Madeira/gl/"
