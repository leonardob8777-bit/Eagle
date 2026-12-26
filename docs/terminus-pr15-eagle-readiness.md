# Terminus PR #15 y compatibilidad de Eagle

## Qué demuestra el PR

El PR [#15](https://github.com/Revealer-team/Terminus/pull/15) añade el
perfil `iPhone16,2` / `24A446` y afirma validación física de lectura,
escritura, `getpid` remoto y un overlay de SpringBoard. Su head consultado
es `ae75bf8d2dc953b8dfd2ffc2cd852a90fe83aeb0`.

Eso establece una capacidad documentada de Terminus para esa combinación.
No establece que Eagle pueda preparar el dispositivo ni que sus renderers
de Dock, Island, Aura, Card o Passcode puedan usar ese transporte.

## Estado que Eagle comunica

Eagle separa cuatro hechos:

| Estado | Significado |
| --- | --- |
| `Profile detected` | El modelo y la build coinciden con una entrada conocida. |
| `Kernel diagnostic available` | Puede intentarse el chequeo aislado de lectura/escritura y restauración del kernel. |
| `SpringBoard diagnostic route` | Existe una ruta de demostración documentada para la combinación exacta. El resultado se registra y la sesión se cierra. |
| `Eagle effect unavailable` | No existe un proveedor de Eagle admitido que conecte Apply, Restore y readback de ese efecto. |

El PR #15 se muestra como **candidato upstream** cuando el dispositivo es
`iPhone16,2` / `24A446`; no se añade a la tabla de perfiles activos de Eagle
ni se presenta como Prepare o Aura funcional.

## Funciones que pueden mantenerse con mecanismos autorizados

- La detección de modelo, build, versión de iOS y hardware Dynamic Island.
- El diagnóstico aislado de Terminus, con sesión cerrada antes de volver a
  Eagle.
- El registro de intentos, PID de SpringBoard, etapa, resultado, timeout y
  limpieza.
- La exportación solicitada de un kernelcache ya guardado localmente.
- Las personalizaciones que ya funcionan mediante DarkSword y las rutas
  propias de Eagle que no dependen de SpringBoard remoto.
- La interfaz de Aura Studio, sus previews, borradores, Restore local y
  mensajes de función no disponible.

## Funciones pendientes

Prepare completo, acceso de archivos, Dock, Island, Aura, Card, Passcode y
fondos necesitan un proveedor que entregue una sesión estable con identidad
de SpringBoard, llamadas estructuradas, lectura/escritura remota,
readback, operación de hilo principal y cierre verificable. La demo de
Terminus y el resultado de un overlay no entregan por sí solos ese contrato.

Cada función debe permanecer bloqueada hasta tener una prueba física de
Apply, readback y Restore en el dispositivo/build exactos. Una prueba de
kernel no debe cambiar el estado de esa admisión.

## PAC: hecho confirmado y pendiente

Está confirmado que la ruta Duo del PR usa punteros y estado autenticados del
proceso objetivo, con validaciones de layout específicas. También está
confirmado que el PR documenta un milestone remoto en un dispositivo exacto.

No está confirmado que todos los dispositivos con perfil de kernel compartan
la misma ruta de SpringBoard, que la demo sea reutilizable como sesión viva de
Eagle, ni que un resultado de overlay proporcione los buffers y readback que
requieren los renderers. Esas son preguntas de portabilidad y de contrato de
sesión, no se convierten en una afirmación de compatibilidad por inspección.

Eagle no modifica el acceso de DarkSword, no depende de Lara ni de Cyanide y
conserva el IPA 122 como artefacto independiente.

## Pruebas añadidas

`EagleTerminusProfile` ahora expone readiness separado de la detección del
perfil y conserva `eagleEffectsAvailable == false` hasta que exista un
proveedor admitido. `EagleTerminusKernelCard` muestra esa distinción y
reconoce el candidato del PR #15 sin desbloquear funciones.
