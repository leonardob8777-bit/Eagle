# EXC_GUARD: dueño de sesión y ocho recibos (laboratorio)

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/eagle-guard-session-candidate-2026-12-14`, desde `32239e2b`.
Este corte no enlaza el candidato en Eagle, no cambia `thread.m` ni
`RemoteCall.m` y no modifica Prepare, Apply, Restore o las matrices públicas.

## Obligaciones descubiertas en la ruta activa

`RemoteCall.m` tiene cuatro llamadas a `injectguardexc`: primera excepción
general, escaneo activo de SpringBoard iOS 16, escaneo de hilos de tarea iOS 16
y fallback inactivo iOS 16. Tiene siete llamadas a `clearguardexc`: limpieza
general, tres caminos del probe PACIA de primera excepción, timeout, inventario
y éxito iOS 16. Los caminos iOS 16 también escriben `cpu.pending_ast` mediante
`rc_ios16_propagate_guard_ast_to_observed_cpu` y
`rc_ios16_clear_guard_ast_from_cpu`. En launchd, iOS 16 intenta inyectar hasta
**ocho hilos a la vez** (`targetSuccessThreadCount=8`); un solo recibo por
sesión eliminaría esa capacidad y dejaría hilos sin propietario.

La ruta activa todavía usa `bool injectguardexc` y `void clearguardexc`.
`thread.m` puede informar éxito tras escrituras no verificadas y la limpieza
no comunica fallo. Un rechazo de inyección después de instalar un handler no
prueba que el handler se haya retirado. Por eso el candidato no se conectó a
producción.

## Contrato que modela el laboratorio

`EGSession` reserva identidad de sesión/hilo **antes** de intentar instalar el
handler. Registra si el handler quedó unido o es incierto. Permite un intento
de guard por attachment; un rechazo limpio conserva la propiedad del handler
hasta que el llamador aporte prueba de detach. Una escritura o lectura final
incierta conserva el recibo y bloquea nuevos intentos, release y teardown.
Restore permanece disponible para el mismo hilo/sesión; un token viejo o un
hilo distinto no puede tocarlo. Cada `EGSession` debe iniciarse con `{0}` y
usarse bajo una reserva nativa serializada.

`EGSessionSet` agrupa ocho slots bajo una identidad nativa. Permite acumular
ocho recibos aplicados para launchd; un slot con setup pendiente o rechazo
limpio bloquea el siguiente candidato hasta detach verificado. Si cualquier
slot queda incierto, detiene **todas** las nuevas inyecciones y mantiene
cuarentena del conjunto. Aún permite intentar Restore de los otros slots;
solo una reconciliación explícita tras verificar los ocho recibos y handlers
libera el dueño. No convierte `EG_RESTORE_VERIFIED` por sí solo en permiso para
liberar un handler. El llamador debe crear también cada `EGSessionSet` con
`{0}` antes de usarlo y serializarlo bajo el lease nativo; leer sus campos sin
inicializar sería comportamiento indefinido en C. Los fixtures comprueban el
estado vacío inicial antes de reservar hilos.

## Evidencia local

`python3 scripts/verify_guard_session_candidate.py` pasó en macOS, con
AddressSanitizer/UndefinedBehaviorSanitizer y como sintaxis iPhoneOS `arm64e`.
El fixture reutiliza el transporte de bytes y escritor de 32 bytes del
recibo anterior. Ejercita ciclo moderno y antiguo con `cpu.pending_ast`,
reservación previa al handler, token caducado, rechazo limpio, fallo de
escritura parcial, cambio tardío tras Restore, ocho inyecciones simultáneas
de launchd, límite del noveno hilo y fallo incierto en el quinto que impide
el sexto mientras permite restaurar los cuatro primeros. El script fija el
inventario actual de cuatro inyecciones, siete limpiezas, dos helpers de CPU
y el objetivo launchd de ocho. Comprueba además que el header no está incluido
en las rutas nativas activas.

Esto **no** ejecuta las ramas reales de `RemoteCall.m`, no comprueba un handler
Mach, un hilo de kernel ni una CPU en iPhone. La prueba de detach es un booleano
externo para ensayar la política de propiedad; su fuente real aún falta.

## Antes de considerar integración

1. Añadir un dueño real dentro de la sesión RemoteCall y reservarlo antes de
   `setExceptionPortOnThread`, cubriendo handler, puertos y lease nativo. La
   sesión debe retener el conjunto al destruirse si algún resultado es
   incierto; no puede reutilizar la misma instancia ni liberar recursos.
2. Construir planes desde offsets y `tro`/`ctid` comprobados por build.
   Verificar el layout A10 iOS 18.4/18.5 actualmente incoherente antes de
   admitirlo. El recibo no estabiliza la vida del hilo o `cpuData` tras la
   última lectura.
3. Propagar resultados limpio/aplicado/incierto por las cuatro inyecciones,
   siete limpiezas y helpers de `pending_ast`. Un handler incierto o un guard
   incierto detiene escaneo/fallback; Restore verificado y detach con lectura
   posterior preceden cualquier `statereply` o teardown que dependa de ellos.
   El objetivo launchd de ocho hilos debe conservarse.
4. Probar en fixtures los métodos reales de RemoteCall con fallos inyectados
   antes y después de instalación, escritura, primera excepción, timeout,
   limpieza y cierre. Después, en iPhone de prueba con build/modelo exactos,
   registrar handler, hilo, AST, excepción, restauración y ausencia de reinicio.

La escritura DarkSword de 32 bytes no es atómica frente al kernel. Un readback
correcto en el fixture no demuestra que esos campos permanezcan estables en
un dispositivo. No se generó IPA ni se abrió compatibilidad iOS 26.
