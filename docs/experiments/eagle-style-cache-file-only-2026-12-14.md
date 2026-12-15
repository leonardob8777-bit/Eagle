# Retirada de recursos de caché sin borrado recursivo

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/eagle-style-cache-file-only-2026-12-14`, desde `1f37f3f1`.
El cambio afecta únicamente a `EagleStyleResourceCache.remove(_:)`; conserva
la lectura verificada, importación de la caché heredada, Store y `clear()`.

## Fallo reproducido y cambio

`remove(_:)` retiraba los nombres `.entry`, `.resource` y `.sha256` mediante
`FileManager.removeItem`. Si un nombre contenía un directorio en vez del
archivo de caché previsto, ese método borraba recursivamente su contenido.
El nuevo caso de `verify_style_resource_cache.swift` colocó un archivo ajeno
en cada uno de esos tres directorios y falló en la base con `SIGTRAP`: el
primer `foreign.txt` ya no existía tras `remove(_:)`.

La retirada abre el directorio propio de caché con
`O_DIRECTORY|O_NOFOLLOW`, conserva ese descriptor y llama a `unlinkat(..., 0)`
para los tres nombres derivados del SHA-256 de la URL. `unlinkat` puede quitar
un archivo o un enlace en ese directorio, pero no desciende dentro de un
directorio que aparezca bajo uno de los nombres. El marcador de recurso
retirado conserva el comportamiento de no reimportar una copia Lara antigua.

La prueba corregida pasó 24 casos, incluidos importación heredada, pares
dañados, escritura/lectura de la nueva entrada, retirada, borrado global y
recarga entre procesos. La compilación iOS Release arm64e sin firma se
verifica por separado. No se ejecutó la galería en un iPhone ni se generó
IPA.

Esta corrección acota `remove(_:)`. `clear()` sigue retirando el directorio
administrado completo; una sustitución concurrente del propio directorio
antes de abrirlo tampoco queda autenticada por este cambio. No se atribuye
una protección general frente a un proceso que controle la carpeta de Caches.
