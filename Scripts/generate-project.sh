#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
xcodegen generate
swiftpm_data=ImageStudio.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
mkdir -p "$swiftpm_data"
cp Config/Package.resolved "$swiftpm_data/Package.resolved"
