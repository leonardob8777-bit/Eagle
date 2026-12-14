# Identidad obligatoria antes de resolver offsets

`resolvekernoffsets()` guardaba offsets y la ruta del kernelcache después de
resolver símbolos, pero solo escribía `kernelcache.runtime_identity` cuando
`runtimeidentity()` devolvía modelo y build. Si fallaba cualquiera de los dos
`sysctl`, la función todavía devolvía éxito. Podía dejar la ruta nueva con una
identidad anterior en preferencias o anunciar `hasOffsets` para una captura
que no podía identificarse.

Los búferes de `runtimeidentity()` tienen 128 bytes. También se comprobó que
un `sysctl` que devolviera el búfer lleno sin terminador podía hacer que `%s`
leyera fuera de él. Ahora se comprueban longitud y terminación de ambos
valores antes de construir la identidad.

La función ahora obtiene la identidad al inicio y rechaza el trabajo antes de
iniciar XPF si falta. Cuando resuelve símbolos, guarda la misma identidad junto
con la ruta y los offsets. El flujo normal no cambia cuando `hw.machine` y
`kern.osversion` están disponibles. Si uno de esos datos falla, Eagle no
declara offsets listos y la importación manual intenta revertir su publicación
mediante el recibo existente; si no puede comprobar la recuperación, informa
`recoveryFailed`.

`verify_kernelcache_resolve_identity.py` ejecuta el cuerpo real de
`resolvekernoffsets()` con XPF y preferencias simulados. Comprueba que una
identidad ausente no inicia XPF, no altera valores anteriores y devuelve fallo;
con identidad conocida verifica la publicación de ruta, offsets e identidad.
`verify_kernelcache_startup_identity.py` ejecuta el `runtimeidentity()` real
con respuestas simuladas sin terminador y con longitud fuera de rango.
Esta prueba no ejecuta XPF real ni acceso al kernel. La seguridad de la captura
automática aún depende de la restauración comprobada del vnode y del recibo
descrito en
[eagle-vnode-redirect-receipt-gate-2026-12-13.md](eagle-vnode-redirect-receipt-gate-2026-12-13.md).
