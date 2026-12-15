# Retiro individual del caché heredado de Estilos

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/eagle-style-cache-item-retirement-2026-12-14`, desde `935fb37e`.
Este corte afecta el caché de recursos de Estilos; no cambia el motor ni crea
IPA.

## Fallo reproducido en la base

Un proceso ejecutó `remove(url)` mientras un `UserDefaults` de prueba
descartaba la escritura de `eagle.completeStyles.cacheMigration.handled.<key>`.
El recurso dejó de aparecer durante ese proceso por `handledKeys`, pero otro
proceso con las mismas rutas volvió a importar sus bytes desde
`Caches/LaraCompleteStyles`. La prueba de dos procesos pasó en `935fb37e`
solo cuando esperaba ese renacimiento. Otra URL heredada no eliminada sí
debía seguir migrando.

## Contrato implementado

Antes de borrar los archivos actuales de esa URL, `remove(url)` guarda una
marca vacía exclusiva para su SHA-256 en la misma `Application Support` donde
el borrado global ya guarda su marca duradera. Usa `O_EXCL | O_NOFOLLOW`,
permisos `0600`, comprobación de archivo regular, enlace único e identidad
del nombre con el descriptor, y `fsync` del archivo y el directorio. Un
archivo inseguro o un fallo de sincronización devuelve `false` antes de tocar
los archivos actuales. Cada lookup de un recurso sin entrada Eagle consulta
la marca individual después de la global; una marca ilegible bloquea la
importación de esa URL. `store()` sigue aceptando descargas nuevas.

Las marcas individuales tienen un límite de **1024 nombres exactos**. Un
archivo de bloqueo con `fcntl(F_SETLK)` serializa el conteo y la creación
entre procesos que usen este adaptador. Al llegar al límite, la eliminación
de una URL nueva devuelve `false` sin borrar sus archivos; otras URLs Lara
continúan elegibles. El código no instala automáticamente la marca global
en ese caso. `remove(url)` y su wrapper devuelven `Bool` para que un futuro
caller distinga la persistencia del intento. Dos fallbacks actuales de
Passcode y Wallpaper lo llaman cuando un recurso guardado resulta inválido.
Si el retiro falla, registran esa situación y siguen con `forceRefresh: true`:
ese intento descarga bytes nuevos, sin releer Lara. Un refresh correcto puede
aplicarse, pero **no certifica** que el retiro heredado sea duradero; tras una
evicción futura del caché Eagle, esa URL podría requerir el mismo refresh.
Se conserva esta recuperación para no bloquear un estilo por un lock ocupado
o por el límite de marcas individuales.

Si la marca global ya existe por un Vaciar descargas anterior, no se añade
otra marca individual: ese borrado global ya retiró toda importación Lara.
Las marcas se guardan fuera de `Caches`, pero no reemplazan recursos Eagle ni
tocan `ApplicationSupport/LaraCompleteStyles`, que almacena originales para
recuperación.

## Verificación y límites

`python3 scripts/verify_style_resource_cache.py` compila la fuente real del
adaptador con `-strict-concurrency=complete -warnings-as-errors`. Prueba el
proceso que descarta la preferencia y un proceso nuevo: el recurso eliminado
no renace, el no eliminado sigue importándose y una descarga nueva para el
primero se guarda. Un fixture llena los 1024 nombres, verifica el retorno
`false`, la conservación del recurso actual y la elegibilidad de otro legado.
La suite existente cubre borrado global, ocupantes de directorio, symlinks,
migración y protección de archivos vecinos. Otro fixture macOS mantiene el
`F_SETLK` desde un proceso mientras otro intenta eliminar: el segundo recibe
`false`, conserva la descarga actual y puede reintentar cuando se libera el
bloqueo. Otros fixtures rechazan symlinks y hardlinks en el nombre de la
marca individual y en el del archivo de bloqueo sin modificar su destino.
El caso de hardlink usa un archivo vacío con modo `0600` y dos enlaces para
aislar la comprobación de `st_nlink`, aparte del tamaño y los permisos.
`python3 scripts/verify_style_cache_fallback_after_remove.py` extrae y ejecuta
los cuerpos reales de los fallbacks Passcode/Wallpaper: con retiro correcto o
fallido ambos piden bytes nuevos una vez, y el fallo emite un diagnóstico.

La compilación Release para iOS genérico con `ARCHS=arm64e` y firma desactivada
terminó `BUILD SUCCEEDED`; el ejecutable resultante es Mach-O arm64e. Hubo
33 avisos de aislamiento de actor en `EagleDarkSwordPrepareEngine.swift`, ya
presentes fuera de este corte, y ninguno en los archivos modificados.
`verify_active_style_storage.py` pasó 99 casos/etapas,
`verify_style_recovery_storage.py` pasó 48 y
`verify_style_descriptor_removal.py` pasó. Estas pruebas son de fuente y host,
no sustituyen pruebas físicas.

El límite de 1024 es una política de capacidad explícita: permite fallar una
eliminación individual futura, pero evita crecimiento ilimitado y evita
retirar sin aviso todos los recursos Lara. No hay ejecución física de iOS ni
prueba de pérdida de energía. La contienda se verificó entre procesos macOS,
no entre procesos iOS; si el lock falla en un dispositivo, `remove` devuelve
`false` sin borrar.

Una app de prueba temporal en simulador **iPhone 17 Pro, iOS 26.5** comprobó
el primitivo de plataforma: `FileManager` resolvió
`.../Library/Application Support`; `openat` creó un archivo regular allí,
`fsync` del archivo y del directorio devolvieron `0` con `errno=0`, y
`fcntl(F_SETLK)` devolvió `0` con `errno=0`. El simulador temporal se borró.
Esto no ejecuta el flujo Eagle ni demuestra contienda entre dos procesos iOS
o comportamiento físico de iOS 26.0.
