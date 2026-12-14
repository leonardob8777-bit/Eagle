# Candidato de recibo EXC_GUARD, aislado del motor

Rama `experiment/eagle-guard-receipt-candidate`, basada en
`integration/eagle-stability-2026-12-13` (`8f5ccccf`). El header
`EagleGuardReceiptCandidate.h` no está incluido en `thread.m` ni en
`RemoteCall.m`: todavía no cambia Prepare ni una ruta de dispositivo.

## Contrato implementado en laboratorio

- Captura `tro` y `ctid` del hilo antes de mutar. Para la ruta iOS 16 también
  exige que `cpuData` siga apuntando al mismo hilo activo. Comprueba esas
  identidades antes de cada escritura y al cerrar cada fase.
- Captura los valores originales de código, razón/tipo cuando corresponde,
  `thread.ast` y opcionalmente `cpu.pending_ast`. Acepta un cero real y rechaza
  lecturas fallidas, direcciones solapadas y un bit `AST_GUARD` ya presente.
- Aplica razón/tipo/código y activa AST al final; `pending_ast` de CPU es el
  último paso cuando está en el plan. Cada campo usa escritura comparada y
  lectura posterior exacta. La fase distingue captura, aplicación verificada,
  rechazo limpio antes de mutar y mutación incierta.
- La restauración comprueba identidad y valor aplicado antes de recuperar el
  valor **original**, en orden inverso. Una discrepancia o cambio concurrente
  retiene el recibo y no sobrescribe el campo ajeno. Una escritura cuyo
  transporte devolvió fallo deja incertidumbre persistente: leer después el
  valor anterior de ese campo no demuestra que los bytes vecinos estén sanos.

`scripts/verify_guard_receipt_candidate.py` compila y ejecuta el C real con
callbacks de lectura/escritura y fallos inyectados. Pasaron doce escenarios de
layout antiguo, layout iOS 18.4+, CPU iOS 16, lecturas de cero válidas,
lectura fallida, guard previo, escritura fallida sin mutar y tras mutar,
lectura posterior fallida, cambio de `ctid`, cambio de CPU y cambio concurrente
durante Restore. Pasó también sintaxis para `arm64e-apple-ios16.0` y la misma
fixture con AddressSanitizer y UndefinedBehaviorSanitizer en macOS.

## Bloqueos para conectarlo

1. El adaptador real necesita lecturas de 32 y 64 bits que distingan un cero
   válido del fallo y escrituras comparadas para ambos anchos. Eagle ya tiene
   primitivas de comparación, pero el escritor DarkSword modifica un bloque
   de 0x20 bytes y no es atómico frente al kernel. El recibo de campos debe
   abarcar y verificar también los bytes vecinos de cada bloque antes de
   tratar una restauración como completa.
2. `tro`, `ctid`, `cpuData` y offsets deben validarse para la build y el hilo
   concreto. Una comparación justo antes de escribir todavía deja una carrera
   con el kernel; la prueba local no demuestra que el hilo no cambie de CPU ni
   que la excepción llegue correctamente.
3. Las cuatro inyecciones y siete limpiezas de `RemoteCall.m`, incluidos los
   caminos iOS 16 de `pending_ast`, necesitan poseer un recibo durante toda la
   sesión y propagar los tres resultados. También hace falta cuarentena
   persistente: un fallo no puede perderse al salir de una llamada o reiniciar
   la app. Un parche local a `thread.m` dejaría los llamadores inseguros.

El [análisis de todos los llamadores](eagle-guard-exception-receipts-2026-12-13.md)
continúa siendo la lista de integración. Este laboratorio aporta la máquina
de estados y pruebas de fallos, no prueba Prepare ni `EXC_GUARD` en iPhone. No
se generó IPA ni se abrió una puerta de compatibilidad.
