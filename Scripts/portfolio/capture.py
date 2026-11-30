#!/usr/bin/env python3
"""Captures every portfolio screen in light and dark with Reverreal's design review.

    caffeinate -du python3 -I Scripts/portfolio/capture.py <Reverreal.app> <seed> <output> [filter]

`<Reverreal.app>` is a Debug build. `<seed>` is the library from `generate.py`
(`.build/Portfolio/seed`). Each shot runs against a fresh copy of it inside the app's
container, so scenarios that create, edit or delete never change the seed or the
person's own library. The app captures its own windows (no Screen Recording access)
and quits. `filter` limits the run to shots whose path contains it.
"""
import os
import shutil
import subprocess
import sys
from pathlib import Path

CONTAINER_TMP = Path.home() / "Library/Containers/cl.maxavend.ImageStudio/Data/tmp"
LIBRARY = "ReverrealDesign-library"
CAPTURE = "ReverrealDesign-capture"
SIZE = os.environ.get("REVERREAL_WINDOW_SIZE", "1280x800")

MEDUSA = "Una medusa translúcida flotando en agua oscura, iluminada desde arriba. Fotografía submarina."
NEVADA = "Haz que esté nevando con más fuerza."
NEW_MEDUSA = f"new+title:Medusa+style:photo+format:portrait+edge:768+type:{MEDUSA}"
EDIT_ZORRO = f"open:2+editImage:0+type:{NEVADA}"

# Popovers and alerts capture as grey glass in light, so those shots are dark only.
# Sidebar order (newest first): 0 Taza para la tienda, 1 Faro al atardecer, 2 Zorro en la
# nieve, 3 Cerros de Valparaíso, 4 Estudio con plantas, 5 Brote de helecho, 6 Concha de
# nautilo (with a cancelled edit).
SHOTS = [
    # folder, file, scenario, options
    ("00-portada", "01-edicion-encadenada", "open:0", {}),
    ("00-portada", "02-galeria", "open:1+gallery", {}),

    ("01-primer-uso", "01-preparar-modelo", "launch", {"library": "empty", "setup": "needsModel"}),
    ("01-primer-uso", "02-descargando-modelo", "prepare", {"library": "empty", "setup": "downloading"}),
    ("01-primer-uso", "03-verificando-archivos", "prepare", {"library": "empty", "setup": "verifying"}),
    ("01-primer-uso", "04-primera-conversacion", "launch", {"library": "empty"}),

    ("02-crear", "01-describir-imagen", NEW_MEDUSA, {}),
    ("02-crear", "02-presets-de-generacion", NEW_MEDUSA + "+presets+wait:0.8", {"appearances": ["dark"]}),
    ("02-crear", "03-cargando-modelo", NEW_MEDUSA + "+send+wait:1.5", {"replay": "medusa", "stop": "loading"}),
    ("02-crear", "04-creando-imagen", NEW_MEDUSA + "+send+wait:4", {"replay": "medusa", "stop": "0.25"}),
    ("02-crear", "05-vista-previa-del-motor", NEW_MEDUSA + "+send+wait:5", {"replay": "medusa", "stop": "0.75"}),
    # A finished generation from the library, so its duration is the real one.
    ("02-crear", "06-imagen-terminada", "open:1", {}),

    ("03-editar", "01-editar-imagen", EDIT_ZORRO, {}),
    ("03-editar", "02-editando", EDIT_ZORRO + "+send+wait:5", {"replay": "zorro-nevada", "stop": "0.5"}),
    ("03-editar", "03-versiones", "open:0+turn:1+wait:1", {}),
    ("03-editar", "04-adjuntar-imagen", "new+attach:foto-taza.jpg+type:Usa esta taza en una escena de cocina con luz de tarde.", {}),

    ("04-ver-y-exportar", "01-vista-previa", "open:1+viewer:0+wait:1", {}),
    ("04-ver-y-exportar", "02-detalles-de-la-generacion", "open:1+details:0+wait:0.8", {"appearances": ["dark"]}),
    ("04-ver-y-exportar", "03-galeria", "open:3+gallery+wait:1", {}),

    ("05-historial", "01-buscar-conversaciones", "open:2+search:nieve", {}),
    ("05-historial", "02-sin-resultados", "open:0+search:acuarela", {}),
    ("05-historial", "03-renombrar", "open:3+rename:3", {"appearances": ["dark"]}),
    ("05-historial", "04-eliminar", "open:6+delete:6", {"appearances": ["dark"]}),
    ("05-historial", "05-generacion-cancelada", "open:6", {}),

    ("06-modelos", "01-modelos", "open:1+models+wait:1", {}),
    ("06-modelos", "02-buscar-en-hugging-face", "open:1+models+wait:1+hub+wait:3", {}),
    ("06-modelos", "03-comprobar-archivo", "open:1+models+wait:1+hub+wait:2+hubRecommendation:DreamShaper+wait:6", {}),

    ("07-ajustes", "01-ajustes", "open:1+settings+wait:2", {"window": "settings"}),
    ("07-ajustes", "02-generacion-y-almacenamiento", "open:1+settings+wait:2+settingsEnd+wait:1", {"window": "settings"}),
]


def prepare_library(seed: Path, kind: str) -> None:
    target = CONTAINER_TMP / LIBRARY
    shutil.rmtree(target, ignore_errors=True)
    if kind == "empty":
        target.mkdir(parents=True)
        # Generations replay from the seed even in an empty library.
        shutil.copytree(seed / "Replays", target / "Replays")
    else:
        shutil.copytree(seed, target)


def run(app: Path, seed: Path, scenario: str, appearance: str, options: dict, out: Path) -> bool:
    prepare_library(seed, options.get("library", "seed"))
    capture = CONTAINER_TMP / CAPTURE
    shutil.rmtree(capture, ignore_errors=True)
    arguments = [
        "-ReverrealDesignCapture", CAPTURE,
        "-ReverrealDesignLibrary", LIBRARY,
        "-ReverrealDesignScenario", scenario,
        "-ReverrealDesignAppearance", appearance,
        "-ReverrealDesignWindowSize", options.get("size", SIZE),
        "-ReverrealDesignComposite", "YES",
        "-ReverrealDesignForceActive", "YES",
        "-AppleShowScrollBars", "WhenScrolling",
    ]
    for key, flag in (("setup", "Setup"), ("replay", "Replay"), ("stop", "ReplayStop")):
        if key in options:
            arguments += [f"-ReverrealDesign{flag}", options[key]]
    subprocess.run(["open", "-g", "-n", "-W", str(app), "--args", *arguments], check=True, timeout=600)
    images = sorted(capture.glob("*.png"))
    wanted = [i for i in images if i.stem.endswith("-settings") == (options.get("window") == "settings")]
    if not wanted:
        print(f"  no capture for {out.name}: {[i.name for i in images]}", flush=True)
        return False
    out.parent.mkdir(parents=True, exist_ok=True)
    shutil.move(str(wanted[0]), out)
    return True


def main() -> None:
    app, seed, output = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
    only = sys.argv[4] if len(sys.argv) > 4 else ""
    for folder, name, scenario, options in SHOTS:
        if only and only not in f"{folder}/{name}":
            continue
        for appearance in options.get("appearances", ("light", "dark")):
            target = output / folder / f"{name}-{'claro' if appearance == 'light' else 'oscuro'}.png"
            ok = run(app, seed, scenario, appearance, options, target)
            print(f"{target.relative_to(output)}: {'ok' if ok else 'missing'}", flush=True)
    shutil.rmtree(CONTAINER_TMP / LIBRARY, ignore_errors=True)


if __name__ == "__main__":
    main()
