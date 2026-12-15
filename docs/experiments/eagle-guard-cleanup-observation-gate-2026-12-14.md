# EXC_GUARD: puerta de observación de limpieza productiva

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/eagle-guard-cleanup-gate-2026-12-14`, desde `65d8a87a`.
Este corte solo añade un laboratorio y este documento. No modifica
`thread.m`, `RemoteCall.m`, Prepare ni las matrices públicas de compatibilidad.

## Mapa de la ruta activa

`RemoteCall.m` llama a `injectguardexc` en cuatro sitios: inicialización
general, escaneo activo de SpringBoard iOS 16, escaneo ordinario iOS 16 y
fallback inactivo iOS 16. El setter del primer exception port se ejecuta antes
de cada inyección. En iOS 16, launchd puede acumular ocho hilos inyectados en
`_threadList`; un recibo único perdería propiedad sobre siete de ellos.

Las siete llamadas textuales a `clearguardexc` están en:

| Camino | Lugar y condición | Limpieza de CPU previa |
| --- | --- | --- |
| General | Después de recibir la primera excepción, para cada `_threadList` | No aplica a la ruta no iOS 16. |
| PACIA sin gadget | Antes de responder el estado original | Sí, para el hilo del probe. |
| PACIA antes del primer reply | Antes de enviar el estado que invoca el gadget | Sí, para el hilo del probe. |
| PACIA antes de Restore | Tras recibir la segunda excepción, antes de responder el estado original | Sí; es una segunda limpieza del mismo hilo tras la anterior. |
| iOS 16 timeout | Tras agotar la espera de primera excepción, para cada `_threadList` | Sí. |
| iOS 16 inventario | Antes de responder la primera excepción, para cada `_threadList` | Sí. |
| iOS 16 éxito | Antes de continuar la inicialización, para cada `_threadList` | Sí. |

El probe PACIA es una ruta diagnóstica actualmente deshabilitada por su
bandera estática. Si se habilita y `paciaResult` es nulo, su rama alternativa
responde la excepción sin llamar a ninguno de los dos helpers de limpieza;
este camino también requiere resolución antes de conectar un recibo. Las dos
limpiezas del mismo hilo en el camino exitoso necesitan una transición
idempotente explícita, no dos restauraciones ciegas del mismo recibo.

Antes de llegar a esa rama, la ruta iOS 16 ya llamó al setter del primer
exception port, `injectguardexc` y, cuando hubo `cpuData`, la propagación de
`pending_ast`; añadió los hilos aceptados a `_threadList` y recibió la primera
excepción. En la rama con resultado nulo, el retorno de `statereply` se ignora
y se llama a `destroyRemoteCall`. Durante esa inicialización `_success` es
falso: el teardown pone en cuarentena la sesión por la preparación del guard
y el intento del primer port, conserva los puertos, intenta restaurar las
exception actions iOS 16, pero no recorre `_threadList` para limpiar guard ni
`pending_ast`; al final reemplaza la lista. La bandera está inicializada a
`NO` y no tiene asignación a `YES` en el código actual, comprobación que fija
el script. Por eso este es un **defecto condicional de laboratorio**, no una
falla de salida reproducida en la ruta productiva habilitada hoy. Limpiar a
ciegas en teardown tampoco sería seguro sin los recibos de hilo/CPU.

`clearguardexc` y `rc_ios16_clear_guard_ast_from_cpu` devuelven `void`.
Los llamadores no tienen una lectura posterior que determine si AST y
`cpu.pending_ast` quedaron restaurados. `destroyRemoteCall` administra
exception actions y cuarentenas parciales, pero no conserva un recibo de los
bytes de guard de cada hilo ni puede convertir estas dos funciones `void` en
una restauración verificada. Por eso no es seguro conectar el candidato
experimental solo cambiando el helper.

## Puerta roja reproducible

`scripts/lab_guard_cleanup_observation.py` extrae los cuerpos productivos de
`clearguardexc` y `rc_ios16_clear_guard_ast_from_cpu`, junto con el preflight
de offsets, y los compila con un transporte que puede fallar. En el layout
iOS 16 ejercita ocho hilos. El caso sin fallos observa AST, `pending_ast` y
código de guard restaurados en los ocho. Cuatro fallos inyectados producen
salida `CLEANUP_UNOBSERVED` y código 42 del binario:

| Fallo | Estado que permanece |
| --- | --- |
| Escritura de AST del hilo omitida | `AST_GUARD` activo en el hilo 5. |
| Escritura de `pending_ast` omitida | `AST_GUARD` activo en la CPU del hilo 6. |
| Lectura de AST del hilo entrega cero | Se pierde otro bit original del hilo 4. |
| Lectura de `pending_ast` entrega cero | `AST_GUARD` activo en la CPU del hilo 3. |

El modo normal del script pasa **solo si reproduce** esas cuatro fallas
conocidas. `--require-clean` es la puerta estricta: terminó con código 1 y
enumeró los cuatro casos tanto sin sanitizadores como con ASan/UBSan.
El script también compiló sintaxis iPhoneOS `arm64e`. Está fuera de
`verify_release_suite.py` porque esa puerta estricta debe seguir roja hasta
que la arquitectura productiva pueda observar y propagar Restore.
Las caracterizaciones anteriores de guard de hilo y CPU, y el fixture del
dueño experimental de ocho sesiones, pasaron sin cambios.

## Bloqueo para producción

El resultado necesario es un recibo por hilo reservado **antes** de intentar
instalar el exception port, ligado a sesión, identidad de hilo y CPU y valores
originales de los bloques de 32 bytes. Una escritura incierta debe detener
escaneo/fallback y retener handler y recursos; las limpiezas deben devolver
`restored` o `uncertain` después de lectura posterior. Los siete caminos
deben procesar ese resultado antes de `statereply`, continuación o teardown,
incluida la doble limpieza del probe y los ocho hilos de launchd.
La prueba del setter de handler y la restauración de exception actions deben
compartir el mismo dueño; una llamada que devuelve `false` no prueba que el
handler no haya quedado unido.

El fixture usa memoria simulada y no inmoviliza hilos o CPU reales. No ejecutó
Mach ni DarkSword en iPhone, no prueba Restore físico y no justifica abrir
compatibilidad iOS 26. No se generó IPA.
