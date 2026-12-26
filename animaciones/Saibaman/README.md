# Saibaman

![Saibaman durante el salto en ShenKai DB](Roblox.jpg)

Abre [ShenKai DB v800](../../juego/ShenKai%20DB%20v800.rbxl) en Roblox Studio y pulsa **Probar**. Los dos Saibaman de entrenamiento aparecen al iniciar el servidor. Pasean cerca de su punto y solo contraatacan cuando un jugador les quita vida.

## Configuración

Cada pieza `SpawnEnemigo` de `Workspace.Entrenamiento` controla un Saibaman. Duplica una pieza y muévela al suelo para añadir otro. El atributo `RespawnSeconds` indica cuántos segundos pasan desde la derrota hasta la reaparición. El valor predeterminado es 8.

La plantilla `ServerStorage.Plantillas.Saibaman` mide 4,2 studs. El servidor ajusta cada ejemplar a 3,4 studs y le asigna 180 puntos de vida. Cada punto de daño aporta 1 XP base. Al derrotarlo se reparten otras 150 XP según el daño de cada jugador.

## Modelo y animaciones

- [Blender editable](Saibaman.blend) a 24 fps. Usa Alt + P en la línea de tiempo para salir de la previsualización de Idle y recorrer los marcadores.
- [GLB de trabajo](Saibaman.glb) con 19.720 triángulos y 15 huesos. La versión de Studio incorpora la corrección del movimiento de la raíz y las prioridades de los clips. Para jugar, usa el modelo de la versión 800.
- [Vistas y detalles](Partes.png) y [lámina de movimientos](Animaciones.png).

| Recurso de Roblox | ID | Versión |
|---|---|---|
| Modelo | `115188543065591` | 2 |
| Malla | `82337474088009` | 1 |
| Textura | `85207801382670` | 1 |

| Movimiento | Fotogramas en Blender | ID de Roblox · v2 | Bucle |
|---|---|---|---|
| Idle | 1–72 | `106434946852535` | Sí |
| Carrera | 74–97 | `106986196293878` | Sí |
| Salto | 99–134 | `99986316605343` | No |
| Zarpazo | 136–171 | `115206717567354` | No |
| Deslizamiento | 173–208 | `110862536607940` | No |
| Agarre | 210–251 | `123212598466628` | No |

El [módulo del Saibaman](../../scripts/juego%20principal/ServerScriptService/SaibamanNPC.luau) controla el movimiento y los ataques. [NPCs](../../scripts/juego%20principal/ServerScriptService/NPCs.server.luau) gestiona la aparición. [KamehamehaServer](../../scripts/juego%20principal/ServerScriptService/KamehamehaServer.server.luau) identifica al atacante y reparte la experiencia.
