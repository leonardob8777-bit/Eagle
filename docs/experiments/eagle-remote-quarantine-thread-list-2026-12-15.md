# Identidades de hilo durante la cuarentena de RemoteCall

Fecha: 15 de diciembre de 2026. Rama aislada
`experiment/eagle-native-quarantine-threadlist-20261215`, desde `b83eedf9`.

`destroyRemoteCall` ya conservaba los puertos de excepción cuando una sesión
quedaba incierta, pero vaciaba `threadList` antes de entregar el objeto al
almacén de sesiones en cuarentena. Este corte conserva esa lista únicamente
cuando `retainExceptionPorts` es verdadero. Un cierre limpio sigue vaciándola.
No cambia PC/LR, firmas PAC, AST, opciones del hilo, puertos, RemoteCall activo
ni las rutas de Prepare o Restore. Los punteros retenidos son evidencia: no se
pueden reutilizar ni desreferenciar sin comprobar de nuevo su identidad y vida.

`verify_remote_call_destroy_idempotent.py` extrae y ejecuta el método nativo
real: comprueba que un cierre limpio descarta la lista, que uno fallido retiene
el mismo objeto con dos identidades y que un segundo cierre fallido no altera
esas identidades ni repite efectos. `verify_eagle_native_names.py` conserva el
pin del archivo anterior y exige que revertir **solo** este bloque recupere su
hash; exige también el hash completo del nuevo archivo y la posición del
bloque después de decidir si se retienen los puertos. El pin no se relajó para
otros cambios del motor.

Este corte mejora la evidencia disponible para una futura recuperación. Las
puertas estrictas de firma PAC y limpieza `EXC_GUARD` permanecen abiertas y
requieren recibos por excepción, lectura posterior y prueba en dispositivo.
No se generó IPA ni se hizo una prueba física.
