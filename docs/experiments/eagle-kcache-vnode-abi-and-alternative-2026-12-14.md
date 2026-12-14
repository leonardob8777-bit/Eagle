# Kernelcache: retención vnode y alternativa de descarga

Auditoría aislada en `experiment/eagle-kcache-vnode-receipt`, desde
`integration/eagle-stability-2026-12-13` (`56a95cae`). No cambia el capturador
ni la admisión de versiones. No hubo lectura ni mutación en un iPhone.

## Qué garantiza XNU y qué no demuestra este árbol

Las [KPI de vnode de XNU `xnu-12377.1.9`](https://github.com/apple-oss-distributions/xnu/blob/xnu-12377.1.9/bsd/sys/vnode.h#L1659-L1755)
explican que `vnode_get()` adquiere un iocount pero **no confirma la identidad**
de un puntero que pudo reciclarse. `vnode_getwithvid()` comprueba `v_id`,
registrado mientras ya existía un iocount. `vnode_getwithref()` requiere un
usecount previo; `vnode_ref()` requiere una referencia válida, y sus parejas
son `vnode_put()` y `vnode_rele()`. El código público de
[`vfs_subr.c`](https://github.com/apple-oss-distributions/xnu/blob/xnu-12377.1.9/bsd/vfs/vfs_subr.c#L6313-L6476)
toma el lock del vnode antes de cambiar los contadores. La
[estructura interna](https://github.com/apple-oss-distributions/xnu/blob/xnu-12377.1.9/bsd/sys/vnode_internal.h#L159-L209)
protege `v_ncchildren` y `v_nclinks` con el lock global de namecache y el
resto, incluido `v_data`, con el lock del vnode. Las mismas funciones y campos
aparecen en el tag público [`xnu-11417.140.69`](https://github.com/apple-oss-distributions/xnu/blob/xnu-11417.140.69/bsd/sys/vnode.h#L1659-L1755),
pero eso no fija sus direcciones ni el layout de una build iOS concreta.

El tag `xnu-12377.1.9` pertenece a la
[distribución pública de macOS 26.0](https://github.com/apple-oss-distributions/distribution-macOS/blob/main/release.json).
La [lista pública de iOS 26.0](https://github.com/apple-oss-distributions/distribution-iOS/blob/main/release.json)
no incluye XNU. Por ello la semejanza de fuentes **no valida** el ABI, PAC,
símbolos, offsets o vida de referencias de un iPhone con iOS 26.0. Tampoco
se ha mapeado `xnu-11417.140.69` a la build de iOS 18.6.2 mencionada por
el usuario.

| Prueba necesaria | Estado en Eagle `56a95cae` | Consecuencia |
| --- | --- | --- |
| Identidad de ambos vnodes durante lookup | `vnodebyopen()` cierra el FD antes de devolver el puntero; `vn_childvnode()` recorre namecache sin su lock ni referencia. | Una dirección que fue válida puede reciclarse antes de `v_data`, copia o restore. |
| Retención por API de kernel | No hay `kcall` ni backend de `vnode_getwithvid`/`vnode_ref`/`vnode_put`; no existe `off_vnode_v_id` en `offsets.m`. | No se puede demostrar pin/liberación con los offsets actuales. Incrementar `v_iocount` o `v_usecount` por KRW violaría el contrato de locks. |
| Destino y origen | Mantener abierto `RestoreVersion.plist` podría proteger el destino, pero el kernelcache de origen puede necesitar el fallback de namecache porque la apertura falla. | Un FD de destino no retiene ambos vnodes ni mantiene vivo el `v_data` de origen. |
| Escritura y restauración | `vn_fileredirect()` usa `ds_kread64()` con cero ambiguo y `ds_kwrite64()` sin resultado. `vn_fileunredirect()` devuelve éxito siempre. | `Bool` no distingue rechazo limpio de estado del kernel incierto. Incluso `ds_kwrite64_checked_compare()` reescribe un bloque de 32 bytes y no es CAS atómico. |
| Layout y dirección de las KPI | Hay offsets fijos para `v_data` y contadores en tres grupos de `offsets.m`, pero no resolución por build de `v_id`, funciones KPI, ni entrada de llamada al kernel. | No se puede trasladar la semántica de XNU público a código ejecutable en cada build admitida. |

La retención sería necesaria pero no suficiente: un `v_data` sobreescrito
por KRW sigue saltando los locks e invariantes de VFS y APFS. La futura
solución debe probar también la semántica de esa mutación y su restauración
bajo la build real, o evitar el redirect por completo.

## Secuencia actual y pérdida del recibo

Después del límite de captura de 1 GiB, `fetchkcache()` redirige el vnode,
abre la fuente y copia a staging; sólo cuando staging tiene tamaño, `fsync` y
magic IMG4 aceptables, `beforePublish` mueve el cache activo a
`.eagle-previous` y publica el nuevo. Esto conserva el activo si falla la
copia por tamaño o E/S. Si falla el park o el rename después, puede quedar
el activo ausente y el backup aparcado; el `Bool` no identifica el estado
exacto. En éxito, `discardBackup()` ocurre **antes** de que los `defer`
cierren la fuente y llamen a `vn_fileunredirect()`. Ese restore devuelve
`true` incondicional y su valor se ignora. Los tres llamadores hacen
`fetchkcache() && dlkcache()`, por lo que XPF corre **después** de perder el
backup. `EagleKernelCacheOperation` serializa los llamadores de archivo/XPF,
pero no es una reserva completa del backend nativo.

`resolvekernoffsets()` recibe la identidad local `hw.machine/kern.osversion`
y, si XPF resuelve los símbolos exigidos, guarda esa identidad junto a los
offsets. Esta función no coteja explícitamente el build o board embebido
en el IMG4 con el dispositivo. Por tanto, resolver una imagen equivocada
podría etiquetar sus offsets como si fueran de la build en ejecución.
Conservar un backup hasta XPF es necesario, pero reactivarlo por el solo hecho
de existir tampoco es seguro: debe probarse que corresponde al boot/build
actual y que sigue siendo el archivo registrado en el recibo.

## ¿Puede evitarse el vnode con `libgrabkernel2`?

Esta sección analiza el fallback de la base auditada. Una
[integración posterior](eagle-kcache-no-implicit-download-2026-12-14.md)
retiró su llamada implícita desde `dlkcache()` y otra retiró la biblioteca del
producto. La comparación sigue siendo relevante para una futura descarga
explícita con recibo. Las afirmaciones en presente de la tabla describen la
base auditada, no el producto integrado actual.

La base auditada enlazaba `libgrabkernel2.dylib`; `dlkcache()` llamaba
`grab_kernelcache(outpath)` si no existía cache activo. Según el
[upstream](https://github.com/alfiecg24/libgrabkernel2), usa AppleDB para
encontrar un IPSW/OTA y el `BuildManifest.plist` para seleccionar el
KernelCache por `DeviceClass`. Sin embargo, los tres flujos normales hacen
`fetchkcache() && dlkcache()`: si el redirect falla, no llegan a la descarga.

El [source actual de la biblioteca](https://github.com/alfiecg24/libgrabkernel2/blob/main/src/grabkernel.m)
obtiene el archivo remoto entero como `NSData` mediante `Partial`, luego usa
`NSDataWritingAtomic` en la ruta recibida. Darle un path temporal y aplicar
el límite de 1 GiB **después** conservaría la publicación, pero no limitaría
los bytes descargados ni el pico de RAM del `NSData`. Darle `outpath`
directamente elude el recibo de staging y backup; el XPF posterior de
`dlkcache()` queda fuera de esa transacción. El source consultado
no está vinculado por un hash reproducible al dylib incluido
(`SHA-256 fb27032f7a9401b52ba94821de301aa2a57e3f61fc67bf464db3ce4075b52a4e`).

| Ruta | Qué aprovecha | Bloqueo actual |
| --- | --- | --- |
| `grab_kernelcache(outpath)` de la base auditada | Descarga existente, sin tocar vnode. | Escribía el pathname activo antes de un recibo de archivo y no cotejaba explícitamente la imagen con la build antes de persistir offsets. |
| `grab_kernelcache(staging)` y después el publicador existente | Separa el archivo activo y permite `fsync`, magic, park y rename. | El `NSData` interno y la descarga ocurren antes de poder aplicar el límite; una publicación o rollback por pathname tras cerrar el descriptor sigue expuesta a sustitución. |
| Transporte remoto acotado + publicador existente | Puede imponer tamaño, memoria, cancelación y rollback antes de publicar. | Requiere código auditado para rangos HTTP, ZIP/OTA, manifiesto, digest, board/build y fallos; no está implementado. |

Una ruta alternativa verificable tendría que: seleccionar firmware de la
build y board exactos; validar manifiesto, tamaño, hash y tipo de la entrada;
extraer por streaming con límite previo de red y memoria; publicar con la
infraestructura de staging/identidad de archivo; comparar la identidad
interna de la imagen con la build física **antes** de persistir offsets;
resolver XPF bajo el mismo recibo y conservar el backup hasta éxito. Debe
funcionar con fallo de red sin dejar un nombre activo parcial. Eso requiere
un transporte acotado propio o ampliar la biblioteca de manera auditada;
su implementación actual no ofrece esa garantía.

Procedencia histórica: `libgrabkernel2` declaraba MIT en Eagle. Su Makefile upstream
enlaza `libpartial.a`; el dylib que se incluía contenía la clase `Partial` y no
declara dependencia dinámica de esa biblioteca. El proyecto
[`dhinakg/partial`](https://github.com/dhinakg/partial/blob/main/LICENSE) tiene
otro aviso MIT (copyright Dhinak G), ausente de `EagleSources/licenses` en la
base auditada. Antes de incorporar o redistribuir una variante, fijar la
procedencia del binario y conservar ambos avisos pertinentes.

## Puerta antes de conectar producción

1. Por modelo y build exactos: obtener kernelcache/BuildManifest, UUID de
   kernel, board y offsets verificables de `v_id`/`v_data` y de las KPI. Confirmar
   método de llamada y retorno de función en esa build. El tag macOS no basta.
2. Demostrar adquisición de **ambos** vnodes desde una referencia válida o
   lookup protegido, con balance `get/ref` y `put/rele` incluso ante errores.
   Rechazar antes de escribir si el origen no puede retenerse. Inyectar
   fallo de adquisición, reutilización de puntero y cambio de identidad.
3. Definir recibo nativo `rejectedCleanly` / `restoredVerified` /
   `uncertainKernelState`, con lecturas comprobadas de identidad y `v_data`
   antes de aplicar y después de restaurar. Si se intentó escribir pero no
   puede verificarse el valor final, mantener cuarentena; no publicar ni
   reintentar Prepare dentro del mismo boot.
4. Unir staging, park, publicación, XPF y backup en un recibo de archivo.
   En fallo de XPF, retirar sólo el archivo nuevo cuya identidad siga siendo
   la registrada. Restaurar backup sólo tras validar build e identidad;
   si no hay prueba, conservarlo fuera del pathname activo y explicar la
   recuperación. Probar fallo en cada transición y concurrencia de nombres.
5. En un iPhone de prueba, primero tomar lecturas pasivas de la build y del
   kernelcache elegido. Sólo después de pasar las puertas anteriores probar
   un redirect/restore controlado, lectura posterior y balance de referencias.
   Repetir por cada build admitida. El build `arm64e` y los fixtures locales no
   demuestran el efecto ni la seguridad del kernel físico.

**Decisión:** no modificar `vn_fileredirect()`, `vn_fileunredirect()`,
`fetchkcache()` ni los llamadores. Las fuentes públicas confirman el contrato
de XNU, pero este árbol no tiene las referencias, ABI ni prueba física para
aplicarlo. La descarga es una línea de investigación distinta, todavía sin
transporte acotado ni validación de imagen/build.
