# EXC_GUARD: resultado de la puerta estricta

La puerta `python3 scripts/lab_guard_cleanup_observation.py --require-clean`
termina con código 1. En las compilaciones normal y ASan/UBSan reproduce los
cuatro fallos `drop-thread`, `drop-cpu`, `zero-thread-read` y `zero-cpu-read`.
El modo normal termina con código 0 porque caracteriza esos fallos; no declara
la limpieza verificada.

## Límite del contrato actual

El fixture omite **todas** las escrituras destinadas al AST del hilo 5 o de la
CPU del hilo 6 durante la ejecución completa. Por tanto, ningún número de
reintentos con `ds_kwrite32` puede dejar esos campos restaurados. La condición
literal de `--require-clean` (memoria restaurada en los ocho hilos pese a esos
fallos permanentes) no es alcanzable mediante el transporte modelado. Cambiar
solo el helper, o hacer que el fixture acepte un intento como éxito, ocultaría
un estado de kernel no restaurado.

Las lecturas `ds_kread32` tampoco distinguen un cero válido de un fallo de
lectura. `clearguardexc` y `rc_ios16_clear_guard_ast_from_cpu` devuelven `void`;
sus siete llamadores no pueden detener una respuesta o continuación en función
de un readback fallido. `ds_kread_checked` y los escritores comparativos
existen, y `EagleGuardReceiptCandidate.h` prueba recibos y cuarentena en un
laboratorio aislado, pero ese contrato todavía no posee en producción el
handler, los ocho hilos posibles, la identidad de CPU y las siete salidas.

## Decisión de esta revisión

Se compiló y ejercitó el adapter y el recibo aislados, incluyendo sanitizadores
y sintaxis `arm64e`. Un intento de conectar el adapter nativo sin migrar
simultáneamente todos los llamadores se revirtió: habría dejado dos contratos
de limpieza en el motor. Los archivos productivos de EXC_GUARD y el fixture
estricto conservan sus condiciones anteriores.

Para cerrar esta puerta se necesita un dueño por sesión e hilo creado antes de
instalar cada exception port, captura verificable de handler y campos de
kernel, inyección y restauración con recibos, y propagación de `restored` o
`uncertain` por los siete caminos antes de cualquier reply o continuación.
Una escritura omitida permanentemente debe llevar a cuarentena, nunca a una
declaración de Restore. Hace falta un fixture de flujo completo que compruebe
esa cuarentena y, después, prueba en dispositivo de handler, AST, CPU y
restauración real. No se obtuvo esa prueba física en esta revisión.
