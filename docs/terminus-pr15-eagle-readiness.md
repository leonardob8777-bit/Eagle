# Terminus PR #15 y compatibilidad de Eagle

## Qué demuestra el PR

El PR [#15](https://github.com/Revealer-team/Terminus/pull/15) añade el
perfil `iPhone16,2` / `24A446` y afirma validación física de lectura,
escritura, `getpid` remoto y un overlay de SpringBoard. Su head consultado
es `ae75bf8d2dc953b8dfd2ffc2cd852a90fe83aeb0`.

Eso establece una capacidad documentada de Terminus para esa combinación.
No establece que Eagle pueda preparar el dispositivo ni que sus renderers
de Dock, Island, Aura, Card o Passcode puedan usar ese transporte.

## Estado que Eagle comunica e integra

Eagle separa cuatro hechos:

| Estado | Significado |
| --- | --- |
| `Profile detected` | El modelo y la build coinciden con una entrada conocida. |
| `Kernel diagnostic available` | Puede intentarse el chequeo aislado de lectura/escritura y restauración del kernel. |
| `SpringBoard diagnostic route` | Existe una ruta de demostración documentada para la combinación exacta. El resultado se registra y la sesión se cierra. |
| `Eagle effect unavailable` | No existe un proveedor de Eagle admitido que conecte Apply, Restore y readback de ese efecto. |

Eagle incorpora la ruta de acceso KRW del PR #15 (`iPhone16,2` / `24A446`) en
`EagleSources/Terminus/sources/krw` (`target_profile.m`, `krw.m`, `krw_api.m`),
en `EagleTerminusProfile` (`.iPhone16_2_24A446`), en `EagleTerminusSelfIdentity`
(VA de 39 bits y descriptor PID-hash `0xfffffff00b3a4208`) y en el preflight de
SpringBoard (`EagleTerminusSpringBoardDemoRouteDuo24A446Phone16`). Esto permite
ejecutar en `iPhone16,2` / `24A446` el diagnóstico aislado de lectura,
escritura y restauración del kernel y exportar el kernelcache guardado, pero
**no** presenta ni desbloquea Prepare completo, Dock, Island, Aura, Card ni
Passcode (`eagleEffectsAvailable == false`). La ruta Duo RemoteCall de upstream
retiene el manejador de excepciones (`target_handler_retained=1`,
`reboot_required=1`) y usa esperas sin límite de tiempo, por lo que no se
ejecuta como proveedor de efectos de Eagle.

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
conserva los artefactos IPA 122 y 123 intactos.

## Pruebas añadidas

`EagleTerminusProfile` incluye `.iPhone16_2_24A446` con readiness separado de
la detección del perfil y conserva `eagleEffectsAvailable == false` hasta que
exista un proveedor admitido. `EagleTerminusKernelCard` ofrece la comprobación
KRW aislada para el perfil del PR #15 y explica explícitamente por qué Preparar
y los efectos de Eagle permanecen bloqueados.
