# ASLR y el siguiente límite nativo del motor

Fecha: 14 de diciembre de 2026. Base `7f1e6051` de
`integration/eagle-stability-2026-12-13`; rama aislada
`experiment/eagle-engine-seam-2026-12-14`.

## Corte aplicado

La capacidad opcional `EagleASLRControl` ya entrega el control ASLR del motor
seleccionado. El adaptador DarkSword bloqueaba entre sí la lectura y el cambio
con un `NSLock`, pero ese lock no participaba en la reserva nativa que antecede
a Prepare. `EagleDarkSwordASLRState.read` y `.toggle` ahora inscriben toda su
operación en `eagle_rc_lease_begin_operation`/`end_operation`, antes de tomar el
lock de ASLR. La reserva es no bloqueante: si Prepare la posee, ASLR devuelve
`nil` y Tools muestra estado desconocido o un cambio no comprobado. Si ASLR
la posee, Prepare se rechaza antes de reiniciar offsets, selección o estado.
El `defer` libera la reserva tanto en éxito como en fallo de lectura/escritura.
La configuración de laboratorio `DISABLE_REMOTECALL` omite la reserva de
Prepare y queda fuera de esta exclusión; el proyecto iOS normal no define esa
bandera.

No cambió el algoritmo nativo: `getaslrstate` sigue leyendo el flag de
launchd; `toggleaslr` sigue comparando antes de escribir y leyendo de vuelta.
La capacidad y la puerta de versión/offset siguen iguales. El cambio elimina
un solapamiento entre ASLR y Prepare, **no** crea un backend kernel sustituible
ni prueba que ASLR funcione en un dispositivo.

## Inventario actual de dependencia directa

`python3 scripts/verify_eagle_engine_native_boundary.py` en la base registra
**378 referencias `ds_*` en 13 archivos** fuera de `darksword.h/m` y
`EagleDarkSwordPrepareEngine.swift`. La expresión incluye llamadas y algunas
apariciones no ejecutables; es una métrica de acoplamiento, no de operaciones
físicas. Los archivos se agrupan por el servicio que habría que migrar entero:

| Servicio | Archivos | Referencias | Riesgo de migración parcial |
| --- | --- | ---: | --- |
| Transporte remoto | `TaskRop/RemoteCall.m`, `thread.m`, `vm.m` | 182 | Sesiones, hilos, punteros y memoria remota comparten el KRW global. |
| Procesos y utilidades | `utils.m` | 56 | `procbypid`, PAC/SMR y ASLR usan las mismas direcciones y offsets. |
| Sandbox | `pe/sbx.m` | 53 | Cambia credenciales y parches; precisa recibo y restauración. |
| Archivos y VFS | `pe/vfs.m`, `vnode.m`, `apfs.m` | 75 | Redirecciones, vnode y propietarios necesitan cierre y lectura posterior. |
| Consumidores adicionales | `decrypt.m`, `persistence.m`, `screentime.m`, `ota.m`, `pe/rc.m` | 12 | El recuento bajo oculta llamadas a RemoteCall y VFS. |

La suma de la tabla es 378. El inventario tampoco detecta el acceso a
`control_socket`, `rw_socket`, `kernel_base`, `kernel_slide`, ni una llamada a
RemoteCall que no mencione `ds_*`. Por eso reducir solo el número puede dar una
impresión falsa de independencia.

## Estado real del límite

`ds_run` en esta base **sí reinicia** `our_proc`, `our_task`, `kernel_base`,
`kernel_slide` y la caché de búsqueda de procesos antes de entrar. Esto corrige
un riesgo descrito en auditorías anteriores, pero no equivale a cerrar el
transporte. Los sockets y sus PCB continúan siendo globales; la ruta de éxito
llama a `krw_sockets_leak_forever`, y `darksword.h` no ofrece `ds_close` ni una
confirmación de retiro. `EagleNativeRemoteLease` protege las sesiones
RemoteCall y las operaciones inscritas, y su encabezado aclara que no vuelve
sustituible el KRW de proceso. El nuevo uso de esa reserva cubre ASLR frente a
Prepare; otras operaciones kernel no inscritas siguen fuera de ese alcance.

La interfaz extraíble más pequeña que conserva una funcionalidad completa es
ASLR, pero **no debe extraerse todavía del backend DarkSword**. Para hacerlo
de verdad, un contrato nativo por intento tendría que capturar un identificador
inmutable de backend/modelo/versión/build, capacidad de lectura y escritura
comprobadas, resolución de launchd sin caché de otro intento, offset validado,
mutación comparada, lectura posterior y resultado `verified`/`uncertain`.
`beginOperation` debe rechazar un intento retirado y `close` debe impedir
nuevas operaciones, esperar las admitidas y confirmar la liberación del
transporte. Si no puede confirmar el cierre, debe dejar el intento en
cuarentena sin promover otro motor en el mismo proceso. Un protocolo Swift que
solo cambie nombres no satisface esas condiciones.

## Orden de trabajo para independencia nativa

1. Medir en hardware descartable qué recursos del KRW DarkSword pueden
   retirarse y si se admite una reentrada segura. Mantener la ruta actual si
   el cierre no se puede demostrar. No ampliar admisión por versión o modelo
   como sustituto de esta medición.
2. Introducir identidad nativa de intento y reserva para todas las operaciones
   que consumen el KRW, con rechazo explícito de capacidades ausentes. Cubrir
   fallos de cierre, callbacks tardíos, cambio de motor y lectura desde el
   intento anterior mediante fixtures que ejecuten el algoritmo de producción.
3. Migrar ASLR entero como primer consumidor: resolver launchd para el intento
   capturado, aplicar la escritura comparada y conservar el resultado incierto
   hasta comprobar el estado. El corte de esta rama ya evita su carrera con
   Prepare, pero no cubre todavía ese contexto nativo.
4. Seguir por VFS/vnode/APFS y sus restauraciones, sandbox, y después el grupo
   RemoteCall/thread/vm junto con procesos. `decrypt`, OTA, Screen Time y
   persistencia deben migrar con el servicio que realmente usan. Un motor
   alternativo se registra solo tras cubrir todas las capacidades de su ruta y
   verificar procedencia y permisos de redistribución archivo por archivo.

El seguimiento de sustitución y licencias está en
[la evaluación del motor nativo](eagle-native-engine-replacement-2026-12-13.md).
La limitación por sesión ya se describió en
[la auditoría del límite nativo](eagle-native-backend-session-boundary-2026-12-14.md);
este documento actualiza la situación tras los reinicios de direcciones de
`ds_run` y añade la reserva de ASLR.

## Comprobación

`verify_aslr_native_lease.py` extrae la clase ASLR real del adaptador y la
ejecuta con una reserva simulada: el fixture falló antes del cambio, pasa
después, prueba rechazo durante Prepare, resultados originales de éxito/fallo,
liberación equilibrada y que un ASLR en curso impide entrar a Prepare. También
pasaron `verify_aslr_checked_toggle.py`, `verify_prepare_engine_components.py`,
`verify_eagle_engine_native_boundary.py`, `verify_eagle_native_remote_lease.py`,
`verify_auxiliary_native_lease.py` y `git diff --check`. La compilación Release
iOS genérico sin firma con `ARCHS=arm64e` terminó en `BUILD SUCCEEDED`; `file`
identificó el ejecutable como Mach-O `arm64e`. Estas pruebas simulan el límite;
ninguna ejecuta el exploit, cambia ASLR en el teléfono o demuestra
compatibilidad física con iOS 26.0.
