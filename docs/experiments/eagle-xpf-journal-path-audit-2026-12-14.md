# XPF, instantánea privada y diario de reinicio: puerta de integración

Fecha: 14 de diciembre de 2026. Rama aislada:
`experiment/eagle-kcache-journal-path-2026-12-14`, desde `c6965a31`.
No se enlazó código nuevo en Eagle, no se sustituyó `libxpf.dylib` y no se
generó IPA. Este informe continúa el [laboratorio de clonación existente](eagle-xpf-fd-snapshot-lab-2026-12-14.md)
y el [diseño del diario](eagle-kernelcache-restart-journal-design-2026-12-14.md).

## Qué se pudo comprobar

El binario distribuido por Eagle exporta `gXPF`,
`xpf_start_with_kernel_path` y `xpf_stop`. El encabezado local coloca
`kernelFd` al principio de `gXPF`. Eso permitiría, **después de un retorno
satisfactorio**, comparar `fstat(gXPF.kernelFd)` con el descriptor de una
instantánea privada y rechazar un resultado procedente de otro inode. No
protege el parser antes del retorno: la implementación de XPF hace `open`,
`fstat`, `mmap` y empieza a interpretar los bytes antes de que Eagle pueda
examinar ese descriptor. Por eso no basta añadir un `fstat` posterior al
pathname compartido de Documents.

La ruta candidata con el binario actual es clonar desde el descriptor
validado mediante `fclonefileat` a un nombre exclusivo en Library privada,
usar ese nombre como entrada XPF y comparar el descriptor retenido por XPF
con el descriptor de la instantánea antes de guardar offsets. La clonación
desde el FD evita que un reemplazo A→B→A del nombre compartido cambie el
origen. El nombre privado y la reserva de operación reducen la exposición
durante el `open` de XPF; aún requieren una prueba en iPhone y un recibo
durable para el cierre inesperado. Una escritura *in place* del origen no
debe modificar la instantánea si CoW funciona como en el laboratorio macOS.

## Reconstrucción histórica y permisos

Se clonó fuera del repositorio de Eagle el commit XPF
[`ae75f785408f0ed9a7d8bdaa677023c9573fde90`](https://github.com/opa334/XPF/tree/ae75f785408f0ed9a7d8bdaa677023c9573fde90)
con el submódulo ChOma fijado en
[`b1a4f2debf2aff70edc2825c5cfbd05926d7fc18`](https://github.com/opa334/ChOma/tree/b1a4f2debf2aff70edc2825c5cfbd05926d7fc18).
`make output/ios/libxpf.dylib` generó arm64 y arm64e con el SDK iPhoneOS
26.5. La comparación `nm -gU -arch arm64e` dio **293/293 exportaciones
iguales**, incluidas `gXPF` y las funciones XPF. Ambos arm64e tienen tamaños
de segmentos `__TEXT=147456`, `__DATA=16384`, `others=65536`.

Eso demuestra similitud de ABI exportada, no procedencia ni paridad funcional.
El binario de Eagle tiene SHA-256
`e87d0469bc542e1403531cf7d4f027335d514882c78b5a80cb750c5e6f310a30`,
SDK 26.0 e install name `@executable_path/Frameworks/libxpf.dylib`.
La reconstrucción produjo SHA-256
`d86db87b2804deff9126ac8d6242d9cef2d5ff9191fc4681e21d48a6e3b98d44`,
SDK 26.5 e install name `@loader_path/libxpf.dylib`. No se compararon offsets
sobre la misma imagen real ni se probó el dylib reconstruido en iPhone.
No se reemplazará el binario incluido basándose solo en la paridad de símbolos.

El [archivo LICENSE.md de XPF](https://github.com/opa334/XPF/blob/ae75f785408f0ed9a7d8bdaa677023c9573fde90/LICENSE.md)
declara MIT. Sin embargo,
[`src/decompress.c`](https://github.com/opa334/XPF/blob/ae75f785408f0ed9a7d8bdaa677023c9573fde90/src/decompress.c)
se atribuye a `golb` y declara Apache-2.0 con
[`src/decompress.LICENSE`](https://github.com/opa334/XPF/blob/ae75f785408f0ed9a7d8bdaa677023c9573fde90/src/decompress.LICENSE).
El [submódulo ChOma](https://github.com/opa334/ChOma/blob/b1a4f2debf2aff70edc2825c5cfbd05926d7fc18/LICENSE)
declara MIT, pero sus cabeceras `CachePatching.h`,
[`dyld_cache_format.h`](https://github.com/opa334/ChOma/blob/b1a4f2debf2aff70edc2825c5cfbd05926d7fc18/src/dyld_cache_format.h)
y `fixup-chains.h` llevan avisos Apple Public Source License 2.0. La
reconstrucción compila `DyldSharedCache.c`, que incluye esas cabeceras.
Cualquier fork distribuido debe conservar y revisar los avisos de todas estas
capas; la licencia MIT de la raíz no describe por sí sola todo el artefacto.
No se copió ninguno de esos archivos a Eagle en esta rama.

## Probe de dispositivo, separado de la app

`python3 scripts/lab_xpf_fd_snapshot_device_probe.py` compila
`scripts/fixtures/xpf_fd_snapshot_device_probe.c` como ejecutable macOS y
como objeto iPhoneOS arm64e con deployment target 16.0. En macOS el probe
crea un directorio temporal privado, escribe A, abre un descriptor de solo
lectura, clona desde ese FD, verifica `dev+ino` distinto y bytes iguales,
ejecuta A→B→A sobre el nombre del origen, modifica A *in place*, confirma que
la instantánea aún contiene A, sincroniza archivo y directorios y elimina
solo sus archivos conocidos. Informa cada errno y deja `-1` en fases no
alcanzadas. El 14 de diciembre los campos de errno fueron cero, las tres
comprobaciones booleanas verdaderas y no quedaron archivos temporales.

La compilación iPhoneOS produjo un objeto Mach-O arm64e sin errores. **No se
ejecutó en iPhone**, ni se incorporó a una app. Para probarlo físicamente se
necesita un harness opt-in dentro del contenedor de la app que llame a
`eagle_xpf_snapshot_device_probe(<ruta Library>, <salida>)`; el código no
abre kernelcache ni XPF. Se deben registrar al menos iOS 16, 18 y 26, volumen,
espacio libre y los errno de `fclonefileat`, `fsync` y limpieza. El probe usa
bytes diminutos: no mide el coste de una imagen real de hasta 1 GiB.

## Diario necesario antes de tocar Prepare

El diario debe existir **antes** de aparcar/publicar el kernelcache y antes
de `init_offsets()` al reiniciar. Un registro `pending` debe ligar operación,
modelo/build, identidad del activo, backup y, cuando exista, instantánea
privada; debe escribirse en un archivo acotado con descriptor exclusivo,
`fsync`, rename y sincronización del directorio. Al terminar XPF, la fase
`validated` solo se escribe si el FD que XPF retuvo coincide con la
instantánea, la identidad de la imagen se contrastó con el kernel de la build
actual, y activo/backup siguen siendo los objetos esperados. El backup puede
quedar legítimamente junto a `validated` si falla su eliminación. Un reinicio
con ese recibo exacto debe permitir el activo validado y preservar el backup.

Si falta el diario en una instalación anterior y hay backup, no hay evidencia
para llamarlo fallido ni validado. La migración debe preservar ambos archivos
y ofrecer revalidación del **activo** desde una instantánea privada con
identidad de kernel contrastada, sin atribuir propiedad del backup ni borrarlo
automáticamente. Esa ruta mantiene abiertas las funciones para usuarios con
un backup anterior correcto una vez demostrado el validador; no convierte
un backup desconocido en recibo de restauración. La importación manual debe
seguir el mismo protocolo. En un fallo de clonación, espacio o sincronización,
la operación nueva no debe mutar activo/backup; un fallback de copia acotada
desde el mismo FD requeriría presupuesto de almacenamiento y batería probado.

La limpieza de una instantánea tras un cierre necesita un recibo propio con
`dev+ino` del directorio y archivo. Solo se elimina el ocupante cuyo nombre
e identidad coinciden; si hay sustitución o corrupción, se conserva para
diagnóstico. El probe actual comprueba limpieza en una ejecución normal, no
recuperación tras un cierre. El retorno exitoso de `fsync` en macOS tampoco
establece por sí solo la durabilidad frente a pérdida de energía en iPhone.

## Puerta pendiente

1. Ejecutar el probe opt-in en iPhone con iOS 16, 18 y 26, incluyendo falta
   de espacio y cierre durante la clonación; verificar restauración y coste
   real con un kernelcache del tamaño admitido.
2. Probar que XPF abre la instantánea esperada y que su versión de kernel
   corresponde al dispositivo; el `fstat` posterior debe ocurrir antes de
   persistir offsets. La comprobación posterior no sustituye la protección
   del parser durante `open`/`mmap`.
3. Implementar y ensayar el diario con cortes inyectados en cada transición,
   más migración de backups legados sin borrado ni bloqueo permanente.
4. Solo si se necesita cambiar XPF: fijar todas las licencias y avisos,
   reproducir ABI y comparar offsets/resultados de las mismas imágenes de
   iOS 18 y 26, seguidos de validación física. La reconstrucción actual no
   cumple aún esa puerta.

El bloqueo de hoy es **evidencia física y paridad de resultados**, no la
ausencia de una posible arquitectura. Activar el diario o cambiar el dylib
ahora podría impedir el uso de un backup válido o atribuir offsets a una
imagen que XPF no leyó.

Una [prueba posterior de la interfaz histórica](eagle-xpf-shipped-input-contract-2026-12-14.md)
ejecuta `xpf_start_with_kernel_path` en macOS sobre un Mach-O sintético y
verifica el FD retenido en los casos normal, A→B→A y clon privado. El dylib
iOS empaquetado se examina y se enlaza, pero no puede ejecutarse en macOS;
el resultado no cierra esta puerta de integración.
