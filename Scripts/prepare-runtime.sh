#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
runtime=.build/StableDiffusion/532d2c1
archive="$runtime/renderer.zip"
release=https://github.com/leejet/stable-diffusion.cpp/releases/download/master-1106-532d2c1/sd-master-532d2c1-bin-Darwin-macOS-26.7.2-arm64.zip
digest=8146d6ffc75f8ff8f64b62a80fffee8fb714ab65e368e202084135fa07cc6f36
mkdir -p "$runtime"
if [ ! -f "$archive" ]; then
  curl -fL --retry 2 --continue-at - "$release" -o "$archive.partial"
  printf '%s  %s\n' "$digest" "$archive.partial" | shasum -a 256 -c -
  mv "$archive.partial" "$archive"
fi
printf '%s  %s\n' "$digest" "$archive" | shasum -a 256 -c -
unzip -oq "$archive" sd-cli libstable-diffusion.dylib ggml.txt stable-diffusion.cpp.txt -d "$runtime"
