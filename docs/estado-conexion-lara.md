# Estado de la conexión de lara con Eagle

## Prepare y dispositivos comprobados

Prepare no necesita rehacerse. El diagnóstico de `iPhone17,2 / 24B156` confirma
la preparación completa con lara; también hay vídeos de Ready en esa pareja y
en `iPhone19,3 / 24A446`.

El usuario ha aportado pruebas aisladas verdes de kernel, VFS y sandbox para
seis parejas: `iPhone17,2 / 24B156`, `iPhone19,3 / 24A446`,
`iPhone14,3 / 24B119`, `iPhone19,7 / 24A446`, `iPhone15,5 / 24A446` e
`iPhone14,7 / 24B5099f`. En las últimas cuatro no se atribuye una comprobación
física adicional de Prepare completo ni de los efectos.

Las fuentes actuales admiten esas seis parejas como bootstrap para descargar su
perfil exacto firmado e intentar Prepare. Otras parejas físicas válidas de
iOS 27 requieren un perfil exacto firmado ya validado en la caché de lara.
La selección no descarga ni aplica offsets; las etapas de la sesión se siguen
verificando al preparar. Esto no declara soporte general de todos los iPhones,
ni cambia su clasificación de hardware para Island.

El último informe `Eagle-Prepare-Diagnostic-20261227-155634.txt` es de Eagle 126
en `iPhone19,7 / 24A446`. Contiene 2a completa, pero la cabecera dice que no se
intentó Prepare en esa sesión y no hay checkpoint. La ruta Terminus que muestra
pertenece al binario anterior a la ampliación actual de la selección de lara.

## Funciones existentes de archivos

MobileGestalt, Liquid Glass, Hidden Icons, SystemColor, fuentes, File Manager,
Custom Overwrite y otras fronteras de archivos ya pasan por el manager elegido
por Prepare. Sus nombres internos `legacy` no significan que siempre llamen a
DarkSword. El usuario confirma Card funcionando con lara; Card se conserva.
Pasar por el manager no garantiza que cada recurso de iOS 27 conserve su formato,
ruta o comportamiento: se debe comprobar su destino real.

Se añadió conexión para permisos de archivos de lara y configuración OTA/Tiempo
en Pantalla mediante archivos. Se conservan las comprobaciones de lectura,
identidad y recuperación. Esas conexiones tienen pruebas locales y aún necesitan
comprobación en los teléfonos.

## Wallpaper retomado y activo

El usuario aclaró que busca paridad conectando lo existente. Tras apartar las
ampliaciones iniciales, se retomó Wallpaper. La galería `.tendies` y Crear ahora
utilizan un proveedor de PosterBoard de lara capturado de una sesión fullPrepare
lista, con máquina/build y generación nativa fijados antes del worker.

La ruta descubre el contenedor y prueba el acceso real de archivos. Publicación
y Restore comprueban contenido e identidad mediante recibos propios. Restore
conserva el objeto retirado en la recuperación privada de Eagle; no ejecuta un
borrado recursivo. La pausa de mutación de Kamui/worse_query se mantiene y los
adaptadores existentes conservan su comportamiento.

Las pruebas locales cubren archivos propios temporales, aislamiento entre
MainActor y worker, publicación, restauración, carreras e interrupciones.
Falta comprobar los recursos actuales de PosterBoard y el resultado visible de
Galería, Crear y Restore en los teléfonos, también después de relanzar y preparar
otra sesión. Los detalles están en [lara-wallpaper-prepared-route.md](lara-wallpaper-prepared-route.md).

## Conexión visual de SpringBoard pendiente

Dock de cinco/seis iconos, Dock Gallery, Island Gallery, Aura, Live Icons y las
operaciones similares de vistas necesitan una sesión de SpringBoard del
proveedor seleccionado. El código visual existe en Eagle, pero no está conectado
a una sesión funcional de lara en esta copia. Prepare verde acredita las etapas
de acceso; no acredita esa conexión adicional.

La captura del usuario muestra el rechazo explícito de esta conexión. No se ha
retirado el rechazo para declarar una operación aplicada sin ejecutarla. Esta
parte de la paridad sigue sin resolverse.

## Ocultar Dock e Island

La ruta de archivos para ocultar/restaurar el fondo del Dock se conectó a lara
con copias y lectura posterior. El informe 125 no registra su intento y es
anterior a esa conexión. No se presupone una prueba física completa de esa ruta.

Ocultar Island usa una preferencia: guardar y leer su valor no demuestra que
iOS 27 la aplique. El usuario informa que no parece funcionar. Se añadieron
registros de acceso, escritura, lectura y efecto posterior, y se retiró el aviso
que prometía el cambio visible en iOS 27.

## Borradores y compilaciones

Los extras nuevos de respaldo/Restore de fuentes siguen en
`docs/drafts/lara-fonts/`, fuera del target activo. La ruta Font anterior se
conserva. Los borradores históricos de Wallpaper también permanecen como
referencia, pero la conexión activa de Wallpaper descrita arriba ya forma parte
de las fuentes de Eagle.

La compilación conjunta actual de Release, con override de build 127 y firma
desactivada, terminó con `BUILD SUCCEEDED`, incluyendo Wallpaper y las últimas
correcciones de selección e interfaz. Conserva avisos previos de concurrencia,
una variable sin usar y extracción de metadata de AppIntents. Registro local:
`/private/tmp/eagle-lara-connections-final-build.log`.

Pasaron las ocho verificaciones conjuntas de selección lara, adaptador Prepare,
ocupación y admisión de la vista, diagnóstico de soporte, fondo Dock, aviso de
Island y dispatch de herramientas legacy. La revisión independiente de Wallpaper
no encontró defectos críticos y su verificador de archivos temporales pasó.
Los 141 hashes protegidos y los 884 archivos de la instantánea final de
`EagleSources` permanecieron iguales durante la compilación.

No se generó otro IPA tras la instrucción del usuario de detener el empaquetado.
Los IPA 125 y 126 conservan sus hashes. DarkSword, Terminus, Duo y Card se
mantuvieron intactos durante esta fase. La prueba física de las conexiones
nuevas y la conexión visual pendiente impiden presentar toda la paridad como
terminada.
