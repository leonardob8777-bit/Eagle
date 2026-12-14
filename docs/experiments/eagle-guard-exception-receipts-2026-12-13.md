# EXC_GUARD: recibos necesarios antes de cambiar la ruta nativa

Rama de investigación: `experiment/eagle-guard-exception-receipts`, basada en
`integration/eagle-stability-2026-12-13` (`f48ee1d2`). Esta revisión es de
lectura: no cambia Prepare, RemoteCall ni los límites de compatibilidad.

## Riesgo observado

`TaskRop/thread.m:injectguardexc` comprueba `tro` con una lectura que no informa
errores, escribe código de excepción, razón y tipo según la versión, y luego
activa `AST_GUARD`. Las escrituras usan `ds_kwrite32` o `ds_kwrite64`, cuyo
resultado no se puede verificar; la función devuelve éxito después de haberlas
intentado. `clearguardexc` devuelve `void`, limpia el AST y pone a cero los
campos de excepción sin conservar el valor anterior. Un error de lectura puede
parecer un cero válido. La máscara `~AST_GUARD | 0x80000000` no es por sí misma
un fallo: el segundo término ya está incluido en el primero.

Hay **cuatro** llamadas de inyección en `TaskRop/RemoteCall.m`: una en la ruta
general (`1948`) y tres en iOS 16 (`4072`, `4198`, `4268`). La ruta general
pone la sesión en cuarentena tras un fallo. Las rutas iOS 16 pueden seguir
buscando otro hilo o intentar el fallback después de instalar un puerto de
excepción en el candidato. Las **siete** llamadas de limpieza (`2009`, `3162`,
`3171`, `3197`, `4312`, `4368`, `4379`) no reciben un resultado con el que
detener el trabajo o impedir una limpieza nativa insegura.

En iOS 16, `rc_ios16_propagate_guard_ast_to_observed_cpu` y
`rc_ios16_clear_guard_ast_from_cpu` (`RemoteCall.m:2830–2875`) también
modifican `pending_ast` de la CPU con escritura sin resultado comprobable. La
primera función devuelve `YES` aunque la lectura posterior no confirme el bit.
La segunda devuelve `void`. Un recibo que solo cubra `thread.m` dejaría esta
mutación fuera de la restauración.

DarkSword ofrece `ds_kwrite32_checked_compare`, que lee el bloque antes de
escribir y comprueba cuatro bytes después, pero su transporte todavía
reescribe 32 bytes y no es atómico frente al kernel. No existe una operación
equivalente comprobada para ocho bytes. Un retorno `false` después del intento
de escritura puede significar **mutación incierta**, no ausencia de cambio.

## Contrato de una corrección completa

1. Reservar en la sesión de RemoteCall un recibo **antes de la primera
   escritura**. Debe incluir dirección del hilo, `tro`, `ctid`, versión y
   offsets, AST original, código original y, desde iOS 18.4, razón y tipo
   originales. Si se usa la ruta de CPU iOS 16, añadir dirección de `cpuData`,
   hilo activo observado y `pending_ast` original. Rechazar un AST guard ya
   activo que no pertenezca a este intento.
2. Leer todos los campos con una API que distinga un cero real de un fallo.
   Validar punteros, rangos, alineación, identidad y que el hilo no haya sido
   sustituido entre lectura y escritura. Implementar una escritura de 64 bits
   con comparación y lectura posterior; conservar la advertencia sobre la
   reescritura de 32 bytes del transporte.
3. Aplicar los campos de información comprobando cada paso y activar
   `AST_GUARD` **al final**. Devolver un resultado de tres estados: aplicado,
   fallo limpio antes de mutar o mutación incierta. Si falla la comprobación
   posterior, conservar el recibo y bloquear reintentos hasta descargarlo o
   poner la sesión en cuarentena. No convertir un fallo de transporte en
   «no se inyectó».
4. En iOS 16, vincular la propagación y retirada de `pending_ast` al mismo
   recibo. Antes de restaurar, volver a comprobar que `cpuData` corresponde al
   hilo que se observó; una CPU que cambió de hilo no se debe sobrescribir a
   ciegas. Conservar estado incierto cuando no se pueda confirmar la retirada.
5. La limpieza debe recibir el recibo, confirmar identidad, comparar cada
   campo con el valor aplicado y recuperar **su valor original**. Solo puede
   descargar el recibo tras leer de nuevo todos los campos, incluido AST y
   `pending_ast` cuando corresponda. Un cambio concurrente o una lectura
   fallida requiere cuarentena y retención de los puertos necesarios.
6. Propagar ese resultado en las cuatro rutas de inyección y siete de
   limpieza, incluidos los probes de primera excepción PAC, timeout e
   inventario. Detener escaneo/fallback de iOS 16 cuando ya se instaló un
   handler o existe mutación incierta. El teardown no debe usar un recibo
   incompleto como prueba de restauración ni liberar la reserva nativa si
   quedan handlers/AST sin verificar.

## Pruebas antes de promoción

- Fixture que ejecute las funciones nativas reales con lecturas cero válidas,
  lecturas cortas, fallos antes y después de escribir, cambios concurrentes de
  campo y de identidad `tro`/`ctid`, AST guard previo, y restauración repetida.
  Debe cubrir tanto el formato anterior a iOS 18.4 como razón/tipo/código
  posteriores, y los 32 y 64 bits del transporte.
- Fixture de los caminos de RemoteCall: fallo limpio, mutación incierta y
  limpieza fallida en las cuatro inyecciones, siete limpiezas y propagación de
  CPU iOS 16. Confirmar que no hay otro candidato, `statereply`, uso remoto o
  liberación de puertos cuando permanece un recibo incierto.
- Ejecutar los verificadores de límites nativos, la suite de regresión y una
  compilación Release iOS `arm64e` sin firma. Estas pruebas solo comprueban
  contratos locales y compilación.
- En dispositivos de prueba con modelo y build exactos, registrar el estado
  anterior, Apply, lectura de AST/campos, llegada o ausencia de la excepción,
  cierre del hilo, restauración y ausencia de reinicio. Probar al menos una
  ruta iOS 16 y otra iOS 18.4 o posterior antes de promover el cambio. La
  actividad del kernel puede alterar campos entre lecturas; un fixture no
  demuestra ese comportamiento físico.

**Estado:** no se implementó el cambio. No hay IPA, ejecución de Prepare,
inyección ni restauración física de `EXC_GUARD` en esta revisión. Una corrección
limitada a `thread.m` dejaría abiertas las rutas de CPU y los reintentos de
iOS 16 descritos arriba.
