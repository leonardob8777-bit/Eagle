# XPF con descriptor verificado: estudio de factibilidad

## Estado comprobado en Eagle

Eagle distribuye `EagleSources/lib/libxpf.dylib` como Mach-O universal `arm64` y
`arm64e` (SHA-256 `e87d0469bc542e1403531cf7d4f027335d514882c78b5a80cb750c5e6f310a30`).
El encabezado local solo declara `xpf_start_with_kernel_path(const char *)`;
el binario exporta esa entrada y no exporta una entrada por descriptor. La
desensambladura y la [caracterización de sustitución de pathname](eagle-kernelcache-restart-journal-design-2026-12-14.md)
confirman que la biblioteca vuelve a abrir el nombre con `open`, seguido de
`fstat` y `mmap`. Por tanto, las comprobaciones de inode hechas en Eagle antes
y después de XPF no identifican necesariamente el archivo que XPF abrió en el
intervalo.

Hay **cuatro llamadas directas** en el código: `verifykernoffsets`,
`resolvekernoffsets` y `getmacprocenforceoff` en `offsets.m`, más `init_offsets`
en `utils.m`. Las dos primeras funciones nombradas `verifykernoffsets` y
`getmacprocenforceoff` no tienen llamadores actuales dentro de `EagleSources`,
pero siguen siendo entradas compiladas. `init_offsets` sí se ejecuta al abrir
la app y puede iniciar XPF antes de `emergencyfix...`; la migración tiene que
cubrir esa ruta además de Prepare y la importación. XPF usa un estado global
`gXPF`; `xpf_stop` cierra su descriptor y libera mappings. La auditoría
encontró que `init_offsets` obtenía `t1sz_boot` y salía sin cerrar XPF; luego
`emergencyfix...` podía llamar a `resolvekernoffsets` y abrir XPF otra vez
sobre el estado global. El cambio acotado de esta rama llama a `xpf_stop`
después de obtener `t1sz_boot`. Los fixtures con la función real comprueban
inicios/cierres equilibrados en apariciones repetidas. Esto evita esa ruta de
fuga de FD, mapping y descompresión en el caso exitoso; no mide consumo en
iPhone ni corrige todas las salidas de error de la biblioteca. El XPF histórico
tiene retornos de error posteriores a `open`/`mmap` sin llamar a `xpf_stop`;
la desensambladura del binario incluido tampoco muestra una llamada interna
a `xpf_stop` en esa entrada. La ruta de fallo de `init_offsets` sigue
pendiente de una revisión de limpieza de estado parcial de XPF.

## Fuente y permisos

La revisión anterior a la ampliación SPTM/TXM de XPF, commit
[`ae75f785`](https://github.com/opa334/XPF/tree/ae75f785408f0ed9a7d8bdaa677023c9573fde90)
del 5 de febrero de 2026, declara la misma firma de un argumento en su
[encabezado](https://github.com/opa334/XPF/blob/ae75f785408f0ed9a7d8bdaa677023c9573fde90/src/xpf.h)
y abre el pathname en su
[implementación](https://github.com/opa334/XPF/blob/ae75f785408f0ed9a7d8bdaa677023c9573fde90/src/xpf.c).
El encabezado de Eagle difiere de ese archivo solo en las rutas de inclusión
de ChOma y un helper inline local. Es una base razonable para **estudiar** un
fork, pero esa semejanza no demuestra que el dylib incluido se haya compilado
desde ese commit: falta una procedencia reproducible del binario y paridad de
símbolos y resultados.

Esa revisión declara [licencia MIT para XPF](https://github.com/opa334/XPF/blob/ae75f785408f0ed9a7d8bdaa677023c9573fde90/LICENSE.md)
y su [submódulo](https://github.com/opa334/XPF/blob/ae75f785408f0ed9a7d8bdaa677023c9573fde90/.gitmodules)
fija ChOma en `b1a4f2de`, con
[licencia MIT en ese commit](https://github.com/opa334/ChOma/blob/b1a4f2debf2aff70edc2825c5cfbd05926d7fc18/LICENSE).
La rama principal actual de XPF cambió la firma a tres pathname y añadió
`img4lib` en [sus submódulos](https://github.com/opa334/XPF/blob/main/.gitmodules);
no es un reemplazo binario directo. No se identificó una licencia expresa en
el [árbol visible de img4lib](https://github.com/xerub/img4lib), por lo que
habría que resolver esa procedencia antes de incorporar la rama actual. La
mera visibilidad del repositorio no concede permiso para redistribuir sus
componentes.

## Ruta técnica candidata

La opción más estrecha es crear **fuera de Eagle**, desde la revisión histórica
de XPF, una entrada adicional `xpf_start_with_kernel_fd(int fd)`. Debe duplicar
el descriptor recibido con cierre al ejecutar, validar el duplicado con
`fstat` (archivo regular, un enlace y tamaño acotado) y usar **ese
mismo duplicado** para `mmap`. El llamador conserva su descriptor; XPF posee y
cierra solo el duplicado. La inicialización común debe cubrir todos los
retornos de error con `munmap`, liberación de la descompresión y `close`, y
dejar `gXPF` en un estado reutilizable. La entrada antigua por pathname puede
permanecer para comparar resultados durante la transición. Esta API elimina
la sustitución **del nombre** entre el preflight de Eagle y la apertura de XPF.

Un descriptor por sí solo no congela bytes modificados *in place* en el mismo
inode. Antes de afirmar que los offsets proceden de una imagen estable hace
falta una instantánea privada o un mecanismo demostrado de inmutabilidad,
además de comprobar que la imagen corresponde a la build del dispositivo.
Una copia física de la captura añade hasta **1 GiB** de almacenamiento al
límite actual de 1 GiB por archivo, encima del activo y del backup que pueden
coexistir. `mmap(MAP_PRIVATE)` reserva espacio virtual y la descompresión de
XPF añade presión de memoria separada. Una clonación CoW en APFS podría bajar
el coste inicial, pero su disponibilidad, semántica y uso real en iPhone no
fueron verificados. La ubicación candidata para una instantánea interna es
`Library/Application Support`, no `Documents`, con nombre exclusivo, límite
de espacio, limpieza selectiva y recibo durable.

Pasar `"/dev/fd/N"` al dylib actual **no es una salida para iOS**:
[Apple Developer Technical Support](https://developer.apple.com/forums/thread/703972)
indica que `/dev/fd` no está disponible en iOS ni para apps con sandbox. Esta
es una afirmación externa; no se probó en un iPhone Eagle.

## Pruebas antes de cambiar el dylib

1. Fijar el commit, submódulos y avisos de licencia; construir el fork
   reproduciblemente para `arm64e`, conservar el dylib original y comparar
   exportaciones y resultados sobre imágenes de control de iOS 18 y 26.
2. Probar el mismo archivo abierto por descriptor mientras otro escritor
   ejecuta A→B→A, symlink y hardlink en el pathname. XPF debe mapear el inode
   del descriptor, no B. Inyectar errores de `dup`, `fstat`, `mmap`, formato,
   truncado y descompresión; verificar cierre exacto y reintento.
3. Probar instantánea o inmutabilidad con cambios *in place*, límite de
   almacenamiento, memoria máxima, cierre brusco y reinicio. Un resultado
   en macOS o simulador no prueba APFS ni presión real en iPhone.
4. Migrar y verificar las cuatro llamadas, incluido el orden de arranque y
   la reserva `EagleKernelCacheOperation`; compilar las variantes públicas y
   de laboratorio para `arm64e`, revisar firmado y dependencia embebida.
5. En dispositivos físicos, comparar offsets, Prepare, restauración y
   consumo de memoria/almacenamiento para cada modelo y build admitidos.

No se cambió el motor, el binario, la admisión de iOS ni las rutas de usuario
en este estudio. Una API de descriptor de XPF resolvería la carrera del
pathname, no la independencia completa de DarkSword ni el renderer de iOS 26.
