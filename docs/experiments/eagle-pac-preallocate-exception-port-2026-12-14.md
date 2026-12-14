# Preparar el puerto PAC antes de crear el hilo

Rama aislada `experiment/eagle-pac-preallocate-excport`, creada desde
`e00e3e2b`. El cambio solo reordena la adquisición del puerto de excepción
en `remotepac()`. No cambia el ABI remoto, la firma PC/LR, las matrices de
compatibilidad ni los ocho llamadores de `signState`.

`createexcport()` construye un puerto en la tarea local y no necesita el hilo
auxiliar. Antes se llamaba después de `thread_create`; si fallaba, la ruta
tenía que terminar un hilo que nunca llegó a reanudarse. Ahora reserva la pila
y construye el puerto antes de crear el hilo. Si falla el puerto, libera la
pila sin crear un hilo. Si falla `thread_create`, destruye el puerto y libera
la pila. El estado del hilo, la instalación del handler, la reanudación y la
espera de la excepción conservan su orden relativo.

## Comprobación local

`python3 scripts/verify_pac_helper_allocation.py` extrajo los cuerpos reales
de `remotepac()` y `paccleanup()`, los ejecutó con operaciones Mach inyectadas
y compiló el fixture con sintaxis `arm64e-apple-ios16.0`. Pasó los casos de
fallo de búsqueda del gadget, memoria, puerto y `thread_create`, así como la
ruta de éxito y el resultado `UINT64_MAX` sin cambiar su comportamiento. El
fixture exige que pila y puerto existan antes de `thread_create`, y que el
fallo del puerto no llegue a crear hilo.

La prueba no ejecuta Mach real ni acredita el comportamiento en un iPhone.
Un `thread_create` fallido que devuelva un handle parcial, un fallo de
`mach_port_destruct`, la parada del hilo después de `thread_resume` y la
respuesta del mensaje de excepción siguen sin estar resueltos. Los recibos
de `experiment/eagle-pac-state-transaction` todavía no están conectados a
Mach; [las ocho obligaciones de los llamadores](eagle-pac-eight-callsite-obligations-2026-12-14.md)
impiden cambiar `signState` aisladamente. Esta rama es un candidato pequeño
para integrar tras revisión, no una solución completa de la transacción PAC.
