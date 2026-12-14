# Recibo EXC_GUARD con layouts extraídos del motor

Rama aislada `experiment/eagle-guard-real-layout-fixture`, derivada de la
integración `e00e3e2b` y del laboratorio de recibos
`experiment/eagle-guard-span-receipt`. `thread.m`, `RemoteCall.m`, `offsets.m`,
Prepare y las puertas de compatibilidad no se modificaron.

El fixture anterior probaba bloques de 32 bytes solapados, pero usaba offsets
pequeños escritos a mano. Ahora la matriz compila las 115 asignaciones reales
de cuatro offsets de excepción y `thread.ast` en `offsets_init()`. El verificador
de recibos ejecuta las 128 combinaciones de 16 versiones y ocho perfiles CPU
contra una memoria contigua de bytes. Para cada layout admisible exige Apply
y Restore de todos los bytes originales; ante una escritura parcial reportada
como fallida exige estado incierto persistente. Para los cuatro casos A10
iOS 18.4/18.5 con `reason`/`type` no contiguos, exige rechazo sin escrituras.

| Ruta sintética | Código | Razón | Tipo | AST | Resultado del candidato |
| --- | ---: | ---: | ---: | ---: | --- |
| iOS 16.0 A15, legacy | `0x320` | — | — | `0x394` | Restauración verificada en memoria simulada |
| iOS 18.4 A10 | `0x358` | `0x320` | `0x324` | `0x3cc` | Rechazo limpio por geometría |
| iOS 18.6.2 A15 | `0x348` | `0x340` | `0x344` | `0x3bc` | Restauración verificada en memoria simulada |
| iOS 26.0 A18 | `0x3a0` | `0x398` | `0x39c` | `0x414` | Restauración verificada en memoria simulada |

Pasaron `verify_guard_receipt_candidate.py`, el adaptador DarkSword y la
matriz normal. Cuatro rutas representativas se repitieron con AddressSanitizer
y UndefinedBehaviorSanitizer; ambos fixtures compilaron en sintaxis iOS
`arm64e`. `verify_guard_exception_offset_matrix.py --strict` terminó en 1,
como se espera mientras continúe el desajuste A10.

El resultado valida el contrato del recibo **en laboratorio**, no el layout
absoluto de una kernelcache ni un efecto de dispositivo. El recibo sigue sin
dueño durante toda la sesión de `RemoteCall`; tampoco envuelve las cuatro
inyecciones, siete limpiezas, `cpu.pending_ast` de iOS 16 ni los handlers
Mach. Una escritura comparada de DarkSword aún reemplaza 32 bytes sin
atomicidad frente al kernel. Este corte no prueba Prepare, Apply, Restore
físico ni compatibilidad adicional de iOS 26. No se generó IPA.
