# PAC: estado atómico y excepción retenida (laboratorio)

Fecha: 14 de diciembre de 2026. Rama
`experiment/eagle-pac-signstate-atomic-2026-12-14`, desde `e7155121`.
Este corte conserva el motor activo: no cambia `RemoteCall.m`, `pac.m`,
`exc.m`, las puertas de iOS ni el proyecto Xcode.

## Riesgo observado

`signState` devuelve `void`. En la ruta PAC, si `remotepac` devuelve cero o
`UINT64_MAX`, sustituye el resultado por el puntero crudo y luego actualiza
`state->__flags`, PC y LR. Ocho llamadores no pueden distinguir ese fallo; en
varias rutas sigue inmediatamente `statereply`. La comprobación
`characterize_pac_threadsetstate_failures.py` reprodujo 14 traspasos que
reenviarían PC/LR crudos tras fallos inyectados y dos casos LiveContainer que
dejan la excepción pendiente. La protección LiveContainer no cubre todos los
llamadores. Cambiar el retorno a `BOOL` sin un recibo para la excepción
dejaría un hilo remoto suspendido si la firma falla.

## Prueba de composición

Se recuperó `EaglePACStateCandidate.h` del commit experimental `4f45eb42`,
sin reescribir el algoritmo. Su cálculo temporal solo publica flags, PC y LR
cuando ambas firmas devuelven valores válidos. La comprobación
`verify_pac_state_candidate.py` ahora cubre fallo PC, fallo LR después de PC,
`0`, `UINT64_MAX`, salida preexistente y alias entre entrada y salida. Pasó en
macOS normal, con ASan/UBSan y como sintaxis iPhoneOS arm64e.

El fixture Mach descartable `pac_disposable_exception.m` usa el mismo helper
de estado. Tras recibir una excepción real mediante el `exc.m` de Eagle, falla
la firma simulada de PC o LR. En ambos casos el candidato conserva su valor
centinela, el mensaje de excepción no cambia y el derecho send-once sigue
disponible. Un `statereply` fallido con destino nulo tampoco consume ese
derecho. El fixture solo entonces responde una vez con una continuación local
conocida y observa que su hilo reanuda. Pasó en los dos modos en macOS;
un timeout externo de diez segundos limita un hilo detenido.

## Puerta pendiente

La prueba **no** ejecuta `signState` ni `remotepac` reales, no firma punteros
arm64e y no toca SpringBoard. El candidato atómico protege la estructura de
salida, pero no demuestra que el helper PAC remoto haya liberado hilo, puerto
y pila tras una firma parcial. El mensaje Mach del fixture pertenece a un
único hilo conocido; el original de RemoteCall puede contener otro estado y
no dispone todavía de una continuación firmada y verificada para cada uno de
los ocho llamadores.

Antes de conectar el método en producción hacen falta: un resultado explícito
para `signState`, un recibo de la excepción y su derecho de respuesta por
llamador, propiedad de los recursos PAC, una restauración o continuación
válida ante fallo de PC **y** LR, cuarentena si el destino no puede reanudarse,
y fixtures que ejecuten los métodos reales con fallos en cada fase. Después
corresponde validar en un iPhone con modelo/build exactos. La coincidencia de
un candidato atómico con el fixture macOS no abre compatibilidad iOS 26.
No se generó IPA.
