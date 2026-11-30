#!/usr/bin/env python3
"""Turns the captures into a portfolio folder: one folder per flow, a README and a gallery.

    python3 -I Scripts/portfolio/organize.py <captures> <portfolio folder>
"""
import html
import shutil
import sys
from pathlib import Path

FLOWS = {
    "00-portada": ("Portada", "Vistas principales para abrir el caso."),
    "01-primer-uso": ("Primer uso", "Preparar el modelo local desde el chat: descarga, verificación y la primera conversación."),
    "02-crear": ("Crear", "De la descripción a la imagen: presets, carga del modelo, vista previa del motor y resultado."),
    "03-editar": ("Editar", "Editar un resultado o una imagen propia con instrucciones, y las versiones encadenadas."),
    "04-ver-y-exportar": ("Ver y exportar", "Vista previa a tamaño completo, parámetros de cada generación y galería."),
    "05-historial": ("Historial", "Buscar, renombrar y eliminar conversaciones, y recuperar una solicitud cancelada."),
    "06-modelos": ("Modelos", "Gestor de modelos locales y buscador de Hugging Face con recomendaciones para el Mac."),
    "07-ajustes": ("Ajustes", "Motor local, modelos, generación y almacenamiento."),
}

SCREENS = {
    "00-portada/01-edicion-encadenada": "Una taza creada desde texto y editada dos veces en la misma conversación.",
    "00-portada/02-galeria": "Galería con todas las imágenes de la biblioteca.",
    "01-primer-uso/01-preparar-modelo": "Primera conversación: Reverreal ofrece descargar FLUX.3 Klein (6,35 GB) y explica qué esperar en este Mac.",
    "01-primer-uso/02-descargando-modelo": "Descarga del modelo con su progreso, dentro del chat.",
    "01-primer-uso/03-verificando-archivos": "Verificación SHA-256 de los archivos descargados.",
    "01-primer-uso/04-primera-conversacion": "Modelo listo: la conversación vacía invita a describir una imagen.",
    "02-crear/01-describir-imagen": "Una descripción escrita en el editor, lista para enviar con ⌘↩.",
    "02-crear/02-presets-de-generacion": "Presets de generación: calidad, lado mayor, proporción, modelo y la salida resultante.",
    "02-crear/03-cargando-modelo": "La solicitud enviada mientras el motor carga el modelo.",
    "02-crear/04-creando-imagen": "Muestreo en curso: partículas con el color de la vista previa de baja resolución del motor Metal.",
    "02-crear/05-vista-previa-del-motor": "Avanzado el muestreo, la imagen empieza a reconocerse.",
    "02-crear/06-imagen-terminada": "Una imagen terminada, con su tiempo real de generación y las acciones Editar imagen, Exportar y Detalles.",
    "03-editar/01-editar-imagen": "Editar imagen: el resultado queda como referencia y el editor pide qué cambiar.",
    "03-editar/02-editando": "Edición en curso a partir de la referencia.",
    "03-editar/03-versiones": "Cada edición muestra la imagen de la que partió.",
    "03-editar/04-adjuntar-imagen": "Una imagen propia adjuntada como referencia, antes de enviarla.",
    "04-ver-y-exportar/01-vista-previa": "Vista previa a tamaño completo, con exportación a PNG o JPEG.",
    "04-ver-y-exportar/02-detalles-de-la-generacion": "Detalles: la descripción enviada al modelo, tamaño, pasos, semilla y tiempos reales.",
    "04-ver-y-exportar/03-galeria": "Galería con todas las imágenes de la biblioteca.",
    "05-historial/01-buscar-conversaciones": "Búsqueda en la barra lateral.",
    "05-historial/02-sin-resultados": "Búsqueda sin resultados.",
    "05-historial/03-renombrar": "Renombrar una conversación.",
    "05-historial/04-eliminar": "Confirmación antes de eliminar una conversación y sus imágenes.",
    "05-historial/05-generacion-cancelada": "Una edición cancelada, con Recuperar solicitud para volver a intentarla.",
    "06-modelos/01-modelos": "Modelos: Equilibrado instalado y en uso, Ligero disponible con lo que falta por descargar.",
    "06-modelos/02-buscar-en-hugging-face": "Buscador de Hugging Face con recomendaciones según la memoria, el chip y el disco del Mac.",
    "06-modelos/03-comprobar-archivo": "Antes de descargar, Reverreal lee la cabecera del archivo y estima memoria y espacio.",
    "07-ajustes/01-ajustes": "Ajustes: memoria del Mac y modelos compatibles.",
    "07-ajustes/02-generacion-y-almacenamiento": "Ajustes: calidad, tamaño y proporción por defecto, y espacio de la biblioteca.",
}

README = """# Reverreal — capturas para portafolio

Capturas de Reverreal, app nativa de macOS para crear y editar imágenes conversando, con
FLUX.3 Klein ejecutado con Metal en el propio Mac.

## Contenido

- **Resolución:** Retina 2×. La ventana principal mide 2560 × 1600 px (1280 × 800 pt).
  Ajustes conserva su tamaño nativo.
- **Apariencia:** cada pantalla en claro (`-claro.png`) y oscuro (`-oscuro.png`).
- **Formato:** PNG con esquinas transparentes, listo para montar sobre cualquier fondo o
  mockup.
- `index.html` abre una galería con todas las capturas.

## Datos de ejemplo

Todas las imágenes salieron del motor de Reverreal en este Mac (MacBook Air M5 de 16 GB):
el mismo helper de stable-diffusion.cpp y los mismos pesos FLUX.3 Klein Q4_K, a 768 px
y 16 pasos. Las ediciones parten del resultado anterior, como cuando se pulsa **Editar
imagen**. Duraciones y tiempos de carga y muestreo de los Detalles son los medidos en
cada generación.

Las pantallas de generación en curso reproducen una generación real: sus vistas previas
de baja resolución, paso a paso, y su resultado. La biblioteca de ejemplo y la descarga
del modelo están aisladas de la biblioteca real.

## Flujos y pantallas
"""


def main() -> None:
    captures, portfolio = Path(sys.argv[1]), Path(sys.argv[2])
    if portfolio.exists():
        shutil.rmtree(portfolio)
    portfolio.mkdir(parents=True)
    readme = [README]
    gallery = []
    for folder, (title, summary) in FLOWS.items():
        images = sorted((captures / folder).glob("*.png"))
        if not images:
            continue
        destination = portfolio / folder
        destination.mkdir()
        readme.append(f"\n### {folder} · {title}\n\n{summary}\n")
        gallery.append(f"<h2>{html.escape(title)}</h2><p>{html.escape(summary)}</p>")
        screens = sorted({image.name.rsplit("-", 1)[0] for image in images})
        for screen in screens:
            description = SCREENS.get(f"{folder}/{screen}", "")
            readme.append(f"- `{screen}` — {description}")
            gallery.append(f"<h3>{html.escape(screen)}</h3><p>{html.escape(description)}</p><div class=row>")
            for image in images:
                if image.name.rsplit("-", 1)[0] == screen:
                    shutil.copy2(image, destination / image.name)
                    path = f"{folder}/{image.name}"
                    gallery.append(f'<a href="{html.escape(path)}"><img loading=lazy src="{html.escape(path)}" '
                                   f'alt="{html.escape(description)}"></a>')
            gallery.append("</div>")
    (portfolio / "README.md").write_text("\n".join(readme) + "\n")
    (portfolio / "index.html").write_text(
        "<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width,initial-scale=1'>"
        "<title>Reverreal — portafolio</title><style>"
        ":root{color-scheme:light dark}body{font:15px -apple-system,system-ui;margin:32px auto;max-width:1400px;padding:0 16px}"
        "h2{margin-top:48px}h3{margin:24px 0 4px;font-weight:600}p{margin:0 0 12px;color:GrayText}"
        ".row{display:grid;grid-template-columns:repeat(auto-fit,minmax(320px,1fr));gap:16px}"
        "img{width:100%;height:auto;filter:drop-shadow(0 8px 24px rgb(0 0 0/.25))}</style>"
        "<h1>Reverreal — capturas para portafolio</h1>" + "".join(gallery)
    )
    count = len(list(portfolio.glob("*/*.png")))
    print(f"{count} capturas en {portfolio}")


if __name__ == "__main__":
    main()
