# Referencias e integración

Esta auditoría documenta el primer hito y su adaptador gRPC de desarrollo. La ruta autónoma vigente y sus pruebas están en [RUNTIMES.md](RUNTIMES.md).

## Auditoría de fase 0

| Componente | Origen inspeccionado | Estrategia |
|---|---|---|
| Ventana, sidebar y selección | Comando · RootView, SessionListView y TerminalSession | NavigationSplitView, selección persistida, búsqueda y acciones contextuales. Miniatura real como vista previa de la conversación. |
| Chat y mensajes | Comando · ChatView, EntryView, AssistantExchangeView y Design | Transcript perezoso con solicitud a la derecha y resultado a la izquierda. Seguimiento condicionado al scroll del usuario. |
| Composer, foco y adjuntos | Comando · ComposerView y Design | Campo multilínea en safeAreaBar, GlassEffectContainer, foco nativo y controles de tamaño fijo. URL gestionada al adjuntar una imagen. |
| Progreso | Comando · ProgressBubble | Indicador accesible con la etapa y el avance que publica el motor. |
| Metadatos | Comando · SwiftData, ArchiveTests y FeatureIntegrationTests | Conversaciones con identidad y última actividad. Manifiesto Codable atómico para coordinar referencias y archivos con recuperación explícita. |
| Estado y disponibilidad | Bardo · ModelStore, ManagedModelState, TranscriptionModelManager, SetupCoordinator, SetupView y Settings | Consulta de preparación compartida, estados recuperables y refresco al regresar desde Draw Things. Estado de descarga solo si lo emite el motor. |
| Escritura durable | Bardo · DurableFile y RecordingStoreRecoveryTests | Adaptación del escritor MIT. Archivo temporal en el mismo volumen, permisos 0600, fsync y rename. |
| QA | Comando · SmokeUITests y pruebas de integración. Bardo · ModelTaskLifecycleTests, RecordingStoreRecoveryTests, BardoModelStoreTests y RealModelEndToEndTests | Smoke con biblioteca aislada, pruebas de recuperación y doble de motor. Inferencia real opt-in con recursos instalados. |
| Motor local | Draw Things Community y DrawThings-Swift | Adaptador del producto DrawThingsClient. Tipos de dominio propios y configuración efectiva persistida. |

Fuentes consultadas [Comando 0977a12](https://github.com/maxavend/comando/tree/0977a1255189d7d3cd65405e1a38a22dbd1ddaa9), [Bardo 47f9397](https://github.com/maxavend/bardo/tree/47f939751ff811756ad1f5529a5c4fd0a061bc4f), [Draw Things Community 26.1023.0](https://github.com/drawthingsai/draw-things-community/releases/tag/v26.1023.0) y [DrawThings-Swift 2.3.0](https://github.com/euphoriacyberware-ai/DrawThings-Swift/tree/3f7523799d53fc6ec4684273f3d3fe651f87aa63). Comando y Bardo también se consultaron en sus clones públicos recientes. Las licencias MIT y el aviso de fpzip están en Resources.

## Contrato del motor

- `Echo` comprueba comunicación y devuelve metadatos opcionales. El servidor independiente solo los enumera con el navegador de modelos habilitado.
- `FilesExist` confirma la presencia de cada checkpoint, encoder, autoencoder y otros recursos conocidos. La presencia que informa el servidor no es una verificación criptográfica. Las descargas de la prueba sí se verificaron con SHA-256.
- `GenerateImage` abre un stream de etapas y resultados. DrawThingsClient codifica la configuración FlatBuffer y los tensores del protocolo. El adapter envía lotes de una imagen con un timeout de 30 minutos. La cancelación termina el RPC.
- La API incluye transferencia de archivos, pero el contrato inspeccionado no expone el instalador de modelos, el progreso global de descargas de la app externa ni una operación de eliminación. La preparación se guía desde la interfaz de Draw Things.
- FLUX.3 Klein 4-bit S usa `flux_3_klein_i4x.ckpt`, `qwen_3_vl_4b_instruct_i8x.ckpt` y `flux_2_vae_f16.ckpt`. El modelo usa una referencia como condición de edición. Configuración base según catálogo oficial con 16 pasos, DDIM Trailing, guidance 1 y shift 16. ImageStudio empieza en 512 px para 16 GB como decisión conservadora. El tamaño del archivo de checkpoint no estima la RAM total.
- El catálogo incluido cubre modelos conocidos que pueden detectarse con `FilesExist` cuando el servidor omite metadatos. Con metadatos habilitados se admiten más variantes de las familias compatibles. La disponibilidad de modelos distintos de Klein se comprueba operativamente al conectar y hacer una generación.
- Las solicitudes solo se envían a la dirección numérica 127.0.0.1. DrawThingsClient usa especificaciones incluidas y no consulta el catálogo remoto. El backend mantiene su propia política de descargas y opciones.

Fuentes [protocolo oficial](https://github.com/drawthingsai/draw-things-community/blob/v26.1023.0/Libraries/GRPC/Models/Sources/imageService/imageService.proto), [servidor oficial](https://github.com/drawthingsai/draw-things-community/blob/v26.1023.0/Libraries/GRPC/Server/Sources/ImageGenerationServiceImpl.swift), [catálogo oficial](https://models.drawthings.ai/models.json) y [parámetros de referencia](https://models.drawthings.ai/configs.json).

## Persistencia y separación

`StudioModel` traduce las acciones de SwiftUI a operaciones de un actor de biblioteca y un actor de inferencia. La solicitud se registra antes de llamar al motor. La imagen se guarda antes de confirmar el resultado en el manifiesto. Si el proceso se interrumpe entre ambas escrituras, el próximo arranque encuentra la imagen por el ID de generación. Una edición guarda el ID del resultado de origen y sus propios parámetros. La eliminación actualiza primero el manifiesto, luego recoge archivos sin referencias. Un manifiesto inválido o ausente con imágenes existentes bloquea la limpieza y conserva los datos.

El manifiesto atómico simplifica la recuperación en esta versión. Su costo de reescritura crece con el historial. Una migración a SQLite o SwiftData debe mantener la publicación de archivos, recuperación por ID y recolección posterior al commit. Las imágenes se leen en segundo plano por tamaño de uso y las vistas de historial se crean de forma perezosa.

## Distribución y autonomía

El servidor oficial tiene binario macOS arm64 y usa el motor nativo de Draw Things. Puede ejecutarse como proceso aparte administrado por el usuario con bind a loopback. Un supervisor propio necesitaría resolver elección del binario, compatibilidad con modelos, verificación, ciclo de vida y logs, además de medidas reales de memoria y temperatura. La ruta gRPC del primer hito usa el cliente MIT. El empaquetado autónomo actual se documenta en RUNTIMES.md.

Draw Things Community se publica bajo GPLv3 y su autor explica el caso de integración cliente-servidor y distribución conjunta. La integración directa de código o binarios y cualquier automatización de descarga del runtime requieren revisar sus términos y licencias transitivas. Los pesos FLUX.3 tienen licencia propia. Para distribución pública se requiere confirmar la licencia elegida, inventariar dependencias, firmar con Developer ID y notarizar el paquete. El proyecto incluye sandbox y firma ad hoc para la compilación local.

Fuentes [condiciones del proyecto Draw Things](https://github.com/drawthingsai/draw-things-community/blob/v26.1023.0/README.md#license), [licencia de FLUX.3 Klein](https://huggingface.co/black-forest-labs/flux-3-image-klein/blob/main/LICENSE.md).

## Preparación de texto

El preset de estilo añade solo la instrucción de estilo elegida. Las ediciones con Klein reciben la instrucción y la imagen; en modelos de difusión img2img el servicio puede conservar la descripción anterior como contexto. El detalle de cada solicitud muestra el texto preparado. Ajustes permite enviar el texto literal y el composer permite escoger manualmente la intención y la referencia.

Se evaluó `SystemLanguageModel` de Apple como opción local. Su disponibilidad depende de la configuración y preparación de Apple Intelligence. En este hito se usan reglas deterministas para evitar cargar un segundo modelo durante inferencia y para que la ruta funcione con la misma configuración sin Apple Intelligence. [Disponibilidad del modelo de Apple](https://developer.apple.com/documentation/foundationmodels/generating-content-and-performing-tasks-with-foundation-models).

## Plataforma

El target de macOS 27 sigue el de Comando y se verifica con el SDK 27.2. Liquid Glass, `safeAreaBar` y los efectos en bordes ya aparecen en el SDK para macOS 26. Una reducción del deployment target exige recompilar contra esa disponibilidad y repetir pruebas de UI, firma y accesibilidad. Versiones anteriores a macOS 26 requieren materiales y barras alternativas.
