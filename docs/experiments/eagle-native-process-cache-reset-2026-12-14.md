# Reinicio de las cachés nativas de proceso por intento

Rama aislada `experiment/eagle-native-proc-cache-reset-2026-12-14`, creada
desde `cd53b281` de la integración. No cambia las matrices ni el transporte
KRW. El contexto nativo intercambiable y su retiro aún no existen.

`ds_run()` ya borra `our_proc`, `our_task`, `kernel_base` y
`kernel_slide` antes de un nuevo intento. Sin embargo, `procbypid()`
conservaba direcciones de los procesos propio y launchd en variables
estáticas, y `proc_self()`/`task_self()` conservaban otras dos. Un segundo
intento podía repoblar los cuatro valores borrados desde esas cachés,
presentando una identidad antigua como nueva.

El nuevo `eagle_darksword_reset_process_lookup_cache()` limpia las cinco
variables al inicio de `ds_run()`, antes de `pe()`. Las cachés siguen
funcionando dentro de un intento; la búsqueda vuelve a recorrer las listas
de procesos cuando el intento cambia. `recover_krw_primitives()` establece
base y slide antes de llamar a `recover_proc_self()`, por lo que esa ruta
puede resolver el proceso propio después del reinicio. Los sockets se dejan
intactos porque todavía no hay contrato seguro para retirarlos.

`verify_darksword_process_cache_reset.py` extrae y ejecuta los cuerpos
reales de `procbypid`, `ourproc`, `taskbyproc`, `proc_self`,
`task_self`, `recover_proc_self` y la función de reinicio. El fixture
cambia la lista simulada entre dos intentos, comprueba direcciones nuevas
para launchd, proceso y tarea propios, verifica la recuperación y rechaza
valores residuales cuando falta `kernel_base`. También compila el fixture
con sintaxis iOS `arm64e`. Pasaron los fixtures de `ds_run` y `pe`,
las comprobaciones de nombres nativos, KRW comprobado, limpieza de Prepare
y ASLR. No se hizo build de Xcode ni prueba física en esta rama.

Este corte evita reutilizar esas cachés **entre intentos de Prepare**. No
demuestra que un puntero no pueda quedar obsoleto durante el mismo intento
ni que un PID identifique la misma generación de proceso. No cierra KRW,
libera sockets, valida la identidad de todos los consumidores `ds_*` ni
convierte DarkSword en un backend independiente. Antes de declarar
estabilidad en dispositivos se necesita observar Prepare/reintento y los
servicios dependientes en iPhone con build exacta.
