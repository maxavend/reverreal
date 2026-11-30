#!/bin/sh
set -eu
runtime="$SRCROOT/.build/StableDiffusion/532d2c1"
helper="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Helpers"
notices="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/StableDiffusionNotices"
if [ ! -x "$runtime/sd-cli" ]; then
  echo 'error: Run ./Scripts/prepare-runtime.sh to prepare the pinned Metal runtime.'
  exit 1
fi
mkdir -p "$helper" "$notices"
cp "$runtime/sd-cli" "$runtime/libstable-diffusion.dylib" "$helper/"
cp "$runtime/ggml.txt" "$runtime/stable-diffusion.cpp.txt" "$notices/"
identity=${EXPANDED_CODE_SIGN_IDENTITY:--}
codesign --force --sign "$identity" "$helper/libstable-diffusion.dylib"
codesign --force --sign "$identity" --entitlements "$SRCROOT/Config/InferenceHelper.entitlements" "$helper/sd-cli"
