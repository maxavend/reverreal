# Reverreal — capturas para portafolio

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


### 00-portada · Portada

Vistas principales para abrir el caso.

- `01-edicion-encadenada` — Una taza creada desde texto y editada dos veces en la misma conversación.
- `02-galeria` — Galería con todas las imágenes de la biblioteca.

### 01-primer-uso · Primer uso

Preparar el modelo local desde el chat: descarga, verificación y la primera conversación.

- `01-preparar-modelo` — Primera conversación: Reverreal ofrece descargar FLUX.3 Klein (6,35 GB) y explica qué esperar en este Mac.
- `02-descargando-modelo` — Descarga del modelo con su progreso, dentro del chat.
- `03-verificando-archivos` — Verificación SHA-256 de los archivos descargados.
- `04-primera-conversacion` — Modelo listo: la conversación vacía invita a describir una imagen.

### 02-crear · Crear

De la descripción a la imagen: presets, carga del modelo, vista previa del motor y resultado.

- `01-describir-imagen` — Una descripción escrita en el editor, lista para enviar con ⌘↩.
- `02-presets-de-generacion` — Presets de generación: calidad, lado mayor, proporción, modelo y la salida resultante.
- `03-cargando-modelo` — La solicitud enviada mientras el motor carga el modelo.
- `04-creando-imagen` — Muestreo en curso: partículas con el color de la vista previa de baja resolución del motor Metal.
- `05-vista-previa-del-motor` — Avanzado el muestreo, la imagen empieza a reconocerse.
- `06-imagen-terminada` — Una imagen terminada, con su tiempo real de generación y las acciones Editar imagen, Exportar y Detalles.

### 03-editar · Editar

Editar un resultado o una imagen propia con instrucciones, y las versiones encadenadas.

- `01-editar-imagen` — Editar imagen: el resultado queda como referencia y el editor pide qué cambiar.
- `02-editando` — Edición en curso a partir de la referencia.
- `03-versiones` — Cada edición muestra la imagen de la que partió.
- `04-adjuntar-imagen` — Una imagen propia adjuntada como referencia, antes de enviarla.

### 04-ver-y-exportar · Ver y exportar

Vista previa a tamaño completo, parámetros de cada generación y galería.

- `01-vista-previa` — Vista previa a tamaño completo, con exportación a PNG o JPEG.
- `02-detalles-de-la-generacion` — Detalles: la descripción enviada al modelo, tamaño, pasos, semilla y tiempos reales.
- `03-galeria` — Galería con todas las imágenes de la biblioteca.

### 05-historial · Historial

Buscar, renombrar y eliminar conversaciones, y recuperar una solicitud cancelada.

- `01-buscar-conversaciones` — Búsqueda en la barra lateral.
- `02-sin-resultados` — Búsqueda sin resultados.
- `03-renombrar` — Renombrar una conversación.
- `04-eliminar` — Confirmación antes de eliminar una conversación y sus imágenes.
- `05-generacion-cancelada` — Una edición cancelada, con Recuperar solicitud para volver a intentarla.

### 06-modelos · Modelos

Gestor de modelos locales y buscador de Hugging Face con recomendaciones para el Mac.

- `01-modelos` — Modelos: Equilibrado instalado y en uso, Ligero disponible con lo que falta por descargar.
- `02-buscar-en-hugging-face` — Buscador de Hugging Face con recomendaciones según la memoria, el chip y el disco del Mac.
- `03-comprobar-archivo` — Antes de descargar, Reverreal lee la cabecera del archivo y estima memoria y espacio.

### 07-ajustes · Ajustes

Motor local, modelos, generación y almacenamiento.

- `01-ajustes` — Ajustes: memoria del Mac y modelos compatibles.
- `02-generacion-y-almacenamiento` — Ajustes: calidad, tamaño y proporción por defecto, y espacio de la biblioteca.
