# Vida del hilo auxiliar PAC: fallo reproducido

Fecha: 15 de diciembre de 2026. Rama aislada
`experiment/eagle-pac-receipts-impl-20261215`. **Caracterización host de los
cuerpos de producción, sin cambio del motor ni aprobación de compatibilidad.**

`scripts/characterize_pac_helper_lifetime.py` extrae y compila los cuerpos
actuales de `paccleanup` y `remotepac` de `TaskRop/pac.m`. Inyecta un error de
`thread_terminate` después de una respuesta PAC válida y después de un timeout
de `waitexc`. En ambos casos `paccleanup` ignora el error, destruye el puerto de
excepción y libera la pila. En el primer caso `remotepac` devuelve la firma
como si el cierre hubiese terminado. La invocación sin argumentos pasa cuando
reproduce el defecto; `--production-gate` termina con código 2 mientras siga
presente. Este fixture no modela el kernel ni prueba que el hilo siga vivo.

En la fuente pública actual de [XNU `thread_act.c`](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/thread_act.c),
`thread_terminate_internal` espera a otro hilo cuando retorna `KERN_SUCCESS`.
Por tanto, un éxito podría dar una garantía útil según la build y la ruta
Mach concretas. El defecto local comprobable es **ignorar un resultado de
error**; la fuente pública principal no identifica la semántica de todas las
builds admitidas de iOS ni de la transferencia del derecho de puerto.

Una corrección de producción requiere que `remotepac` conserve la identidad
del helper, el puerto, la pila y el mensaje `excmsg` hasta conocer el resultado
de `thread_terminate`, sin declarar éxito si el resultado es fallido o
ambiguo. La ruta incierta debe retener recursos y envenenar el lease nativo
para impedir una sesión nueva; la ruta confirmada puede liberar una sola vez.
Después, `signState` y sus ocho llamadores necesitan respuesta explícita y
recibo de la excepción pendiente: no basta retornar un `BOOL`, pues ello
puede dejar suspendido el hilo objetivo, incluido el principal de
SpringBoard. También se necesita la restauración comprobada de
`TH_IN_MACH_EXCEPTION` en `threadsetstate`; el helper actual deja el bit tras
fallo Mach y borra un bit preexistente tras éxito.

**Decisión de esta rama:** conservar el gate rojo y no promocionar un cambio
parcial. La siguiente implementación debe ejecutar con fallos inyectados los
cuerpos reales del adaptador, del firmador y de los ocho llamadores; luego
necesita en dispositivo admitido prueba del estado, respuesta, vida del hilo y
Restore en la build exacta. Ninguna compilación host justifica una IPA final.
