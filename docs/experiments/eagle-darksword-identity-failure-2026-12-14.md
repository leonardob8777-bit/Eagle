# Prepare falla si no resuelve proceso y tarea

Rama `experiment/eagle-ds-identity-failure-2026-12-14`, continuación del
commit aislado `f0120912`. El primer commit reinicia al comenzar `ds_run()` las
direcciones usadas para validar un intento. Este segundo corte cambia solo
las salidas de `pe()` cuando no encuentra el proceso o la tarea tras recuperar
la primitiva desde launchd o después de ejecutar DarkSword: desactiva
`g_ds_ready` y devuelve error. La ruta recuperada comprueba el proceso antes
de llamar a `taskbyproc`, de modo que no lee desde un puntero nulo.

Antes, la ruta recuperada devolvía éxito sin comprobar ambos resultados, y
la ruta nueva devolvía éxito explícitamente cuando faltaba uno. El adaptador
Swift también rechaza resultados nulos, pero otros consumidores nativos
consultan `ds_is_ready()` directamente. Con este corte, esos consumidores no
observan ready tras este fallo de identidad.

`verify_darksword_identity_failure.py` extrae y compila **los cuerpos reales**
de `pe()` y `ds_run()` con primitivas inyectadas. Ejecuta seis casos:
recuperación y acceso nuevo con proceso ausente, tarea ausente y ambos
presentes. Exige rechazo y `g_ds_ready == false` en los cuatro fallos;
comprueba que `taskbyproc(0)` no se llama y conserva los dos éxitos. El
fixture corre en macOS y pasa sintaxis `arm64e-apple-ios16.0`.

La validación sigue siendo parcial: no lee de vuelta la identidad de los
objetos kernel ni ata los sockets y las cachés de `proc_self()`/`procbypid()`
a una sesión. En la ruta nueva, `krw_sockets_leak_forever()` ya ha alterado
contadores de uso antes de resolver proceso y tarea; marcar fallo no revierte
esa mutación. No hay una API `ds_close` con semántica comprobada ni prueba
física en iPhone. El cambio no amplía compatibilidad ni modifica los offsets.
