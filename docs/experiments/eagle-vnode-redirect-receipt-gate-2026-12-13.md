# Captura de kernelcache: recibo de vnode y publicación

Revisión aislada en `experiment/eagle-vnode-redirect-receipt`, base
`1ed78a93`. Esta rama documenta el contrato que falta; no modifica la ruta
de captura que usa la comunidad, ni afirma compatibilidad física con iOS 26.

Actualización del flujo de archivos tras el límite de captura de 1 GiB:
[la auditoría de ABI y descarga alternativa](eagle-kcache-vnode-abi-and-alternative-2026-12-14.md)
describe el orden actual. El bloqueo de referencias de vnode permanece.

## Secuencia actual comprobada en el código

1. `vn_fileredirect()` busca los dos vnodes, devuelve el puntero de destino y
   su `v_data` original, escribe el `v_data` de origen y devuelve `true` sin
   comprobar la escritura.
2. Swift abre y copia la ruta redirigida hasta 1 GiB. `publish()` comprueba
   tamaño, `fsync` y magic IMG4; entonces mueve el archivo activo a
   `kernelcache.eagle-previous` y publica con `RENAME_EXCL`.
3. Swift elimina el backup, registra éxito y devuelve `true`. Sus `defer`
   cierran el descriptor y luego llaman a `vn_fileunredirect()`; el resultado
   de esa función se ignora. La función nativa siempre devuelve `true` aunque
   falle la escritura.
4. Los tres llamadores (`ContentView`, `LaboratoryToolsView` y
   `EagleAccessView`) ejecutan `dlkcache()` después del retorno de
   `fetchkcache()`. Por tanto, una captura publicada con magic IMG4 puede
   perder su backup antes de demostrar que XPF obtiene offsets válidos.

`EagleKernelCacheOperation.tryRun` serializa las operaciones de archivo/XPF
que lo usan, pero no reserva el motor DarkSword ni los offsets globales durante
la captura. La primitiva nueva `ds_kwrite64_checked_compare()` devuelve sólo
un `Bool`; un `false` después de intentar escribir puede representar una
mutación no comprobada. Conectar ese `Bool` al `defer` actual no resuelve el
falso éxito.

## Bloqueo de vida e identidad del vnode

`vnodebyopen()` obtiene el puntero mediante un descriptor y lo cierra antes
de devolver. Cuando la apertura falla, `vn_fileredirect()` obtiene el vnode
con `vn_childvnode()` recorriendo namecache; tampoco retiene una referencia.
No hay una operación `vnode_get`/`vnode_ref`/`vnode_put` en este árbol. El
puntero, nombre, padre y `v_data` leído no forman por sí solos una identidad
estable: el kernel puede liberar y reutilizar la dirección entre la búsqueda,
la copia y la restauración. El origen también debe permanecer vivo mientras
su `v_data` se usa. No sería seguro incrementar `v_iocount` directamente sin
el contrato de sincronización del kernel.

La ruta de origen puede necesitar el fallback precisamente porque la app no
puede abrir el kernelcache. Mantener abierto sólo el descriptor de destino no
soluciona esa ruta. Antes de escribir `v_data`, el backend debe demostrar cómo
retiene **ambos** vnodes durante todo el uso, con adquisición y liberación
verificadas para cada versión admitida. Si no puede retener el origen, debe
fallar antes de cualquier escritura. El backend seleccionado debe ser dueño
de la reserva, los offsets y el redirect; un motor nuevo no debe terminar
llamando silenciosamente al vnode global de DarkSword.

## Contrato necesario para implementar

El resultado público debe distinguir `applied`, `appliedWithBackup`,
`rejectedCleanly` y `uncertainKernelState`. Un `Bool` no puede expresar la
última condición. El recibo nativo debe contener al menos: identidad de
boot/build y backend, ambos vnodes retenidos, dirección y offset del campo,
`v_data` original y aplicado, y estado de escritura/lectura posterior.

Orden requerido:

1. Reservar backend y operación. Comprobar identidad de runtime y offsets;
   aparcar el archivo activo con `RENAME_EXCL`, conservando su identidad de
   archivo y la información necesaria para decidir si puede recuperarse.
2. Retener ambos vnodes. Hacer lecturas comprobadas de sus identidades y
   campos; rechazar sentinelas, punteros inválidos y valores que no se puedan
   validar. Aplicar con escritura comparada y verificar el valor leído.
3. Abrir y copiar a un archivo de staging acotado mientras el redirect vive.
   Cerrar el descriptor de origen. Restaurar con comparación del valor
   aplicado, releer el original y confirmar identidad antes de soltar las
   referencias. **No publicar si la restauración no está confirmada.**
4. Publicar el staging válido con `RENAME_EXCL`. Ejecutar resolución de
   offsets para la identidad actual antes de descartar el backup. Si falla,
   retirar sólo el archivo nuevo identificado por su recibo y conservar el
   backup aparcado. Reactivar un backup exige comprobar previamente su
   identidad y bytes para este boot/build; no basta que exista.
5. Si falla una escritura o lectura posterior y no puede probarse el estado
   original, registrar `uncertainKernelState`, conservar archivos y recibo,
   bloquear nuevas capturas y Prepare en el mismo boot y ofrecer diagnóstico.
   La reentrada tras reinicio también necesita una comprobación explícita;
   no debe interpretar la pérdida del recibo en memoria como restauración.

El publicador actual combina staging y rename. Puede refactorizarse para
separarlos, o invocar la restauración en `beforePublish`, siempre que todos
los errores de apertura/copia/fsync/magic ejecuten la misma restauración
comprobada y que la validación `dlkcache()` forme parte de la transacción
antes de eliminar el backup. `resolvekernoffsets()` persiste preferencias al
final de su ruta de éxito; los fallos y reintentos deben comprobar que ningún
valor parcial marque `hasOffsets` como listo.

## Matriz mínima de fallos

| Punto | Estado esperado |
| --- | --- |
| Lookup, pin o lectura fallida antes de escribir | Rechazo limpio; backup recuperable fuera de la ruta activa. |
| Valor comparado distinto antes de escribir | Rechazo limpio sólo si se comprobó que no hubo escritura. |
| Escritura informa error o falla la lectura posterior | Estado incierto hasta verificar identidad y valor; sin publicación ni nuevo Prepare. |
| Apertura/copia/fsync/magic falla tras aplicar | Cerrar fuente, restaurar y verificar; conservar backup. |
| Identidad de vnode o backend cambia durante la copia | Estado incierto; no escribir a una dirección posiblemente reciclada. |
| Restauración falla o lectura posterior difiere | Estado incierto; no publicar ni declarar éxito. |
| Rename exclusivo falla tras restauración verificada | Rechazo limpio; no reemplazar un archivo concurrente. |
| XPF falla tras publicación | Retirar sólo el archivo nuevo identificado; conservar backup y no marcar offsets listos. |
| Borrado del backup falla tras XPF válido | Éxito con backup conservado y diagnóstico, sin borrado recursivo. |

Los fixtures deben ejecutar el cuerpo nativo real con fallos antes/después
de mutar, fallos de pin y liberación, cambio de identidad y restauración
repetida. La prueba Swift debe inyectar fallos en cada transición del
publicador y verificar el resultado que consumen los tres llamadores. Después
se requieren build `arm64e` y pruebas físicas por modelo/build con lecturas
del campo antes y después. Un fixture o un build no prueban estabilidad del
kernel en el dispositivo.

**Decisión de esta revisión:** no conectar la escritura de 64 bits ni cambiar
`fetchkcache()` parcialmente. Primero hay que resolver la retención real de
ambos vnodes y el resultado incierto de extremo a extremo. El motor vigente
sigue teniendo las limitaciones descritas aquí.
