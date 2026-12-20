# Recuperación de la concesión temporal KAMUI

Rama `experiment/eagle-kamui-crash-recovery`. El adaptador PosterBoard de
Eagle renombra el `Library/Caches` de su App Group a
`Caches.eagle-kamui-original` y crea un enlace temporal al contenedor de
PosterBoard. La ruta normal lo revierte al terminar, pero una terminación
abrupta podía dejar el enlace hasta el siguiente ensayo. En ese intervalo,
otras escrituras de caché del mismo App Group podrían dirigirse al objetivo.

`EagleApp.init` ahora solicita una recuperación local antes de la galería. La
llamada usa sólo el App Group efectivo de la firma, `lstat`, `readlink`,
`unlink` y `renamex_np(RENAME_EXCL)`; no consulta clase 7, no consume un token
ni entra en PosterBoard. Sin App Group utilizable, no modifica el sistema. El
mismo helper se ejecuta antes y después de cada concesión KAMUI.

El respaldo debe ser un directorio real. Si `Caches` es un enlace, su objetivo
debe ser exactamente un contenedor de datos de aplicación con UUID bajo
`/var/mobile/Containers/Data/Application` (o su alias `/private`). Si falta el
respaldo, **nunca** se borra un enlace. Un directorio activo, enlace desconocido,
respaldo que no es directorio, `Caches` que es un archivo o colisión durante `renamex_np` se conserva y
bloquea el acceso experimental. La restauración comprueba que el directorio
recuperado tiene el mismo dispositivo e inode que el respaldo.
Si falla la creación del enlace, un fallo adicional al recuperar el directorio
se informa como tal y no se oculta detrás del error inicial.

`verify_kamui_lease_recovery.py` compila y ejecuta el helper real sobre
directorios temporales. Cubre terminación después del enlace, terminación
entre renombrar y enlazar, segunda apertura idempotente, enlace ajeno sin
respaldo, archivo en `Caches`, enlace ajeno con respaldo, descendiente inválido de PosterBoard,
conflicto con un nuevo `Caches`, respaldo que es enlace, ausencia de ambos y
reemplazo concurrente inyectado antes del rename exclusivo. Además comprueba
sintaxis `arm64e`, AddressSanitizer, UndefinedBehaviorSanitizer y que el arranque
invoca la recuperación. Los verificadores
previos de diagnóstico, ruta, seguridad y restauración de `.tendies` pasaron.

La ubicación reservada del respaldo y el objetivo con UUID son la evidencia
de propiedad disponible: las versiones anteriores no escribían un marcador
único de concesión. La comparación de inode antes de `unlink` reduce errores,
pero no elimina una carrera con otro proceso que comparta el App Group entre
esa comprobación y el borrado. La restauración real tras una interrupción y la
firma App Group aún necesitan prueba en iPhone. Este cambio no valida que KAMUI
funcione en iOS 26.1+ ni modifica Prepare, Dock o Island.

## Revisión del 20 de diciembre de 2026

La búsqueda de PosterBoard ya no usa un candidato guardado en preferencias si
su ruta no es exactamente un contenedor de datos de aplicación con UUID. El
mismo control se ejecuta al inicio de cada concesión, antes de mover el
`Caches` original del App Group. Así una preferencia corrupta no puede dejar
un enlace que la recuperación se niegue después a retirar. La búsqueda
tampoco acepta un candidato solo por haber visto su metadata: exige que la
concesión **y su limpieza** hayan terminado correctamente.

El helper de recuperación se probó con rutas válidas, ajenas y descendientes,
con AddressSanitizer y UndefinedBehaviorSanitizer. Pasaron las matrices de
ruta experimental y seguridad de importación. La lectura del descriptor en
el selector de Fondos y Restore físico siguen pendientes de una firma App
Group efectiva y un dispositivo de prueba. El recibo actual en UserDefaults
todavía necesita un diseño de diario durable para cubrir fallos de
persistencia; no se alteró la restauración por subconjunto que permite retirar
una copia interrumpida.
