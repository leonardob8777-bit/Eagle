# EXC_GUARD: fallos observados antes de conectar un recibo

Rama aislada `experiment/eagle-exc-guard-receipt-2026-12-14`, base
`be89f416`. No se modificó el motor de producción ni la admisión de modelos.
`scripts/characterize_guard_exception_failures.py` extrae los cuerpos reales
de `injectguardexc` y `clearguardexc`, los compila con transporte inyectable y
ejecuta las rutas anterior y posterior a iOS 18.4. **Un PASS confirma el
comportamiento peligroso actual; no aprueba la recuperación.**

Hallazgos del fixture:

* Una lectura fallida de AST se convierte en cero mediante `ds_kread32`.
  `injectguardexc` devuelve éxito, escribe el bit `AST_GUARD` y descarta otros
  bits que había en el valor real. Ocurre en ambos layouts.
* Una escritura fallida del primer campo de excepción no cambia el retorno de
  `injectguardexc`; AST se activa con el código/razón incompletos.
* En `clearguardexc`, una lectura fallida de AST provoca una escritura de cero
  que puede borrar bits ajenos. La limpieza continúa aun cuando `t_tro` no se
  obtiene. Una escritura fallida puede dejar `AST_GUARD` activo y el retorno
  `void` no permite informar ese estado al llamador.

No basta con adelantar la lectura comprobada de AST: entre esa lectura y la
escritura de AST habría varias escrituras de otros campos, ampliando la ventana
para sobrescribir bits nuevos del hilo activo. Tampoco se puede devolver
`false` tras una escritura comparada fallida: el transporte reescribe 32 bytes
y puede haber mutado el kernel antes de informar el fallo. En iOS 16, los tres
caminos de inyección pueden seguir buscando otro hilo después de un `false`.
Eso podría acumular mutaciones o dejar un hilo esperando una excepción que la
sesión ya no atenderá.

La ruta iOS 16 también escribe `pending_ast` en la CPU observada. La
propagación devuelve `YES` aun si la lectura posterior no ve `AST_GUARD`; sus
tres llamadores ignoran el resultado. La limpieza de `pending_ast` no comprueba
de nuevo que esa CPU siga ejecutando el mismo hilo. El hilo puede migrar entre
captura y limpieza.

Antes de conectar un cambio de escritura/restauración se necesita un recibo
por hilo que conserve `t_tro`, `ctid`, los valores originales de AST, código,
tipo y razón, y distinga fallo limpio de mutación incierta. Todos los cuatro
sitios de inyección y siete de limpieza de `RemoteCall.m` deben propagar ese
estado. Para iOS 16, el recibo debe incluir CPU/`pending_ast`, comprobar la
identidad antes de restaurar y detener la búsqueda ante cualquier mutación
incierta. La prueba en un proceso descartable y luego en el dispositivo/build
objetivo debe confirmar excepción, respuesta y restauración de los campos.
