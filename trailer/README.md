# ShenKai DB · Guía de producción del tráiler

[Descargar el MP4](ShenKai_DB_Trailer.mp4) · [Revisar los planos](revision_final.jpg) · [Consultar los cortes](guion.tsv)

El montaje aprobado dura 90 segundos. Tiene 25 cortes y ocho capítulos. Las escenas proceden de una partida de prueba en Roblox Studio. La grabación es anterior al cambio de los Saibaman de la v800. El logo de cierre es la única imagen externa al juego que se superpone al video.

## Guion y decisiones de cámara

| Tiempo | Narrativa | Qué grabar |
| --- | --- | --- |
| 0–5 s | ¿Hasta dónde llega tu poder? | Primeros planos de la transformación, el Ozaru y los ojos de Shenlong. La primera frase debe leerse en móvil y sin sonido. |
| 5–15 s | Explora un mundo abierto | Panorámica aérea de la plaza, la ciudad y el dojo entre los cerezos. Esperar a que carguen edificios y vegetación. |
| 15–25 s | Elige tu raza y surca los cielos | Mostrar el creador en funcionamiento, con las cuatro columnas y los botones completos. Cambiar de raza y cortar al despegue y al vuelo rápido. |
| 25–35 s | Encadena golpes, concentra tu ki y lanza el Kamehameha | Mostrar al androide y al jugador en el mismo plano. Acercarse en diagonal al rostro y las manos durante la carga. Al disparar, abrir el plano hacia un costado para seguir el haz. |
| 35–46 s | Reúne las siete esferas. Invoca al dragón. | Entrar al altar, mostrar las esferas, la subida del dragón y sus ojos. Usar el texto «Invoca al dragón». |
| 46–57 s | Enfréntate al Ozaru | Presentar al jefe, pasar al jugador cargando y subir la cámara para ver los dos rayos, el punto de choque y el desenlace. Evitar que el esqueleto del desierto tape la acción. |
| 57–70 s | Rompe tus límites | Anticipar la transformación con el mensaje antes de la revelación. Conservar la iluminación, el estallido, el aura y el título de la cinemática del juego. |
| 70–81 s | Reúne la energía de todos. ¡Genki Dama! | Pasar de un ángulo frontal a una diagonal amplia. Mostrar la esfera creciendo, el lanzamiento, la trayectoria, el lugar de caída y la onda expansiva. Mantener la vista después del impacto. |
| 81–90 s | ShenKai DB | Retroceso de cámara al atardecer. Mostrar «En desarrollo / Roblox» y una sola llamada a seguir a R&C Studios en Roblox. Usar [el logo de bot de discord](../bot%20de%20discord/arte/shenkai_logo.png) completo y centrado. Desde el segundo 88 hasta el último fotograma solo queda el logo sobre negro. |

## Cómo repetir las tomas

1. Actualizar el repositorio con `git pull --ff-only` y conservar los cambios locales. Usar la sesión abierta de ShenKai DB. Grabar directamente con `video_capture` en el cliente de una prueba de Studio. Las ilustraciones, maquetas y capturas fijas no sustituyen al juego en movimiento.
2. Anotar el valor original de `Workspace.GuardadoPrueba`, activarlo para iniciar la prueba y restaurarlo en Edit en cuanto arranque. Comprobar en el cliente que el modo de prueba está activo. Hacer los cambios temporales de cámara y de combate únicamente en Client o Server. Detener la prueba y verificar el estado de Edit al terminar. No publicar el lugar para filmar.
3. Para las panorámicas, situar al personaje cerca de la zona para que cargue el mapa. Ocultar los controles y el cursor salvo en el creador. Usar cámara Scriptable en el cliente para las diagonales y devolver el control a las cinemáticas del juego. Revisar siempre las grabaciones, sobre todo obstáculos, edificios incompletos, contadores y cortes de encuadre.
4. En el perfil clásico, usar doble salto y avance para volar, clic para golpear, C para cargar ki, Q para Kamehameha, G para transformarse y R para Genki Dama. Para filmar el disparo desde otro ángulo, separar la dirección de tiro del movimiento de la cámara. En la toma de la Genki Dama se cargó durante 7,2 s cerca de (230, 4, 0) y se apuntó hacia la ladera en dirección (0, −0.206, −1).
5. En esta prueba se prepararon las siete esferas en el servidor de Studio y se mantuvo H junto al altar (70, 4, 78). Para el Ozaru se usaron los controles de prueba de GranMono, `ForzarMono = true` y `MonoAtaque = "boca"`. Acercarse desde el sur del desierto, hacia (20, 5, −1016), y soltar el Kamehameha apuntando a la boca durante la carga del jefe. Las escenas muestran las mecánicas del motor con condiciones preparadas para rodaje.

## Montaje y entrega

- Mantener una narrativa legible sin audio. Usar una frase breve por acción y cambiar de encuadre al pasar de la carga al disparo. Reservar la pausa sin texto para el logo final. Coordinar el ritmo de los cortes con la música.
- Usar solo la música instrumental épica original de [orquesta.wav](orquesta.wav). La pista crece desde las cuerdas y los metales hasta el clímax de percusión orquestal. Excluir el audio de Studio, voces, ruidos y efectos añadidos. Las 14 grabaciones de [fuentes](fuentes) se guardaron sin audio y sin recodificar la imagen.
- Entregar el MP4 directamente. Esta edición utiliza H.264, 16:9, 1920 × 1080, 60 fps y AAC estéreo a 48 kHz. Las capturas de 1616 × 784 rondan los 24 fps. Se respeta el ancho completo con bandas horizontales y se repiten fotogramas para la salida a 60 fps. En futuras sesiones, priorizar la captura nativa a 60 fps si el equipo lo permite.
- [final.py](final.py) contiene el montaje. Cada entrada de `cuts` indica segundo de entrada en el tráiler, nombre de toma, segundo de origen y velocidad opcional. El guion distingue cámara libre y juego. [mensajes.ass](mensajes.ass) contiene los textos y [escenas.txt](escenas.txt) los capítulos. El script regenera esos archivos y el guion. Editar las llamadas `line` y `cue` del script para preservar cambios. Para una copia sin rótulos, omitir el filtro `ass` y cambiar el nombre de salida.

## Reproducir el montaje

Desde la raíz del repositorio, con Git LFS y Python 3.13, ejecutar los siguientes comandos. La edición se hizo en Windows con Impact y Segoe UI. El render reemplaza el MP4 local, así que conservar una copia si se comparan versiones.

```powershell
git lfs install --local
git lfs pull --include="trailer/*,trailer/fuentes/*"
python -m pip install imageio-ffmpeg==0.8.2 numpy==2.3.3 opencv-python
python trailer/final.py
python trailer/revisar_final.py
```

Verificar 5400 fotogramas, 90 s, ocho capítulos y audio sin saturación. Revisar el menú, la diagonal del Kamehameha, los dos rayos del duelo, el impacto de la Genki Dama y el último fotograma. Antes de subir cambios, comprobar `git lfs ls-files` y excluir borradores, pistas de prueba, rutas temporales y cambios ajenos.
