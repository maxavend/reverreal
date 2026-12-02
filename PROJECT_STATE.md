# Estado de Reverreal

2 de diciembre de 2026 · macOS 27 · MacBook Air M5 de 16 GB · Xcode 27.2.

## Distribución pública

La [primera preliminar para Apple silicon](https://github.com/maxavend/reverreal/releases/tag/v0.1.0-preview.1) se publicó el 24 de noviembre. Su ZIP contiene Reverreal 0.1.0 (11) para macOS 27 o posterior y usa firma ad hoc. La guía explica cómo autorizar la primera apertura. La notarización con Developer ID sigue pendiente.

La segunda preliminar, Reverreal 0.1.0 (12), habilita el efecto acuarela durante la generación y la edición. Usa partículas si los shaders de acuarela no están disponibles. [Descarga y notas de la segunda preliminar](https://github.com/maxavend/reverreal/releases/tag/v0.1.0-preview.2).

La tercera preliminar, Reverreal 0.1.0 (13), corrige un cierre al inspeccionar la edición mediante accesibilidad. En el build instalado se verificó una edición de 512 × 512 de principio a fin, incluido el revelado en acuarela y el resultado guardado en el chat. La edición tardó 4 min 27 s. [Descarga y notas de la tercera preliminar](https://github.com/maxavend/reverreal/releases/tag/v0.1.0-preview.3).

La cuarta preliminar, Reverreal 0.1.0 (14), incorpora **Mejorar** en el chat y el visor, Nomos2 para ampliación y SeedVR2 para restauración. **Restaurar a 4K** ejecuta ambos modelos y muestra el avance de las dos etapas. En el MacBook Air M5 de 16 GB, restaurar una foto de 240 × 135 px y guardarla en 3840 × 2160 px tardó 3 min 39 s. [Descarga y notas de la cuarta preliminar](https://github.com/maxavend/reverreal/releases/tag/v0.1.0-preview.4).

La prueba del 24 de noviembre instaló Equilibrado desde una biblioteca vacía, descargó los tres recursos y verificó sus hashes. El motor generó un PNG de 512 × 512 en 69,83 segundos, emitió 16 eventos de muestreo y recuperó el resultado al reabrir el historial. El recorrido completo tardó 15 min 13 s. La suite general pasó con 27 pruebas aprobadas y seis optativas omitidas. La copia extraída del ZIP abrió con Launch Services.

## Decisión actual

- La compilación Release comprobada inicia con **stable-diffusion.cpp / Metal** empaquetado en la app y prepara su propio FLUX.3 Klein GGUF Q4_K. El helper se ejecuta de forma aislada para cada generación, con un lado mayor automático de 512 px en 16 GB. El modo de desarrollo gRPC sigue disponible con una variable de entorno en Debug.
- El MediaGenerationKit público auditado fija un generador de abril sin FLUX.3. El CLI de octubre sí produjo una imagen con el checkpoint exacto 4-bit S en modo offline. El alcance de LGPLv3 del wrapper público y la autorización para un pin nuevo deben aclararse antes de distribuirlo integrado.
- MFLUX 0.24 probó FLUX.3 Q4 con buen tiempo y memoria en el M5. La comparación de rendimiento, formato y empaquetado se mantiene en [Docs/RUNTIMES.md](Docs/RUNTIMES.md). La auditoría de Comando, Bardo y la integración inicial están en [Docs/INTEGRACION.md](Docs/INTEGRACION.md).

## Funcionalidades implementadas

- Chat, sidebar, galería, visor, borradores por conversación, entrada multilínea nativa, adjuntos, exportación PNG/JPEG y navegación por teclado.
- Solicitud original y preparada, configuración y referencias persistidas. Cada resultado constituye una versión independiente.
- Preparación de modelos dentro de Reverreal, con descarga, verificación SHA-256, cancelación y reintento por archivo. La eliminación del modelo conserva la biblioteca.
- El gestor ofrece dos variantes de FLUX.3 Klein y un buscador del Hub público de Hugging Face. Antes de descargar un checkpoint SD 1.x o SDXL Base lee la cabecera y muestra una estimación para el chip, la memoria y el disco del Mac. Comprueba la revisión y el SHA-256 al instalar. «Probar modelo» ejecuta una generación local en la variante elegida.
- El botón de presets junto a **+** abre la calidad seleccionada, las dimensiones, el modelo y los pasos efectivos. Los presets permiten elegir lado mayor y proporción. Para el formato panorámico y el vertical 9:16, el motor genera en su cuadrícula nativa de 64 px y se recorta el margen centralmente para guardar las dimensiones exactas.
- Paleta adaptada a claro y oscuro en el lienzo, las solicitudes, el composer y los estados de modelo. La barra lateral, las hojas y los controles mantienen sus materiales y comportamientos nativos.
- Guardado atómico con recuperación si el proceso termina entre publicar el PNG y registrar el resultado. Un manifiesto ausente o dañado conserva los archivos existentes.
- Progreso de muestreo del runtime, inferencia serializada, cancelación y límite de tiempo.

## Verificación

- En el M5 de 16 GB, el gestor encontró DreamShaper, inspeccionó el archivo SD 1.x, descargó 2,13 GB y verificó la instalación. La prueba generó 256 × 256. El editor produjo y guardó un PNG de 512 × 288 en Borrador, con 12 pasos y 17,69 s de inferencia. El recorrido completo, incluida la descarga temporal, tardó 165 s. La suite automatizada registró 26 pruebas aprobadas y cinco optativas omitidas. Se inspeccionó la cabecera pública de SDXL Base y se comprobaron los estados de interfaz por separado, en segundo plano.

- El flujo inicial con Draw Things gRPC pasó siete pruebas de dominio y persistencia y dos pruebas con Klein real. La generación y la edición de 512 × 512 tardaron 94,08 s y 74,07 s. Ambas recibieron 17 eventos de muestreo. El servidor confirmó cancelación.
- La prueba independiente de Metal generó y editó una taza de cerámica a 512 × 512, con huellas de 8,61 GB y 9,70 GB. La prueba dentro del sandbox de ImageStudio produjo un PNG con el helper empaquetado, 16 eventos de muestreo y reapertura del historial, con gRPC detenido. Tardó 135,34 s desde la solicitud al resultado.
- Once pruebas de la suite final XCTest pasaron. El smoke nativo de onboarding, escritura con espacios y recuperación del borrador tras relanzar también pasó. La descarga del VAE de producción emitió progreso y pasó SHA-256 en 43,25 s. También pasaron la cancelación del proceso hijo, el catálogo de archivos y las pruebas de persistencia. La suite marca como opt-in las pruebas que requieren otro motor o varios GB de pesos.
- En la ventana real se prepararon los tres archivos del modelo desde la carpeta privada de ImageStudio. Se envió una solicitud en español con ⌘↩, se observó progreso y reapareció el resultado tras relanzar. La compilación Release arm64 abrió el mismo historial. Se verificaron la firma ad hoc del paquete y la integridad del ZIP.
- La versión 0.1.0 (2) recuperó el historial y mostró FLUX.3 Klein listo para generar al abrirse desde Aplicaciones. El icono geométrico de la versión 0.1.0 (3) se revisó a 16 y 32 pt en Icon Composer, se compiló con Xcode y se verificó en el bundle firmado. La app actualizada abrió el mismo historial.
- Reverreal 0.1.0 (4) sustituyó a la instalación con el nombre ImageStudio. El identificador del bundle conserva el acceso a la biblioteca. Se verificaron la firma del paquete, la reapertura del historial y el estado listo de FLUX.3 Klein.
- Reverreal 0.1.0 (5) incorpora el icono con vértices redondeados, revisado a 16 y 32 pt en Icon Composer. Se verificó la firma del bundle instalado y se comprobó que abre el historial desde Aplicaciones.
- Reverreal 0.1.0 (6) incorpora el icono definitivo de cuatro formas en retícula de 2 × 2. La vista previa coincide píxel a píxel con la referencia elegida. Se verificó el recurso compilado y se abrió la app instalada con su historial.
- Reverreal 0.1.0 (7) instaló la paleta y el gestor. Se comprobó el compositor con una solicitud sin enviar y se observó Equilibrado en uso y Ligero con 2,81 GB pendientes. Las pruebas de interfaz abrieron el catálogo y comprobaron la descarga disponible en claro y oscuro. También pasó la recuperación de borrador.
- Los 2 813 385 920 bytes de los pesos Q3_K descargados desde Hugging Face coincidieron con el SHA-256 del manifiesto. El helper de Metal generó un PNG de 512 × 512 en 133,11 s, emitió 16 eventos de muestreo y reabrió el resultado guardado. En la ejecución XCTest hubo 11 pruebas aprobadas y tres opt-in omitidas.
- Reverreal 0.1.0 (8) unifica las superficies, enlaces, controles y selección del editor con la paleta. Se verificaron las capturas de chat, Modelos, Ajustes y galería en claro y oscuro, la prueba de interfaz y la hoja del gestor en la app instalada.
- Reverreal 0.1.0 (9) muestra puntos animados en el marco de salida mientras genera. El resultado se revela al cargar la imagen guardada y conserva el marco. Una prueba con el motor local en la copia instalada mostró el progreso real y guardó un PNG de 512 × 512 en el chat.
- Reverreal 0.1.0 (10) integra el estado dentro del lienzo. Mientras carga el modelo muestra una trama indeterminada. Durante el muestreo presenta el porcentaje real y una vista previa de baja resolución del motor Metal cada dos pasos, en cuanto el PNG temporal está completo. El desenfoque disminuye con los pasos y la imagen guardada sustituye la vista previa en el mismo marco. La prueba del helper con FLUX.3 Klein Q4_K produjo dos vistas de 32 × 32 para una salida de 256 × 256. La generación de un nautilo mostró vistas distintas al 19 % y al 62 %, y su resultado de 512 × 512 se recuperó al relanzar. La suite pasó 12 pruebas y omitió cuatro de integración optativas. Se probaron la cancelación, la lectura de PNG parciales y la secuencia de etapas, incluido el mensaje final del helper que comparte prefijo con el de inicio.
- Se capturó una segunda generación real de 512 × 512 en la app instalada. La serie del zorro incluye inicio, 6 %, 81 % y resultado final, con capturas completas y un recorte comparativo en `Capturas/`. Durante la validación se descartó una representación de accesibilidad de SwiftUI que provocó recursión al inspeccionar la carga. La versión instalada usa la etiqueta y el valor de progreso que se leyeron durante la primera generación.
- El CLI oficial v26.1023.0 de Draw Things produjo el 4-bit S exacto mediante ejecución local sin servidor en 38,68 s.
- MFLUX Q4 con modo de baja memoria generó en 39,17 s y 5,13 GB de huella. La edición de una referencia tardó 58,47 s y alcanzó 5,71 GB de huella. Ambas pruebas usaron los pesos locales con el Hub desactivado.

- Reverreal 0.1.0 (11) anima cada cambio de frase del lienzo con dos fases de 150 ms, desplazamiento de 4 pt y desenfoque de 2 pt, siguiendo Text states swap. La identidad de la frase se conserva cuando cambia el porcentaje. Con Reducir movimiento se actualiza el texto directamente. Se renderizó el componente en una ventana SwiftUI y se inspeccionó la secuencia de fotogramas de «Cargando el modelo» a «Creando la imagen». La muestra está en `Capturas/Transicion-de-estado.gif`. Se verificó la firma de la compilación instalada.

## Medición y feedback de generación

En el M5 de 16 GB, con otras aplicaciones en uso, Reverreal completó una creación en 2 min 41 s y tres ediciones encadenadas en 7 min 38 s, 6 min 17 s y 6 min 53 s. Se comprobaron las cuatro imágenes, sus referencias y la reapertura del historial. La instrumentación y el comando de reproducción están en [la medición del motor](Docs/RUNTIMES.md#medición-de-una-creación-y-tres-ediciones-enlazadas).

La compilación de trabajo muestra la etapa y el tiempo transcurrido durante cada solicitud. La acción **Editar imagen** lleva el foco al editor con la referencia seleccionada. **Recuperar solicitud** conserva la opción de mantener un borrador distinto. **Detalles** muestra los tiempos disponibles para ese turno.

Durante el muestreo, los fotogramas de Metal aportan únicamente el color de las partículas. El fondo, el contraste de las partículas y el indicador de progreso se adaptan al modo claro u oscuro de macOS. Los puntos crecen y se desplazan en corrientes suaves. Cuando termina la lectura del PNG a resolución completa, la foto aparece en los huecos, los puntos pierden opacidad en conjunto y la fotografía entra en foco durante 1,85 s. Con Reducir movimiento se mantiene el campo estático y la foto final aparece directamente. El clip [Generación por partículas](Capturas/Generacion-por-particulas.mp4) muestra la taza de la prueba con eventos acelerados. La compilación arm64 con estos cambios está en `.build/ReleaseData/Build/Products/Release/Reverreal.app`, con firma ad hoc verificada. El ZIP público del 24 de noviembre incluye el trabajo posterior de revelado y la marca actual.

## Riesgos y pendientes

- SeedVR2 sigue siendo la etapa más costosa. La ruta 4K acota el trabajo de restauración a 960 px en el lado mayor y delega la ampliación final a Nomos2. La convolución directa está verificada en el M5 a ese tamaño. La prueba aislada con teselas del VAE sigue abierta. [Mediciones de los dos pasos](Docs/RUNTIMES.md#restaurar-a-4k-en-el-macbook-air-m5-de-16-gb-2-de-diciembre-de-2026).
- El motor autónomo usa GGUF Q4_K. El checkpoint de Draw Things 4-bit S usa su propio formato y queda en la evaluación de MediaGenerationKit.
- El helper vuelve a cargar el modelo para cada solicitud. Comparar tiempo de edición, temperatura y memoria unificada sostenida antes de ampliar resoluciones.
- La preparación real usó los tres archivos previamente descargados y validó los SHA-256 dentro de ImageStudio. El instalador de red descargó y verificó el VAE por separado. La descarga completa quedó verificada el 24 de noviembre. Quedan pendientes la revisión manual con VoiceOver, la prueba con espacio agotado real, Developer ID y notarización.

## Siguiente paso

Continuar las pruebas sostenidas de generación y edición para la siguiente versión. Volver a evaluar MediaGenerationKit cuando el paquete público exponga una revisión con FLUX.3 y alcance de licencia claro.

## Entregables locales

- Icono de macOS editable en Icon Composer en `Design/Reverreal.icon`. Usa el monograma con paisaje de `Design/Marca-Reverreal/Reverreal.svg` sobre un fondo marfil.
- App instalada en `/Applications/Reverreal.app`.
- App Release en `.build/ReleaseData/Build/Products/Release/Reverreal.app`.
- ZIP arm64 en `.build/Distribution/Reverreal-macOS-arm64.zip`.
- PNG generado desde el chat en `.build/Validation/Metal/03-chat.png`.
- Capturas finales de la paleta en `.build/Validation/Interface/Tema` e imagen de la prueba Q3_K en `.build/Validation/ModelCatalog/Q3-K-512.png`.
