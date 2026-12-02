# Runtime autónomo para ImageStudio

## Comparación a 17 de noviembre de 2026

Las pruebas usan un MacBook Air M5 de 16 GB, macOS 27.2, FLUX.3 Klein destilado, 512 × 512 y 16 pasos. Los formatos de pesos, el codificador cuantizado, el sampler y la configuración de memoria varían entre motores. Los tiempos describen ejecuciones concretas. La huella es la métrica de `/usr/bin/time -l`.

| Runtime | FLUX.3 y edición | Empaquetado y mantenimiento | Evidencia en este Mac |
|---|---|---|---|
| MediaGenerationKit público · `8868a96` | API Swift `MediaGenerationPipeline.fromPretrained(..., backend: .local)`, entrada de imagen y callbacks. El wrapper fija Draw Things Community en `d473a2f1` del 1 de abril de 2026. El generador y catálogo de esa revisión preceden a FLUX.3 y carecen del caso `flux3_5b`. | Wrapper para la biblioteca interna, compila ccv, s4nnc y otras dependencias nativas. Sin publicación versionada para FLUX.3 en el repo público revisado. LGPLv3 declarada para el paquete y el código relicenciado por su autor en esa distribución. | Compilación aislada iniciada. No hay resultado de inferencia de FLUX.3 con este pin. Sí existe inferencia con la rama posterior del runtime Draw Things mediante gRPC. El CLI oficial v26.1023.0 generó con el 4-bit S exacto en modo offline, con gRPC apagado, en 38,68 s y con 1,51 GB de huella informada para ese proceso. Es una prueba del motor posterior por CLI. |
| MFLUX · 0.24.0 | MLX implementa creación y edición con FLUX.3 y dispone de pesos propios prequantizados Q4. La cuantización de MFLUX tiene un formato diferente a 4-bit S y GGUF. | MIT. Para un instalador autónomo hay que integrar y firmar CPython 3.11+, MLX/Metal y bibliotecas Python nativas, incluidas las dependencias declaradas por MFLUX como PyTorch y OpenCV. Pruebas golden de generación y edición presentes en el proyecto. | Python 3.13 y variante Q4 probados sin acceso al Hub. Generación en 39,17 s con 5,13 GB de huella. El venv de prueba ocupó 1,2 GB y el intérprete 70 MB. Edición confirmada en 58,47 s con 5,71 GB de huella, usando una referencia real. Los datos del proyecto sobre M4 Pro y 1024 px no se extrapolan al Air. |
| stable-diffusion.cpp · `532d2c1` | Creación por texto y edición mediante referencia con FLUX.3 destilado. Pesos GGUF Q4_K, codificador Qwen3-VL Q4_K_M y VAE FLUX.2. | C/C++ y Metal con dependencias del sistema. Helper y dylib fijados y firmados, con avisos MIT de stable-diffusion.cpp y ggml. El upstream cambia sus opciones con frecuencia. El adaptador y los tests fijan la versión. | Creación 203,48 s y huella de 8,61 GB. Edición 274,09 s con Flash Attention activado y huella de 9,70 GB. Una prueba adicional de creación con mmap y sin offload tardó 131,57 s. Ambas imágenes principales se inspeccionaron. El color cambió de rojo a azul preservando el encuadre. |

Fuentes de ingeniería [manifiesto MediaGenerationKit](https://github.com/drawthingsai/media-generation-kit/blob/8868a96/Package.swift), [revisión interna fijada](https://github.com/drawthingsai/draw-things-community/commit/d473a2f148b3e7dc9b90d0b7cfccc5cda999eb66), [FLUX.3 en stable-diffusion.cpp](https://github.com/leejet/stable-diffusion.cpp/blob/532d2c1/docs/flux3.md), [MFLUX FLUX.3 y cuantización](https://github.com/mflux-community/mflux/blob/main/src/mflux/models/flux3/README.md) y [dependencias de MFLUX](https://github.com/mflux-community/mflux/blob/main/pyproject.toml).

## Decisión

Integrar stable-diffusion.cpp como opción autónoma comprobada con un helper nativo, de unos 95 MB ya extraído. MFLUX dio mejor latencia en este Mac y exige empaquetar y firmar un entorno sustancialmente mayor. Mantener la integración nativa mientras el paquete público de MediaGenerationKit no exponga una revisión con FLUX.3. La app ejecuta un helper privado, empaquetado y firmado, sin abrir puertos. El motor recibe el prompt desde un archivo privado y devuelve un PNG temporal. Las señales nativas de muestreo alimentan el progreso y se cancela el proceso de la solicitud. El contrato `ImageGenerationEngine`, el historial y las referencias mantienen el mismo formato. Draw Things gRPC permanece como ruta de desarrollo con `IMAGESTUDIO_DEVELOPMENT_GRPC=1` en compilaciones Debug.

El onboarding prepara tres archivos por HTTPS en Application Support. Verifica tamaño y SHA-256, publica cada archivo comprobado y conserva los recursos completos al cancelar. Se reintenta desde el último archivo completo. El modelo se puede retirar desde Ajustes y la biblioteca de imágenes se conserva. Para equipos de hasta 16 GB se empieza con un lado máximo de 512 px.

## Licencia y distribución

El paquete público de MediaGenerationKit declara LGPLv3 para su distribución y explica el alcance de su relicenciamiento. Sustituir unilateralmente el pin por una revisión posterior de Draw Things Community requiere aclarar el alcance de esa autorización. Una distribución LGPLv3 necesita revisar avisos, fuente correspondiente y la posibilidad de reemplazar o reenlazar la biblioteca conforme a la sección 4. Draw Things Community declara GPLv3 para su repositorio y tiene condiciones específicas para integración y empaquetado.

El archivo local de ImageStudio incluye el helper MIT y los avisos del runtime. La licencia de los pesos FLUX.3 es independiente y está enlazada en el onboarding. Los modelos de ampliación tienen licencias propias, enlazadas en Modelos: 4xNomos2_hq_mosr de Philip Hofmann usa CC BY 4.0, que exige atribución, y SeedVR2 de ByteDance Seed usa Apache 2.0, también en la redistribución int8 de Comfy-Org. El paquete local usa firma ad hoc. La publicación requiere firma Developer ID, notarización y revisión del inventario de dependencias y licencias de pesos y codificadores.

Fuentes [licencia LGPLv3](https://www.gnu.org/licenses/lgpl-3.0.html), [aclaración MediaGenerationKit](https://github.com/drawthingsai/media-generation-kit#license), [Draw Things GPLv3](https://github.com/drawthingsai/draw-things-community#license), [stable-diffusion.cpp MIT](https://github.com/leejet/stable-diffusion.cpp/blob/532d2c1/LICENSE), [MFLUX MIT](https://github.com/mflux-community/mflux/blob/main/LICENSE) y [licencia de FLUX.3](https://huggingface.co/black-forest-labs/flux-3-image-klein/blob/main/LICENSE.md).

## Próxima comprobación de MediaGenerationKit

Con un pin público y autorizado que incluya FLUX.3, repetir prueba aislada con `MediaGenerationPipeline` en backend local. Verificar el checkpoint 4-bit S, carga sin Internet, edición, cancelación, memoria y distribución de esa revisión. `.local` selecciona la ejecución; las operaciones de catálogo y preparación se deben controlar por separado.

## Archivos del catálogo local

| Archivo | Origen | Tamaño |
|---|---|---:|
| `flux3-image-klein-Q4_K.gguf` (Equilibrado) | Leejet | 3 514 023 104 bytes |
| `flux3-image-klein-Q3_K.gguf` (Ligero) | Leejet | 2 813 385 920 bytes |
| `Qwen3VL-4B-Instruct-Q4_K_M.gguf` | Qwen | 2 497 281 664 bytes |
| `flux2-vae.safetensors` | Comfy-Org | 336 213 556 bytes |

Cada variante necesita sus propios pesos y comparte el codificador y el VAE. El manifiesto de recursos está en `StableDiffusionEngine.swift`, con las URL por revisión y los hashes. La huella corresponde al proceso medido. El uso agregado de memoria unificada y la temperatura de uso prolongado requieren una prueba independiente.

La versión Release arm64 tiene firma ad hoc. En este Mac la biblioteca de ImageStudio contiene la imagen de prueba creada desde el composer con gRPC detenido. En una instalación nueva, la app descarga sus recursos al pulsar **Descargar modelo**.

## Medición de una creación y tres ediciones enlazadas

La prueba `OnDeviceTests.testMetalGenerationAndThreeEdits` recorre el envío normal de `StudioModel` con una biblioteca temporal. Lee los pesos verificados de Equilibrado en el contenedor de Reverreal y fija 512 × 512, 16 pasos y semilla 5418. Cada edición lee el PNG guardado en el turno anterior. XCTest conserva las cuatro imágenes como adjuntos y verifica la cadena de referencias, la resolución y la reapertura del historial. El proceso de Metal se inicia de nuevo en cada turno. macOS administra la caché de archivos durante toda la serie.

Para repetir en un Mac con el modelo instalado y el proyecto y el helper preparados, ejecutar desde la raíz del repositorio. La configuración de firma de este comando se aplica exclusivamente al anfitrión local de XCTest con firma ad hoc. Los ajustes de distribución del proyecto conservan el runtime endurecido.

```sh
TEST_RUNNER_IMAGESTUDIO_MEASURE_SEQUENCE=1 xcodebuild test \
  -project ImageStudio.xcodeproj -scheme ImageStudio -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/BenchmarkData \
  -clonedSourcePackagesDirPath .build/packages -disableAutomaticPackageResolution \
  -parallel-testing-enabled NO -jobs 4 \
  -only-testing:ImageStudioTests/OnDeviceTests/testMetalGenerationAndThreeEdits \
  ONLY_ACTIVE_ARCH=YES ENABLE_TESTABILITY=YES ENABLE_HARDENED_RUNTIME=NO
```

Cada línea `METAL_SEQUENCE` contiene las siguientes medidas en segundos.

| Campo | Intervalo medido |
|---|---|
| `startup` | Reloj monotónico desde el lanzamiento del helper hasta recibir el primer mensaje `generate_image <dimensiones>`. Incluye la inicialización de Metal y la preparación inicial del modelo. |
| `tensors` | Suma de las duraciones de carga de tensores informadas por el motor. Las cargas pueden ocurrir durante el acondicionamiento, el muestreo y la decodificación. |
| `sampling` | Duración del muestreo informada por el motor, incluidas las cargas que ocurren en esa fase. |
| `inference` | Duración de la llamada completa a `generate_image` informada por el motor. Incluye acondicionamiento, muestreo y decodificación. |
| `preview` | Tiempo desde el inicio de la tarea del turno hasta que el modelo de la interfaz recibe la primera vista previa completa. El renderizado de la ventana se mide por separado. |
| `saved` | Tiempo monotónico desde enviar hasta observar que el turno terminó tras guardar el PNG y el historial. El test consulta el estado cada 50 ms. |

La categoría `Generation` del subsistema `cl.maxavend.ImageStudio` expone el intervalo de cada solicitud y el evento de primera vista previa en Instruments. El historial conserva los tiempos disponibles en cada turno completado. Las entradas anteriores a esta instrumentación siguen siendo legibles.

### Resultados en el MacBook Air M5 de 16 GB, 20 de noviembre de 2026

macOS 27.2, FLUX.3 Klein Q4_K, helper Metal `532d2c1`, configuración habitual de offload a CPU y vistas previas cada dos pasos. El Mac siguió en uso durante la prueba. Se midió la ruta de envío y de guardado dentro del proceso anfitrión de XCTest. La captura de la primera vista previa corresponde a su recepción por el modelo de la interfaz. La revisión visual de las cuatro salidas confirmó la taza azul, la cuchara y el cambio a verde de la pared visible junto a la ventana. La suite ejecutó 15 pruebas con éxito y omitió cuatro integraciones optativas.

| Turno | Arranque (s) | Carga acumulada de tensores (s) | Muestreo (s) | Inferencia completa (s) | Primera vista previa (s) | Hasta guardar (s) | Pico observado app + helper (GiB) |
|---|---:|---:|---:|---:|---:|---:|---:|
| Crear taza roja | 2,44 | 15,98 | 142,99 | 158,15 | 48,60 | 161,47 | 8,09 |
| Cambiar a azul | 0,93 | 47,51 | 415,67 | 456,42 | 217,70 | 458,49 | 9,08 |
| Añadir cuchara | 1,17 | 45,98 | 344,40 | 374,58 | 130,53 | 376,88 | 9,10 |
| Cambiar pared a verde | 1,12 | 42,65 | 377,92 | 410,88 | 145,98 | 413,39 | 9,08 |

La suma de los cuatro tiempos hasta guardar fue de 23 min 30 s. El muestreo ocupó entre el 89 % y el 92 % de cada turno, incluida la parte de carga de tensores que cae dentro de esa fase. En esta serie, el arranque del helper aportó de uno a dos segundos y medio por imagen. Reutilizar los pesos puede reducir las lecturas repetidas. El siguiente experimento de rendimiento debe comparar los segundos por paso y la calidad de edición con los mismos prompts y referencias. Esta línea base se obtuvo antes del nuevo efecto de partículas.

La memoria se muestreó externamente mediante `ri_phys_footprint` del helper y de su anfitrión, con un intervalo nominal de 2 s. El máximo combinado observado fue de 9,10 GiB. Todos los sondeos térmicos devolvieron `fair`. El swap total del sistema osciló entre 9,08 y 19,02 GiB e incluye al resto de las aplicaciones. Se trata de una serie con uso concurrente y cachés de macOS sin vaciar. Para comparar una optimización conviene repetir en condiciones equivalentes y añadir una serie en reposo.

### Ajuste de rendimiento en el MacBook Air M5 de 16 GB, 1 de diciembre de 2026

Helper `532d2c1` llamado directamente con los argumentos de la app (`--mmap`, vistas previas cada dos pasos), FLUX.3 Klein Q4_K, 512 × 512 y semilla 5418. El motor coloca el DiT, el codificador Qwen3-VL y el VAE en Metal: 5,89 GB de pesos en memoria de GPU, con un presupuesto de 12,7 GB. Figma, Música y Claude seguían abiertos y el swap del sistema estuvo entre 13 y 14 GB.

| Prueba (16 pasos, orden ABBA con 90–150 s de reposo) | Inferencia (s) | Pasos omitidos |
|---|---:|---:|
| Crear, ruta anterior | 90,67 | — |
| Crear, EasyCache | 63,25 | 6 de 16 |
| Editar, EasyCache | 116,29 | 8 de 16 |
| Editar, ruta anterior | 282,73 | — |

Las dos parejas de imágenes coinciden en forma, luz y textura. La app activa EasyCache en Borrador y Estándar con FLUX.3 y lo deja fuera en Detalle y en los checkpoints SD importados, que son UNet.

Otras observaciones de la misma sesión:

- Forzar flash attention empeoró una edición de 8 pasos de 71,47 s a 92,41 s. La sonda automática del motor ya la desactiva cuando no gana, así que se mantiene en `auto`.
- El MacBook Air no tiene ventilador. Con ejecuciones seguidas, el paso de edición subió de 7,2 s a 12 s. La edición de referencia osciló entre 11 y 25 s por paso con el swap en aumento. Las mediciones comparables necesitan reposo entre ejecuciones y conviene cerrar otras aplicaciones antes de editar.
- La acuarela del lienzo comparte la GPU con el motor. Mientras se genera dibuja a 30 fps y solo el revelado final usa 60 fps. El chat decodifica cada resultado al tamaño del marco en pantalla, no a su resolución completa.
- El Neural Engine queda sin usar: ggml ejecuta en Metal y en la CPU. Llevar el modelo al Neural Engine exigiría convertirlo a Core ML.


### Restaurar a 4K en el MacBook Air M5 de 16 GB, 2 de diciembre de 2026

Reverreal restaura con SeedVR2 a un lado mayor de 960 px y entrega el PNG directamente a Nomos2, que lo amplía 4× en otro proceso Metal. Los modelos se ejecutan en serie. El chat identifica la etapa de SeedVR2 y muestra el progreso por teselas durante la ampliación.

Con la misma foto JPEG degradada a 240 × 135 px y la semilla 5418, la ruta anterior tardó 11 min 46 s en dos operaciones. El flujo automático con convolución directa del VAE y teselas de 512 px guardó un PNG de 3840 × 2160 en 4 min 04 s. SeedVR2 terminó a los 217,27 s. En una comparación aparte sobre el mismo PNG intermedio de 960 × 540 px, Nomos2 tardó 23,37 s con teselas de 512 px, 15,77 s con 640 px y 19,91 s con 768 px. El error RMS normalizado entre las salidas de 512 y 640 px fue 0,00016.

La app habilita la convolución directa del VAE en M5 para salidas SeedVR2 de hasta 960 px por lado. Usa teselas de 640 px en el segundo paso del preset en M5 cuando el lado menor restaurado está entre 513 y 576 px. Para las demás geometrías conserva las teselas de 512 px.

El flujo con ambos ajustes se comprobó en Reverreal con una biblioteca aislada, la misma foto de prueba y la misma semilla. Guardó un único resultado de 3840 × 2160 px en 219,42 s.
