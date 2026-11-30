# Portfolio captures

Builds a sample library with Reverreal's real engine and captures the app's main flows
in light and dark, at Retina resolution, for a UX/UI portfolio. Nothing here touches the
person's own library or preferences.

## The sample library

`generate.py` runs the same stable-diffusion.cpp helper (`.build/StableDiffusion`, from
`prepare-runtime.sh`) with the FLUX.3 Klein Q4_K weights already installed in Reverreal's
container, using the arguments `StableDiffusionEngine` passes: 768 px edge, 16 steps,
prompt preparation by style, 64 px sampling canvas cropped to the exact size, and the
low-resolution previews written every two steps. Edits pass the previous result as the
reference. It writes `.build/Portfolio/seed` in the app's own `Library.json` format, with
each turn's real duration and timings. It is resumable; a full run takes about 40 minutes
on an M5 with 16 GB.

Two generations (`medusa`, `zorro-nevada`) stay out of the library: the design review
replays their previews and result to show a generation in progress.

```bash
caffeinate -i python3 -I Scripts/portfolio/generate.py
```

## Capturing

`capture.py` launches the Debug build once per screen and appearance through the design
review (`ImageStudio/App/DesignReview.swift`). Each shot gets a fresh copy of the seed in
the app container's temporary folder, an isolated preferences suite, the real model
inventory (read only) and a replaying engine. The app draws its windows as active without
taking focus, captures its own windows with their sheets and popovers (no Screen Recording
access) and quits.

```bash
./Scripts/generate-project.sh
xcodebuild -project ImageStudio.xcodeproj -scheme ImageStudio -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/DerivedData \
  -clonedSourcePackagesDirPath .build/packages -onlyUsePackageVersionsFromResolvedFile build
caffeinate -du python3 -I Scripts/portfolio/capture.py \
  .build/DerivedData/Build/Products/Debug/Reverreal.app .build/Portfolio/seed .build/Portfolio/captures
python3 -I Scripts/portfolio/organize.py .build/Portfolio/captures Portafolio/capturas
```

Run under `caffeinate -du`: WindowServer stops compositing Liquid Glass while the display
sleeps. Popovers and alerts capture as grey glass in light, so those shots are dark only.
A filter as the fourth argument (`02-crear`, `06-modelos/03`) recaptures a subset.
