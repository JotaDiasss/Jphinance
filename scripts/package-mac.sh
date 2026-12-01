#!/bin/bash
set -euo pipefail
umask 077

if [[ $# != 3 ]]; then
    echo 'Uso: scripts/package-mac.sh <versão> <build> <arquivo.zip>' >&2
    exit 2
fi
version="$1"
build="$2"
output="$3"
root="$(cd "$(dirname "$0")/.." && pwd -P)"
case "$output" in
    /*) ;;
    *) output="$PWD/$output" ;;
esac
: "${JPHINANCE_SUPABASE_URL:?Informe a URL do projeto}"
: "${JPHINANCE_SUPABASE_PUBLISHABLE_KEY:?Informe a chave publicável}"
if [[ ! "$JPHINANCE_SUPABASE_URL" =~ ^https://[a-zA-Z0-9.-]+/?$ ||
      ! "$JPHINANCE_SUPABASE_PUBLISHABLE_KEY" =~ ^sb_publishable_[A-Za-z0-9_-]+$ ]]; then
    echo 'Use o endereço HTTPS do projeto e uma chave publicável.' >&2
    exit 2
fi
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! "$build" =~ ^[0-9]+$ || -e "$output" ]]; then
    echo 'Confira a versão, o número de build e o caminho de saída.' >&2
    exit 2
fi

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto -x -k "$root/dist/Jphinance-Mac-1.1.2.zip" "$stage"
bundle="$stage/Jphinance.app/Contents"
cp "$root"/Sources/*.swift "$bundle/Resources/Sources/"
cp "$root/assets/Jphinance-white.icns" "$bundle/Resources/Jphinance.icns"
cp "$root/assets/Jphinance-transparent.png" "$bundle/Resources/JPCoin.png"
for info in "$bundle/Info.plist" "$bundle/Resources/NativeInfo.plist"; do
    plutil -replace CFBundleShortVersionString -string "$version" "$info"
    plutil -replace CFBundleVersion -string "$build" "$info"
done
plutil -insert JphinanceSupabaseURL -string "$JPHINANCE_SUPABASE_URL" "$bundle/Resources/NativeInfo.plist"
plutil -insert JphinanceSupabasePublishableKey -string "$JPHINANCE_SUPABASE_PUBLISHABLE_KEY" "$bundle/Resources/NativeInfo.plist"
ditto -c -k --norsrc --noextattr --keepParent "$stage/Jphinance.app" "$output"
unzip -tq "$output"
