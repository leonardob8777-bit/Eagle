# Auditoría de un posible desacoplamiento nativo pequeño

Fecha: 15 de diciembre de 2026. Base `95ff25a5`; rama aislada
`experiment/eagle-native-small-coupling-20261215`. Esta es una auditoría de
fuente. No cambia Prepare, RemoteCall, PAC, EXC_GUARD ni los efectos.

`python3 scripts/verify_eagle_engine_native_boundary.py` pasa con 376
llamadas directas `ds_*` en 14 archivos fuera del adaptador designado de
Prepare. Dos de esos archivos son otros adaptadores DarkSword (tres llamadas
en total); el resto forma parte de `kexploit`. Las concentraciones mayores
están en `TaskRop/RemoteCall.m` (154), `utils.m` (56), `pe/sbx.m` (53),
`pe/vfs.m` (40), `pe/vnode.m` (22) y `TaskRop/thread.m` (16). El inventario
cuenta referencias en fuente, no ejecuciones ni capacidades equivalentes.

Se revisaron los candidatos más pequeños:

| Archivo | Llamada directa | Por qué un adaptador aislado no desacopla la capacidad |
| --- | --- | --- |
| `kexploit/ota.m` | `ds_is_ready()` antes de cambiar dueño y modo APFS | La escritura sigue usando el mismo servicio APFS y estado del motor. Cambiar solo la condición podría alterar cuándo se intenta modificar el archivo. |
| `kexploit/screentime.m` | Dos `ds_is_ready()` antes de cambios APFS | Conserva la misma dependencia y el orden de operaciones; la segunda condición también controla la validación de un archivo de preferencias preparado. |
| `kexploit/pe/rc.m` | `ds_is_ready()` antes de un efecto SpringBoard | El efecto todavía usa RemoteCall y su transporte DarkSword. Renombrar la condición no crea otro proveedor. |
| `kexploit/persistence.m` | Tres `ds_kread*` al validar primitivas de kernel recuperadas | Pertenece a la transferencia y recuperación de Prepare. Sustituir solo las lecturas sin proveedor de sockets, RemoteCall y recuperación de proceso no independiza esa ruta. |

El protocolo Swift `EagleKernelPrimitiveAccess` y su implementación DarkSword
ya sitúan las lecturas y escrituras directas en un proveedor. Mover unas
llamadas nativas a una función que siga invocando `ds_*` solo reduciría el
conteo textual, sin cambiar propietario, ABI, errores ni motor disponible.
Un adaptador nativo real necesita un proveedor inyectado con semántica
equivalente para lectura/escritura, disponibilidad, APFS/VFS/sandbox y
RemoteCall, además de ciclo de vida y fallos definidos. Ningún grupo pequeño
anterior tiene hoy ese proveedor ni pruebas de paridad del efecto.

Las puertas estrictas continúan rojas en esta base:
`characterize_pac_threadsetstate_failures.py --production-gate` sale con 2,
`lab_guard_cleanup_observation.py --require-clean` con 1 y
`characterize_pac_helper_lifetime.py --production-gate` con 2. Reproducen
rutas de recuperación inseguras; envolver llamadas no las resuelve.

Decisión: conservar la implementación nativa y su admisión de
compatibilidad. No contar un `ds_*` renombrado como independencia. Esta
auditoría no generó IPA ni realizó una prueba en dispositivo.
