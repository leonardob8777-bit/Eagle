# Límite nativo por sesión: auditoría y puerta de implementación

Fecha: 2026-12-14. Rama aislada:
`experiment/eagle-native-backend-session-contract-2026-12-14`, creada desde
`069c4960` de `integration/eagle-stability-2026-12-13`.

**Decisión:** todavía no se puede migrar con seguridad un consumidor nativo
completo a un contexto intercambiable y con cierre comprobado. Esta revisión
no modifica el motor, el registro de rutas, los límites de iOS, los datos de
usuarios ni la IPA. DarkSword sigue siendo la única ruta general de Prepare.
La [capacidad ASLR](eagle-aslr-engine-capability-2026-12-13.md) ya evita que la
pantalla Tools use un motor implícito, pero no posee la vida del acceso kernel.

## Inventario reproducible

`python3 scripts/verify_eagle_engine_native_boundary.py` en esta base informa
**381 llamadas `ds_*` en 14 archivos** fuera de
`EagleDarkSwordPrepareEngine.swift` y `darksword.h/m` (línea base: 387). El
recuento incluye llamadas y declaraciones según la expresión del verificador;
es una medida de acoplamiento, no de seguridad ni de ejecución. La distribución
de esa base era:

| Archivo | Recuento | Dependencia que debe cruzar el mismo backend |
| --- | ---: | --- |
| `TaskRop/RemoteCall.m` | 154 | KRW, punteros PAC/SMR, hilos, VM, procesos y cierre del transporte remoto |
| `utils.m` | 56 | Búsqueda de procesos, caché de direcciones, ASLR y auxiliares de hilos |
| `pe/sbx.m` | 53 | Credenciales, extensiones, parches y comprobación de sandbox |
| `pe/vfs.m` | 40 | VFS, namecache y operaciones de archivo |
| `pe/vnode.m` | 22 | Vnode, redirección y restauración de origen |
| `TaskRop/thread.m` | 16 | Estado y opciones de hilos usados por RemoteCall |
| `pe/apfs.m` | 13 | Vnode y cambios de propietario/modo |
| `TaskRop/vm.m` | 12 | Memoria remota usada por RemoteCall |
| `decrypt.m` | 5 | Sesión y lectura kernel para App Decrypt |
| `fetchkcache.swift`, `persistence.m` | 3 cada uno | Redirección vnode o transferencia de KRW |
| `screentime.m` | 2 | RemoteCall a launchd y APFS |
| `ota.m`, `pe/rc.m` | 1 cada uno | RemoteCall a launchd o preparación remota |

La integración posterior movió la captura completa de kernelcache a una
capacidad opcional de `EagleDarkSwordPrepareEngine`. El inventario posterior
baja a **378 llamadas en 13 archivos** fuera del adaptador. La tabla conserva
el desglose de la base auditada, donde `fetchkcache.swift` aún contribuía tres
llamadas. El traslado no añade un contexto nativo sustituible ni un cierre de
KRW comprobado.

El contrato vigente es `EagleCore/Access/EaglePrepareEngine.swift`: exige
primitivas, VFS, sandbox, tokens y APFS; ASLR y captura son opcionales. El registro de
`EagleAdapters/Access/EaglePrepareEngineRegistry.swift` solo construye
`EagleDarkSwordPrepareEngine` para `.fullPrepare`. Ningún tipo proporciona una
identidad nativa de sesión, un `close` o un resultado de cierre a esos
consumidores. El [registro de rutas](eagle-access-engines.md) distingue
correctamente admisión de éxito físico.

## Por qué los cortes pequeños aparentes no son completos

| Candidato | Dependencia restante o fallo de vida |
| --- | --- |
| ASLR | `getaslrstate`/`toggleaslr` en `utils.m` comprueban `ds_is_ready`, llaman a `procbypid(1)` y usan `ds_kread_checked`/`ds_kwrite32_checked_compare`. `procbypid` conserva `cached_launchd_proc` y `cached_self_proc` estáticos sin identidad de intento. El offset `off_proc_p_flag` se comprueba por versión, no por build exacta. Mover solo estas llamadas a una tabla de funciones permitiría que un contexto nuevo usara una dirección del intento anterior. |
| Captura de kernelcache | La capacidad opcional ya confina la captura y las tres comprobaciones `ds_*` en el adaptador DarkSword, pero su efecto sigue dependiendo de `vn_fileredirect`/`vn_fileunredirect` globales. El [análisis de vnode](eagle-kernelcache-capture-engine-gate-2026-12-13.md) documenta la ausencia de recibo y de restauración comprobable. |
| OTA, Screen Time, `pe/rc.m` | Sus 1–2 referencias `ds_*` no representan el trabajo: instancian o dependen de `RemoteCall` y, en los dos primeros casos, de APFS. Suprimir la referencia directa no cambia el backend utilizado. |

Además, `kexploit/darksword.h` exporta `control_socket`, `rw_socket`,
`kernel_base` y `kernel_slide` como globales y no declara `ds_close`.
`ds_run()` reinicia `g_ds_ready`, pero no vuelve a cero todos esos valores; la
ruta de éxito llama a `krw_sockets_leak_forever()`. No sería honesto llamar
«cerrado» a un objeto Swift si esas primitivas siguen vivas. El encabezado
`TaskRop/EagleNativeRemoteLease.h` indica expresamente que su reserva cubre
RemoteCall y operaciones inscritas, **no** hace sustituible el KRW global.
`EaglePrepareRunCoordinator` instala el adaptador después de destruir la
sesión RemoteCall previa y antes de `enterNative`; no posee una sesión kernel
que pueda retirar con comprobación.

## Contrato mínimo antes del primer consumidor

1. Crear un `EagleNativeBackendSession` opaco en la capa nativa, sin exponer
   `ds_*` a `EagleCore`. La identidad inmutable debe contener backend, intento
   y la tupla de modelo/versión/build que admitió ese intento. Las capacidades
   verificadas se publican individualmente: KRW comprobado, decodificación
   PAC/SMR, búsqueda de procesos, VFS/vnode, sandbox/tokens, APFS y
   RemoteCall. Una capacidad ausente rechaza la operación; no hay fallback
   implícito a DarkSword.
2. Separar estados `created`, `verifying`, `active`, `retiring`, `closed` y
   `quarantined`. `beginOperation(session, capability)` retiene la sesión
   exacta y falla si fue reemplazada, cerrada o puesta en cuarentena. El
   resultado distingue rechazo antes de mutar de mutación incierta. Un
   callback tardío no puede publicar preparación ni liberar otra generación.
3. En `EaglePrepareRunCoordinator`, conservar el lease durante cierre del
   RemoteCall anterior, retiro del backend anterior, entrada nativa,
   verificación y publicación del nuevo contexto. `EagleAccessManager` y
   `EaglePrepareSubsystemCoordinator` deben capturar la misma identidad en
   cada worker. El cierre debe impedir nuevas operaciones, esperar las ya
   admitidas, cerrar RemoteCall y verificar la liberación nativa. Si esa
   liberación no puede confirmarse, conservar recursos y bloquear el cambio
   de backend en el proceso; no anunciar cierre exitoso.
4. Confinar la implementación `ds_*` a un adaptador DarkSword con operaciones
   nativas concretas. Migrar un consumidor solo cuando su búsqueda de objetos,
   lecturas, mutaciones, lectura posterior, recibo de recuperación y cierre
   usen la sesión capturada. No reducir el inventario excluyendo archivos
   nuevos que sigan siendo consumidores genéricos.

El primer candidato funcional es ASLR, **después** de disponer de ese contrato:
resolver launchd de forma ligada al intento (sin caché entre sesiones), validar
su identidad y el offset, leer el flag, aplicar escritura comparada, leer de
vuelta y devolver estado `verified` o `uncertain`. En caso incierto debe
conservarse un recibo y no iniciar otro cambio. El bloqueo de ASLR actual por
versión/offset permanece; esta migración no añade soporte a una build.

Tras ASLR, la reducción de llamadas debería seguir grupos funcionales:
VFS/vnode/APFS y su restauración; sandbox y sus mutaciones; RemoteCall junto a
`thread.m`, `vm.m` y búsqueda de procesos; finalmente consumidores como
App Decrypt, OTA, Screen Time y kernelcache. No registrar otro motor hasta que
el backend complete todos los servicios requeridos por la ruta elegida.

## Puertas de prueba

- Fixture con backend falso para ASLR: capacidad ausente, sesión anterior,
  lectura válida de cero, fallo antes de escribir, escritura que muta pero
  devuelve error, lectura posterior distinta, callback tardío, operación
  simultánea con retiro y cierre fallido. Debe ejecutar el algoritmo usado en
  producción, no una réplica del fixture.
- Conservar `verify_eagle_engine_native_boundary.py`,
  `verify_prepare_engine_components.py`, `verify_prepare_cleanup.py`, matrices
  de compatibilidad y builds iOS `arm64e` Debug/Release. El inventario debe
  descender por un corte funcional completo, no por mover `ds_*` a otro archivo.
- Antes de integrar un cierre DarkSword: en hardware descartable y para cada
  modelo/build admitidos, medir éxito/fallo/reintento, vida de los dos sockets,
  KRW anterior y nuevo, sesiones RemoteCall activas, offsets y limpieza tras
  fallo. ASLR exige lectura previa, aplicación, lectura del destino y
  restauración verificadas. VFS/vnode, sandbox, RemoteCall y los efectos
  visuales necesitan sus propias pruebas físicas; un build o un backend falso
  no las sustituyen.

**Bloqueo actual:** faltan la semántica de liberación/reentrada de los sockets
KRW, la invalidación de cachés de objetos kernel por intento y los recibos de
restauración de vnode y mutaciones remotas. Implementar solo la forma de un
contexto sería un cambio cosmético con riesgo de estado antiguo. No hay un
corte de diagnóstico nuevo que justifique código: el inventario estático y las
pruebas de selección y cierre remoto simulado ya existen. La procedencia y las
atribuciones del código derivado se conservan conforme al `LICENSE` local.

## Actualización de enrutamiento, 2026-12-15

En `a06010bb`, `verify_eagle_engine_native_boundary.py` mide **381 llamadas
`ds_*` en 15 archivos** fuera de `EagleDarkSwordPrepareEngine.swift` y
`darksword.h/m` (línea base: 390). De ellas, **378 en 13 archivos** siguen en
consumidores genéricos: la cifra posterior indicada arriba sigue siendo válida
para ese subconjunto. Las otras tres están en dos adaptadores DarkSword
explícitos, `EagleDarkSwordAPFSOwnership.swift` (1) y
`EagleDarkSwordFilePermissions.swift` (2). El verificador incluye los tres
grupos; este corte de enrutamiento no reduce ninguno.

`TendiesInstaller.install` ahora exige recibir `engine` de cada llamador.
Styles pasa `EagleDarkSwordPosterBoardAccess()` en sus dos rutas, incluida la
recarga de caché; Gallery conserva `EaglePosterBoardAccesses.selected`. El
verificador `verify_tendies_explicit_route.py` comprueba las tres llamadas y
ejecuta el instalador real con adaptadores de prueba. Esto evita una selección
implícita accidental para nuevos llamadores. **No es independencia nativa**:
no cambia efectos, compatibilidad, límites de iOS, KRW ni el recuento `ds_*`.
La puerta de sesión nativa y validación física descritas arriba siguen vigentes.

## Referencia de dependencias actualizada, 2026-12-15

El inventario quedó en **381 referencias `ds_*` en 15 archivos** fuera de
`darksword.h/m` y del adaptador de Prepare: 378 en 13 consumidores genéricos
y tres en dos adaptadores DarkSword explícitos. El verificador usa ahora ese
estado como límite por archivo. Así rechaza también la reintroducción de las
nueve referencias ya retiradas de `fetchkcache.swift`, las vistas Access/Tools
y `RemoteCall.m` desde la referencia anterior de 390. Esta actualización
solo endurece la puerta de regresión; no cambia el motor ni demuestra
independencia o comportamiento físico.
