# Observación de AST de CPU en la ruta iOS 16

Rama aislada `experiment/eagle-guard-native-wiring-2026-12-14`, desde
`e7155121`. Esta candidata no conecta el recibo `EXC_GUARD` al motor.

## Fallo reproducido y corrección acotada

`rc_ios16_propagate_guard_ast_to_observed_cpu` escribía
`cpu.pending_ast`, volvía a leerlo y registraba `observed=0` cuando no veía
`AST_GUARD`, pero retornaba `YES` igualmente. El fixture
`verify_ios16_guard_cpu_observation.py` extrae **el cuerpo real** de la función
de `RemoteCall.m` y simula una escritura omitida. Antes del cambio falló en
la aserción `dropped-write == NO`; después pasó junto a los casos de CPU
ausente, hilo activo distinto, escritura observada y bit ya presente.

La candidata devuelve ahora la condición que ya se usaba en el log:
`(after & RC_IOS16_AST_GUARD) != 0`. El único consumidor del retorno a través
de `rc_ios16_propagate_active_injected_threads` decide si imprime una línea de
diagnóstico en el bucle de espera; no decide inyección, respuesta ni limpieza.
Por eso no cambia el flujo de la excepción. El `ds_kread32` de esa lectura no
comunica fallo: `NO` no prueba que la escritura no mutó el kernel y `YES` no
es un recibo de restauración. La función sigue sin garantizar identidad/vida
estable del hilo y CPU; no debe usarse como éxito del guard completo.

## Obligaciones de la conexión completa

`RemoteCall.m` conserva cuatro inyecciones: la ruta general, escaneo activo
de SpringBoard iOS 16, escaneo de la lista de hilos iOS 16 y fallback inactivo.
Conserva siete limpiezas: general, tres rutas del probe PACIA, timeout,
inventario y éxito iOS 16. Los helpers de iOS 16 también modifican
`cpu.pending_ast`; el de limpieza devuelve `void` y no informa si el bit
sigue presente después de escribir. En launchd iOS 16 se admiten hasta ocho
hilos inyectados simultáneamente. El
[laboratorio de dueño de sesión](eagle-guard-session-owner-lab-2026-12-14.md)
modela ese conjunto, pero no demuestra detach del handler Mach ni vida del
thread/CPU en iPhone.

Conectar el recibo al motor exige reservar dueño antes de instalar cada
handler, propagar resultado limpio/aplicado/incierto por las once llamadas,
retener los ocho recibos y los derechos asociados, restaurar y leer de vuelta
AST/código/CPU, verificar detach y no reenviar una excepción ni destruir una
sesión con estado incierto. Un fallo de lectura tras una escritura deja el
resultado incierto aunque el último valor observado sea cero.

## Puerta de promoción

Pasaron el fixture de observación, los gates de adquisición, restauración,
puerto, scratch y trampa inesperada iOS 16, el laboratorio de ocho recibos y
el gate de logs. La compilación Release iOS arm64e sin firma terminó con
éxito; `file` identificó el ejecutable como Mach-O `arm64e`.
El gate `verify_eagle_native_names.py` falla intencionalmente porque
fija el hash revisado de `RemoteCall.m`: hace falta una revisión independiente
del diff y actualizar ese hash antes de integrar incluso este cambio
diagnóstico. No se modificó el gate en esta rama. No se generó IPA ni se
probó un iPhone.
