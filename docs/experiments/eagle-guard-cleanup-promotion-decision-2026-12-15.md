# Decisión de integración de limpieza EXC_GUARD

Fecha: 15 de diciembre de 2026. Revisión desde `1faf4e82`, sin cambio al
motor activo.

## Evidencia repetida

`python3 scripts/lab_guard_cleanup_observation.py --require-clean` terminó
con código 1. En los cuerpos reales de `clearguardexc` y
`rc_ios16_clear_guard_ast_from_cpu`, una escritura omitida dejó `AST_GUARD`
en el hilo 5 o en la CPU del hilo 6; una lectura que devolvió cero dejó un
bit ajeno borrado en el hilo 4 o `AST_GUARD` pendiente en la CPU del hilo 3.
Los cuatro casos se reprodujeron con y sin sanitizadores. La caracterización
de CPU también confirmó que `rc_ios16_clear_guard_ast_from_cpu` puede escribir
en una CPU que cambió de hilo tras resolver `cpuData`.

`python3 scripts/verify_guard_session_candidate.py` pasó el modelo aislado de
ocho hilos y cuarentena. Sus headers no están conectados a `thread.m` ni a
`RemoteCall.m`; la prueba no hizo una excepción Mach ni restauró un iPhone.

## Por qué no se conectó un parche parcial

DarkSword dispone de `ds_kread_checked` y
`ds_kwrite32_checked_compare`. Podrían distinguir una lectura fallida de un
cero legítimo y detectar algunas escrituras perdidas. El transporte de
escritura modifica un bloque de 32 bytes y puede haber mutado el kernel aun
cuando devuelva `false`; la comparación y la lectura posterior tampoco fijan
la identidad del hilo o de la CPU. Cambiar solo los dos limpiadores mantendría
sus siete llamadores con retorno `void`: continuarán hacia `statereply`, la
siguiente operación o teardown sin observar el resultado. Cambiar solo el
retorno de los limpiadores y abortar antes de responder puede dejar el hilo de
SpringBoard detenido en la excepción pendiente. Repetir el envío tampoco es
seguro para un derecho Mach send-once.

La ruta iOS 16 puede inyectar hasta ocho hilos de launchd y limpiar dos veces
el mismo hilo en el probe PACIA. Cada intento requiere un recibo propio desde
antes de instalar el handler, con el valor previo de AST/código/CPU, identidad
de tarea/hilo/CPU y fase del derecho de respuesta. El dueño de sesión debe
conservar puertos y recursos si cualquier lectura, escritura, cleanup o
respuesta queda incierta, y solo avanzar tras observar la continuación y la
restauración. El laboratorio de sesión ya modela parte de esa política; falta
conectar y probar el contrato real de handler y excepción.

## Próximo criterio comprobable

Antes de sustituir las llamadas productivas se necesita un fixture que
ejecute los cuerpos reales de los cuatro puntos de inyección, siete de
limpieza y la respuesta Mach simulada, con fallos antes y después de cada
escritura. Debe demostrar que nunca se libera o responde una excepción sin
dueño y que el hilo sigue una continuación segura. Después, en un dispositivo
de prueba con modelo y build de iOS exactos, registrar handler, identidad de
hilo/CPU, AST, respuesta de excepción, continuación y Restore. Ninguna de las
pruebas locales actuales acredita esa última observación.

Por este motivo la puerta estricta permanece roja. No se amplía la matriz de
iOS ni se reemplaza la ruta que ya usa la comunidad con un helper sin dueño.
