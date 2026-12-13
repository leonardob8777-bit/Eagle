# Compatibilidad y expansión segura — 2026-12-13

Rama de integración: `integration/eagle-general-visual`. Este registro distingue
admisión de Prepare, disponibilidad del ejecutor de efectos y resultado físico.
No amplía ninguna matriz ni declara compatibilidad nueva.

## Estado observado en el código

| Capa | iPhone elegible con iOS 18.6.2 | iPhone elegible con iOS 26.0 |
| --- | --- | --- |
| Prepare | Admitido por `eagleSupportAssessment` | Admitido por `eagleSupportAssessment`; requiere ejecución real para conocer el resultado |
| Dock e Island Gallery | El ejecutor permite iOS 17/18 y exige sesión, PID y respuesta verificados | Los ejecutores rechazan antes del efecto |
| Renderer nativo de Dock/Island | `eagle_set_aura_studio` admite iOS 17/18 y verifica su host | `eagle_set_aura_studio` devuelve `-5` antes de tocar SpringBoard |
| Estado guardado de efectos | Válido solo para el mismo PID de SpringBoard y release admitida | `EagleSpringBoardEffectIdentity` no presenta un efecto antiguo como vigente |

La matriz de Prepare está en `EagleSources/funcs/isunsupported.swift`. El límite
del ejecutor está en `EagleDockGalleryExecutor.swift`,
`EagleIslandGalleryExecutor.swift` y `EagleSpringBoardEffectIdentity.swift`;
el límite nativo está en `EagleSources/kexploit/pe/rc.m`. Una compilación o una
vista previa en Simulator no demuestra aplicación ni restauración física.
La opción separada de ocultar Island usa una preferencia del sistema y no debe
confundirse con el renderer de Island Gallery; su resultado visual en iOS 26
tampoco está verificado aquí.

La auditoría de lectura encontró un riesgo distinto en iOS 17/18: la ruta
nativa de Dock Restore elimina dos overlays y comprueba la salud del canal,
pero retorna éxito sin releer que ambos tags hayan desaparecido. El ejecutor
Swift sí exige PID estable y el resultado nativo exacto de Restore. Este riesgo
sigue presente en la rama de integración; no se afirma un fallo reproducido en
un iPhone.

La rama aislada `experiment/dock-restore-readback` (`f7a3a4d3`) reproduce en
UIKit un falso éxito cuando la eliminación es no-op con el canal sano. Su
cambio nativo exige que ambos tags estén ausentes y el fixture pasa con
restauración normal, repetida, residuos individuales y lectura fallida. La
compilación Release sin firma produce un ejecutable arm64e. No está integrado:
añade dos lecturas remotas que pueden agotar el presupuesto o fallar por el
host, y necesita medir Restore en un iPhone real antes de afectar la ruta
estable. No amplía iOS 26.

## Puertas para ampliar Dock e Island a iOS 26

1. Registrar modelo exacto, versión y build de iOS, versión/build de Eagle y
   resultado de Prepare en un iPhone de prueba. Conservar diagnóstico y estado
   original antes de cualquier efecto.
2. Investigar el host y el formato que expone SpringBoard en esa combinación,
   comenzando con una sonda de solo lectura. Desarrollar la ruta de iOS 26 de
   forma aislada, con lectura del destino,
   respuesta inequívoca y restauración selectiva. Conservar la ruta 17/18.
3. Probar una operación descartable por superficie: solicitud, respuesta del
   ejecutor, lectura posterior, efecto visible y restauración. Registrar cada
   resultado por separado; detener los intentos si se bloquea la sesión o
   SpringBoard se reinicia.
4. Ampliar los límites de app y motor únicamente para las combinaciones que
   superen esas pruebas. Repetir las comprobaciones de iOS 18.6.2 para detectar
   regresiones y probar la actualización conservando los datos del usuario.

Actualmente solo se confirmó por el usuario la aplicación y restauración de
Dock Custom Media en iOS 18.6.2. No hay prueba física equivalente de iOS 26.0
en esta rama. No se generó un IPA ni se ejecutó Prepare o un efecto en el iPhone
emparejado durante esta revisión.
