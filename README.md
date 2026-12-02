# Reverreal para macOS

Crea y edita imágenes en un chat nativo. Reverreal prepara su modelo, ejecuta la inferencia con Metal y guarda las conversaciones y los resultados en su biblioteca privada.

[Descargar la preliminar para Mac](https://github.com/maxavend/reverreal/releases/download/v0.1.0-preview.4/Reverreal-macOS-arm64.zip) · [Instalación y requisitos](https://reverreal.maxavend.com/#instalar) · [Notas y SHA-256](https://github.com/maxavend/reverreal/releases/tag/v0.1.0-preview.4)

## Landing de producto

La landing en [`web/`](web/src/pages/index.astro) usa Astro y React. Con Node.js 22.23.4 o posterior, ejecuta `npm ci --prefix web` y `npm run dev --prefix web`. La vista previa está en `http://127.0.0.1:4391/`.

`npm run build --prefix web` genera el sitio estático en `web/dist/`. `npm run deploy --prefix web` compila y publica en `reverreal.maxavend.com` con el perfil de Wrangler `maxavend-domain`.

Las imágenes de muestra se generaron en Reverreal y las capturas muestran la app en uso. La galería de portada permite seleccionar una obra y leer su indicación original. El botón de descarga apunta al ZIP de la preliminar en el repositorio público de distribución.

## Arrancar

1. Abre Reverreal en un Mac Apple Silicon con macOS 27.
2. Pulsa **Descargar modelo**. La primera preparación descarga aproximadamente 6,35 GB de pesos de FLUX.3 Klein GGUF Q4_K, verifica los archivos y los instala. El enlace **Licencia del modelo** abre las condiciones de los pesos.
3. Escribe una descripción y pulsa **Generar imagen** o ⌘↩. Con el modelo listo, el uso cotidiano funciona sin Internet.

Para editar un resultado escribe «Cambia el auto a negro» o selecciona **Editar imagen** en una imagen del chat. El composer muestra la referencia antes de enviarla. El menú **+** permite adjuntar una imagen, cambiar el estilo o crear una imagen nueva. Puedes soltar una imagen en el chat. Pulsa un resultado para ampliarlo y exportar a PNG o JPEG.

Abre **Modelos** en la barra de herramientas o en **Ajustes** para descargar, activar o retirar una variante. Reverreal ofrece FLUX.3 Klein **Equilibrado** (Q4_K) y **Ligero** (Q3_K). Descarga los archivos desde revisiones fijas de Hugging Face, verifica sus SHA-256 y reutiliza los recursos que ambas variantes comparten. El botón **Eliminar archivos…** indica cuánto espacio se liberará. **Ajustes → Almacenamiento** muestra el espacio de la biblioteca de imágenes.

### Buscar un modelo en Hugging Face

En **Modelos → Buscar en Hugging Face** aparecen primero las recomendaciones para ese Mac. Cada recomendación indica si sirve para crear desde texto o para editar una imagen con instrucciones. El orden considera la memoria, Metal, el espacio de instalación y los modelos que ya tienes. También puedes escribir un nombre o pegar la dirección de un repositorio público. Elige el archivo que quieras usar. Reverreal lee su cabecera para identificar la arquitectura y comprobar si incluye el generador, el VAE y los codificadores de texto. Antes de descargar, muestra una estimación de memoria a 512 px y el espacio que necesita la instalación en ese Mac.

El buscador admite checkpoints completos de **Stable Diffusion 1.x** y **SDXL Base** en un único archivo `.safetensors`, con acceso público sin autenticación. Sirven para crear desde texto. Para edición con referencias usa las variantes de Klein del catálogo integrado. **Probar modelo** genera una imagen de 256 × 256 en el propio Mac y comunica el resultado sin añadirla al historial.

### Elegir la salida

Pulsa el icono de capas **Presets de generación** junto al botón **+** para elegir Borrador, Estándar o Detalle. Cada calidad ajusta el número de pasos del modelo seleccionado. Puedes cambiar el lado mayor (automático, 512, 768 o 1024 px) y la proporción (1:1, 4:3, 3:4, 16:9 o 9:16). Dentro del panel se muestran las dimensiones y los pasos antes de enviar. Reverreal recuerda tus elecciones. En un Mac con 16 GB el tamaño automático es 512 px.

### Ampliar y restaurar

Usa **Mejorar**, junto a **Editar** debajo de una imagen del chat, para ampliarla o restaurarla. También aparece en el visor y junto a la miniatura al adjuntar o arrastrar una foto al chat. Cada mejora crea un turno nuevo y conserva la imagen original.

- **Ampliar ×2 o ×4** usa Nomos2 HQ (MoSR, 8,6 MB). Trabaja por teselas con poca memoria y llega a 8192 px por lado.
- **Restaurar y ampliar ×2 o ×4** usa SeedVR2 3B (unos 3,96 GB con su VAE). Quita ruido, desenfoque y artefactos de compresión y reconstruye textura. Procesa la imagen completa en memoria: hasta 2048 px por lado con 16 GB, 3072 px con 24 GB y 4096 px con 48 GB.

**Restaurar a 4K** combina los dos modelos en un turno. SeedVR2 restaura con un lado mayor de 960 px y Nomos2 amplía hasta 3840 px. El menú indica las dimensiones finales antes de empezar. Una foto 16:9 queda en 3840 × 2160 y las demás conservan sus proporciones. El chat muestra la fase de restauración y después el progreso de ampliación por teselas.

Los dos modelos se descargan en **Modelos → Ampliación y restauración**. No reparan daños físicos como rayas o dobleces de una foto escaneada.

## Compilar y ejecutar

Requiere Xcode 27.2 y XcodeGen 2.46. La preparación descarga el runtime Metal fijado. Xcode firma el helper al compilar y resuelve las dependencias Swift según `Config/Package.resolved`.

```sh
./Scripts/prepare-runtime.sh
./Scripts/generate-project.sh
xcodebuild -project ImageStudio.xcodeproj -scheme ImageStudio \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/DerivedData \
  -clonedSourcePackagesDirPath .build/packages -onlyUsePackageVersionsFromResolvedFile build
open .build/DerivedData/Build/Products/Debug/Reverreal.app
```

`./Scripts/package.sh` compila Release y crea `.build/Distribution/Reverreal-macOS-arm64.zip` con firma ad hoc, las licencias de las dependencias y un archivo de verificación `.zip.sha256` junto al ZIP. La preliminar se distribuye sin notarización.

## Pruebas

```sh
xcodebuild -project ImageStudio.xcodeproj -scheme ImageStudio \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/DerivedData \
  -clonedSourcePackagesDirPath .build/packages -parallel-testing-enabled NO test
```

- Usa `-scheme ImageStudioUI` para comprobar el inicio, la recuperación del borrador y el catálogo en claro y oscuro en una sesión gráfica activa.
- Para probar el helper real dentro de la app, configura `TEST_RUNNER_IMAGESTUDIO_LOCAL_MODELS=/ruta/a/modelos` y `-only-testing:ImageStudioTests/OnDeviceTests`. La carpeta debe contener los archivos GGUF/VAE indicados en [RUNTIMES.md](Docs/RUNTIMES.md). Para probar Ligero, añade `TEST_RUNNER_IMAGESTUDIO_LOCAL_MODEL_ID=flux3-klein-gguf-q3-k`. El test copia los archivos a un espacio aislado, los verifica, genera una imagen y reabre su historial.
- `TEST_RUNNER_IMAGESTUDIO_CHECK_FULL_INSTALL=1` prueba el primer uso en una biblioteca temporal vacía, incluida la descarga completa de Equilibrado y la generación de una imagen con Metal. Usa `-only-testing:ImageStudioTests/OnDeviceTests/testIntegratedMetalWithExactLocalResources`.
- `TEST_RUNNER_IMAGESTUDIO_CHECK_DOWNLOAD=1` prueba el mismo instalador sobre el VAE de producción con descarga, progreso y verificación SHA-256.
- `TEST_RUNNER_IMAGESTUDIO_CHECK_HUB_GENERATION=1` ejecuta el recorrido real de búsqueda, diagnóstico, instalación y generación del checkpoint público DreamShaper en una biblioteca temporal. Descarga 2,13 GB. Usa `-only-testing:ImageStudioTests/ModelWorkflowTests/testRealHuggingFaceInstallProbeAndWidePreset` para ejecutar solo este recorrido.
- La ruta de Draw Things gRPC se conserva en Debug mediante `IMAGESTUDIO_DEVELOPMENT_GRPC=1`. Sus pruebas se habilitan aparte con `TEST_RUNNER_IMAGESTUDIO_REAL_PORT=7859` y `-only-testing:ImageStudioTests/RealDrawThingsTests`. La prueba de interfaz de esa ruta usa `TEST_RUNNER_IMAGESTUDIO_REAL_UI=1`.

Consulta [PROJECT_STATE.md](PROJECT_STATE.md) para ver los resultados de cada prueba y [RUNTIMES.md](Docs/RUNTIMES.md) para la comparación de motores.
