# Reserva nativa de las primitivas de Eagle

Fecha: 15 de diciembre de 2026. Rama aislada
`experiment/eagle-engine-boundary-cut-20261215`, desde `97630b9f`.

## Hallazgo y cambio

VFS, APFS y ASLR ya reservaban la sesión nativa antes de tocar DarkSword. Los
siete métodos de primitiva e identidad del adaptador
`EagleDarkSwordPrepareEngine` no lo hacían. Una lectura iniciada por la app
podía continuar mientras otra tarea adquiría la reserva de Prepare y cambiaba
el transporte global. El fixture con los cuerpos anteriores y el C lease real
reprodujo que `eagle_rc_lease_try_prepare` aceptaba esa superposición.

Cada uno de `read64`, `read32`, `write64`, `write32`, `currentKernelBase`,
`currentProcessAddress` y `currentTaskAddress` adquiere ahora
`eagle_rc_lease_begin_operation()` y lo libera en todos los retornos. Si
Prepare posee la reserva o el transporte está en cuarentena, una lectura o
identidad devuelve cero y una escritura no entra al backend. La ruta admitida
conserva la misma llamada DarkSword y el mismo valor. No se espera en la
interfaz: la reserva es no bloqueante.

`enterNative`, `verifyNativeEntry`, `initializeVFS` y `openSandbox` no llaman
estos siete métodos; continúan bajo la reserva específica del worker Prepare.
El fixture comprueba esta propiedad en los cuerpos actuales. El C lease permite
una reserva anidada de operación y cuenta ambos niveles sin esperar; el caso
anidado también se ejecutó. Este cambio no envuelve toda la sesión nativa:
RemoteCall, VFS/APFS, kernelcache y el exploit conservan sus puertas propias.

## Comprobaciones

- `python3 scripts/verify_kernel_primitive_native_lease.py`: reprodujo la
  superposición histórica y pasó el corte actual, incluidos los siete métodos,
  el retorno conservador durante Prepare, la liberación posterior y la
  reserva anidada. Usa el C lease productivo con un backend de prueba; no
  accede a memoria de kernel.
- `verify_prepare_cleanup.py`, `verify_file_permissions_bindings.py`,
  `verify_kernelcache_engine_capability.py` y
  `verify_eagle_engine_native_boundary.py` pasaron en la rama aislada.
- Los siete cuerpos exactos pasaron typecheck del SDK iOS arm64e con
  `-strict-concurrency=complete` y advertencias tratadas como errores.
- La cuenta de llamadas `ds_*` fuera del núcleo y su adaptador sigue en
  **376/14 archivos**. Tres están en adaptadores DarkSword explícitos; las
  demás pertenecen a servicios nativos internos. Mover nombres para bajar
  esa cifra no produciría independencia de motor. Este corte mejora la
  serialización; no sustituye DarkSword ni valida efectos en un dispositivo.

La compilación completa de Eagle para iOS arm64e y las pruebas físicas se
registran por separado.
