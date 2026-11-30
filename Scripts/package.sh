#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
./Scripts/prepare-runtime.sh
./Scripts/generate-project.sh
xcodebuild -project ImageStudio.xcodeproj -scheme ImageStudio -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/ReleaseData \
  -clonedSourcePackagesDirPath .build/packages -onlyUsePackageVersionsFromResolvedFile -jobs 4 build

dist=.build/Distribution
mkdir -p "$dist"
stage=$(mktemp -d "$dist/.package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/contents"
app="$stage/contents/Reverreal.app"
ditto .build/ReleaseData/Build/Products/Release/Reverreal.app "$app"
codesign --verify --deep --strict "$app"

# Keep the dependency notices alongside the signed app in the public download.
notices="$stage/contents/Licencias.txt"
for package in .build/packages/checkouts/*; do
  for file in "$package"/LICENSE* "$package"/NOTICE*; do
    if [ -f "$file" ]; then
      printf '\n%s / %s\n\n' "$(basename "$package")" "$(basename "$file")" >> "$notices"
      cat "$file" >> "$notices"
    fi
  done
done
name=Reverreal-macOS-arm64.zip
ditto -c -k --sequesterRsrc "$stage/contents" "$stage/$name"
unzip -tq "$stage/$name"
(cd "$stage" && shasum -a 256 "$name" > "$name.sha256")
mv "$stage/$name" "$stage/$name.sha256" "$dist/"
