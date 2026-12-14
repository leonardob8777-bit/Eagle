# Puerto PAC: liberar el send right insertado

Rama aislada `experiment/eagle-pac-partial-handle-2026-12-14`, creada desde
`4cb4bb97`. `createexcport()` usa `MPO_INSERT_SEND_RIGHT`, por lo que el
puerto local tiene un receive right y un send right propio. `paccleanup()`
destruía el primero con `srdelta=0`. El [wrapper de XNU para derechos Mach](https://github.com/apple-oss-distributions/xnu/blob/main/libsyscall/mach/mach_right.c)
usa `srdelta=-1` al destruir ambos derechos creados juntos.

El fixture `verify_pac_exception_port_rights.c` ejercita puertos Mach reales
en macOS: `srdelta=0` deja un dead-name uref; `srdelta=-1` elimina el nombre.
El fixture de `remotepac()` extrae el cuerpo de producción, exige `-1` en su
limpieza y repite fallos tempranos y éxito con sintaxis iOS `arm64e`. Ambos
pasaron localmente. La única modificación de producción en este corte es el
tercer argumento de `mach_port_destruct` dentro de `paccleanup()`.

El experimento local no prueba el comportamiento de Mach en un iPhone ni una
sesión completa de `RemoteCall`. Este cambio no comprueba el resultado de
`mach_port_destruct`; si la destrucción falla, el código aún libera la pila
sin un recibo de estado. Si `thread_create` devolviera un handle no nulo con
un error, el llamador actual tampoco lo clasifica ni lo recupera; no se
introdujo una terminación especulativa de ese handle. Las rutas que reciben
un mensaje de excepción y sus send-once rights requieren una auditoría
separada. `RemoteCall.m` construye los mismos puertos y contiene otros
destructores con `srdelta=0`, pero su ciclo de vida y cuarentena no cambiaron
en este commit.
