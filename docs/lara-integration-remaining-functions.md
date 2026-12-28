# Lara: conexión de las funciones restantes (sin IPA)

El alcance actual es alcanzar paridad conectando las funciones existentes de
Eagle con la sesión preparada de lara. Prepare no se rehace. El usuario mantiene
la instrucción de no generar más IPA durante esta integración.

Tras la aclaración de conectar lo existente se apartaron las ampliaciones nuevas
de fuentes y la primera propuesta de wallpapers. Después se retomó expresamente
la conexión de Wallpaper. La ruta actual de Wallpaper sí está en las fuentes
activas; los extras nuevos de fuentes siguen como borrador fuera de la app.

## Evidencia recibida y selección de lara

Las pruebas aisladas de kernel, VFS y sandbox aportadas por el usuario están en
verde para seis parejas exactas:

| Máquina | Build | Evidencia de Prepare completo |
| --- | --- | --- |
| `iPhone17,2` | `24B156` | Informe 125 con journal `lara-full-prepare` completado y vídeo Ready |
| `iPhone19,3` | `24A446` | Vídeo con Access is ready y Device prepared |
| `iPhone14,3` | `24B119` | Sólo prueba aislada 2a; Prepare 2b pendiente en este contexto |
| `iPhone19,7` | `24A446` | Sólo prueba aislada 2a; el informe 126 no registra Prepare |
| `iPhone15,5` | `24A446` | Sólo prueba aislada 2a; Prepare 2b pendiente |
| `iPhone14,7` | `24B5099f` | Sólo prueba aislada 2a; Prepare 2b pendiente |

`EagleLaraKernelRoute` utiliza esas seis parejas como bootstrap: pueden intentar
Prepare y obtener su perfil con el actualizador existente. La entrada nativa
sigue exigiendo un perfil exacto firmado válido; la lista no sustituye esa
comprobación. Para otras parejas físicas válidas de iOS 27, la selección sólo
admite lara si `lara_profile_supported(machine, build)` valida el perfil exacto
firmado que ya está en la caché. La selección no descarga perfiles ni aplica
offsets. Se conservan la prioridad de DarkSword y los perfiles exactos de
Terminus. Esta admisión permite un intento, no acredita Prepare ni efectos en
cada modelo/build.

### Informes concretos

- `Eagle-Prepare-Diagnostic-20261227-150835.txt`: Eagle 125,
  `iPhone14,3 / 24B119`, LiveContainer. Contiene tres pruebas 2a completas en la
  sesión actual y fallos anteriores de ncache/calibración. No acredita Prepare
  2b ni estabilidad de todos los intentos en ese contexto.
- `Eagle-Prepare-Diagnostic-20261227-151740.txt`: Eagle 125,
  `iPhone17,2 / 24B156`. Journal `lara-full-prepare` completado y estados de
  preparación listos. No registra `eagle.dock.recipe` ni escritura de la
  preferencia de Island; no prueba el comportamiento de la ruta del build 126.
- `Eagle-Prepare-Diagnostic-20261227-155634.txt`: Eagle 126,
  `iPhone19,7 / 24A446`, app nativa. Contiene registros de 2a con `vfs_init`,
  listado raíz, overwrite temporal, lectura POSIX de ocho bytes y sandbox PASS.
  La cabecera declara `Prepare stage: not attempted in this app session` y no
  hay checkpoint de Prepare. Su selección antigua de Terminus corresponde al
  binario 126 y no representa la selección ampliada de las fuentes actuales.
- La captura de Dock de cinco iconos muestra el rechazo del guard del manager:
  la sesión lara todavía no ofrece esa operación de SpringBoard. No es un fallo
  de Prepare ni prueba de que exista un proveedor visual lara.

## Inventario de conexión

| Función | Situación en las fuentes actuales | Evidencia física |
| --- | --- | --- |
| Prepare | Kernel/perfil/VFS/sandbox por lara; selección mediante perfil exacto firmado en caché y seis bootstrap | Completo en informe de 17,2 y Ready en vídeos de 17,2 y 19,3; en las otras cuatro parejas sólo 2a |
| Card | Flujo existente preservado | El usuario confirma que funciona, sin especificar dispositivo |
| Permisos de archivos | Adaptador lara/APFS con lectura posterior e identidad | Pendiente |
| MobileGestalt | Usa el manager seleccionado y la transacción existente | Pendiente en recursos iOS 27 |
| Liquid Glass | Usa el manager seleccionado, lectura posterior y restauración | Pendiente |
| Hidden Icons | La preferencia usa el manager; el rebuild de bases continúa deshabilitado | Pendiente |
| SystemColor | Usa el manager, baseline y recuperación existentes | Pendiente |
| Fuentes | La ruta anterior usa el manager seleccionado; los extras nuevos de respaldo/Restore siguen en `docs/drafts/lara-fonts/` | Pendiente; no se atribuye Restore nuevo al target activo |
| OTA | Proveedor de configuración por archivos, copia durable y rollback | Pendiente; requiere reinicio |
| Tiempo en Pantalla | Proveedor de configuración por archivos, conserva preferencias y procesos | Pendiente; requiere reinicio |
| File Manager / Custom Overwrite / dirtyZero / VarClean | Las fronteras existentes despachan al manager seleccionado | No se presupone validación física en iOS 27 |
| Passcode | La frontera existente usa archivos del manager; la búsqueda de caché debe validar su destino real | Pendiente |
| Wallpapers | Conexión activa de Galería `.tendies` y Crear con el proveedor PosterBoard de lara preparado; publicación y Restore mediante recibos, identidad y cuarentena | Pruebas locales; acceso a recursos y resultado visible pendientes en los teléfonos |
| Fondo Dock | Ruta de recetas con originales, lectura posterior y rollback | El informe 125 no prueba la ruta 126 |
| Ocultar Island | Preferencia con lectura posterior y rollback; efecto visible iOS 27 sin confirmar | El usuario reporta que no parece funcionar |
| Dock 5/6 iconos y capacidad | Falta conectar una operación de vistas en SpringBoard para lara | Rechazo explícito aportado por el usuario |
| Dock Gallery / Island Gallery / Aura / Live Icons | No hay proveedor visual/control de SpringBoard de lara conectado | No implementado ni validado con lara |
| ASLR y captura legacy | No suministrados por el adaptador lara | No disponibles |

Pasar por el manager no garantiza que cada recurso de iOS 27 conserve su ruta,
formato o comportamiento. La tabla distingue conexión de código, pruebas
simuladas y funcionamiento en los teléfonos; no presenta todas las funciones
como terminadas.

## Wallpaper activo y Restore

La conexión actual se detalla en [lara-wallpaper-prepared-route.md](lara-wallpaper-prepared-route.md).
`EaglePosterBoardAccesses.selected` captura el proveedor lara en MainActor cuando
la ruta es fullPrepare y esa sesión tiene kernel, perfil, VFS y sandbox listos.
Los workers reciben una captura de máquina/build y generación nativa, no el
manager mutable.

Antes de publicar se descubre el contenedor por su metadata y se comprueba el
acceso real de archivos en el destino. Se valida el descriptor, se publica sin
reemplazar un UUID existente y se acepta el resultado sólo tras verificar bytes
e identidad. Restore utiliza el recibo propio, comprueba el objeto y lo mueve
a la recuperación privada de Eagle; no borra recursivamente el contenido.
Las interrupciones y una propiedad incierta se conservan para recuperación.

Galería y Crear utilizan esta conexión activa. Se mantiene la pausa de mutación
de Kamui/worse_query y no se cambia el comportamiento de sus adaptadores ni del
adaptador DarkSword. La prueba local de archivos no acredita que el fondo ya sea
visible en el iPhone: faltan importación desde ambas pantallas y Restore visible
tras relanzar Eagle y preparar una sesión nueva.

## Diagnóstico, estado de compilación y entregas

- El informe identifica proveedor preparado y disponibilidad VFS; la falta de
  un proveedor visual lara se distingue de la admisión legacy de Prepare.
- Ocultar Island registra petición, rechazo, escritura, lectura y recuperación;
  el aviso iOS 27+ no promete un cambio visible por guardar una preferencia.
- La compilación conjunta de Release de las fuentes actuales, con override de
  build 127 y firma desactivada, terminó con `BUILD SUCCEEDED`, incluyendo
  Wallpaper. Conserva los avisos previos; el registro es
  `/private/tmp/eagle-lara-connections-final-build.log`.
- Pasaron ocho verificaciones conjuntas de routing/Prepare/interfaz/diagnóstico/
  Dock/Island/herramientas y la revisión independiente de Wallpaper con su
  verificador de archivos temporales. No acreditan el efecto visible en iOS 27.
- Los 141 archivos protegidos y la instantánea final de 884 archivos bajo
  `EagleSources` conservaron sus hashes durante la compilación. Los IPA 125 y
  126 también conservan los suyos. No se ha generado otro IPA después de la
  instrucción de detener el empaquetado.
- Los extras de Font permanecen como texto/parches fuera del target activo.
  Los borradores antiguos de Wallpaper no sustituyen la integración activa
  documentada arriba.

DarkSword, Terminus, Duo y Card permanecen fuera de los cambios de esta fase.
Las rutas lara no recurren a ellos como fallback para anunciar una operación
aplicada. La conexión visual de SpringBoard sigue siendo un trabajo pendiente.
