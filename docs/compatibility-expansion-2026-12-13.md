# Compatibilidad y expansión segura — 2026-12-13

> Este documento conserva el estado y las decisiones de diciembre 13–15.
> La matriz de admisión y los candidatos actuales para pruebas comunitarias
> están en [Compatibilidad para pruebas de la comunidad](compatibility-community-candidates-2026-12-20.md).

Rama de integración: `integration/eagle-stability-2026-12-13`. Este registro distingue
admisión de Prepare, disponibilidad del ejecutor de efectos y resultado físico.
No amplía ninguna matriz ni declara compatibilidad nueva.

## Estado observado en el código

| Capa | iPhone elegible con iOS 18.6.2 | iPhone elegible con iOS 26.0 |
| --- | --- | --- |
| Prepare | Admitido por `eagleSupportAssessment` | Admitido por `eagleSupportAssessment`; requiere ejecución real para conocer el resultado |
| Dock e Island Gallery | El ejecutor permite iOS 17/18 y exige sesión, PID y respuesta verificados | Los ejecutores rechazan antes del efecto |
| Renderer nativo de Dock/Island | `eagle_set_aura_studio` admite iOS 17/18 y verifica su host | `eagle_set_aura_studio` devuelve `-5` antes de tocar SpringBoard |
| Estado guardado de efectos | Válido solo para el mismo PID de SpringBoard y release admitida | `EagleSpringBoardEffectIdentity` no presenta un efecto antiguo como vigente |

El **Resumen de soporte** exporta ahora la admisión de Prepare y la puerta local
del renderer en líneas distintas. Se genera con datos locales; no ejecuta
Prepare, `RemoteCall` ni una operación de efecto. En iOS 26 admitido para
Prepare, informa `blocked [iOS renderer version]` y no afirma que Prepare haya
terminado correctamente. Véase
[`experiments/ios26-renderer-diagnostic-2026-12-13.md`](experiments/ios26-renderer-diagnostic-2026-12-13.md).

La matriz de Prepare está en `EagleSources/funcs/isunsupported.swift`. El límite
del ejecutor está en `EagleDockGalleryExecutor.swift`,
`EagleIslandGalleryExecutor.swift` y `EagleSpringBoardEffectIdentity.swift`;
el límite nativo está en `EagleSources/kexploit/pe/rc.m`. Una compilación o una
vista previa en Simulator no demuestra aplicación ni restauración física.

### Identidad de hardware en Prepare (revisión del 15 de diciembre)

La versión de iOS por sí sola no demuestra que el motor pueda ejecutarse en el
hardware. La evaluación anterior admitía identificadores ajenos a iPhone/iPad
(`arm64` del Simulator o `Mac14,2`) y familias futuras desconocidas (`iPhone19,*`
o `iPad18,*`) cuando la versión estaba en rango. Prepare rechaza ahora esos
identificadores como `device.hardware.unverified` antes de iniciar DarkSword.
La familia iPhone 18 y la iPad 17 conservan su rechazo separado por MIE. Los
identificadores de iPhone hasta la familia 17 y de iPad hasta la familia 16
mantienen la admisión anterior; esto describe el alcance de la ruta actual,
no prueba que cada modelo o efecto funcione físicamente. Una familia futura
necesita evidencia y una ruta del motor propia antes de ampliar la matriz.

Las dos matrices automatizadas de Prepare pasan ahora 62/62 casos. Incluyen
regresiones positivas para iPhone 16 Pro con iOS 18.6.2, iPad13,1 e iPad16,3;
negativas para M5, versiones excluidas, Simulator, Mac e identificadores
futuros; y conservan la variante privada de laboratorio para iPhone 16 con
iOS 18.5. La Galería Card, Styles y Custom Media siguen permitiendo vistas
previas locales sin Prepare. Sus operaciones de Apply requieren después las
comprobaciones de acceso, archivo y ejecutor de cada función. Las pruebas de
matriz no ejecutaron Prepare, escritura de archivos, Apply ni Restore en un
dispositivo físico.

La opción separada de ocultar Island usa una preferencia del sistema y no debe
confundirse con el renderer de Island Gallery; su resultado visual en iOS 26
tampoco está verificado aquí.

## Superficies adicionales revisadas

| Función | Puerta actual en iOS 26.0/26.0.1 elegible | Evidencia pendiente |
| --- | --- | --- |
| Island Aura heredado | Rechazado antes de iniciar una sesión remota; el nativo devuelve `-5` fuera de iOS 17/18 | Renderer propio y aplicación/restauración física |
| Battery Aura | Rechazado por interfaz y nativo | Host y efecto físico |
| Custom Media y Scenes de Dock/Island | Importación y vista previa locales disponibles; Apply/Restore requieren renderer 17/18 | Efecto físico y restauración |
| Ocultar fondo del Dock | Rechazado por interfaz y controlador fuera de 17/18 | Archivos de material, formato y restauración |
| Ocultar Island del sistema | Preferencia intentable tras Prepare; `HideDockIslandView` y el acceso duplicado de `GestaltView` comprueban la escritura y recuperan el estado anterior cuando pueden verificarlo | Efecto visible tras reinicio y restauración física en iOS 26 |
| Passcode y Card | Rutas de archivos intentables tras acceso; incluyen backup, lectura posterior y rollback | Destino, formato, efecto visible y restauración física |
| Home Icon Neon y App Name Color | Rutas remotas intentables tras Prepare, con validación de jerarquía, lectura parcial y límite de descripción remota | Topología y resultado visual/restauración en iOS 26 |
| Live Icons | Ruta nativa especial para iOS 26, con conteo de cambios, PID y transporte; conserva el icono anterior si falla la preparación del reemplazo | Lectura posterior de cada icono y efecto/restauración física |

La revisión encontró que `IslandAuraView` permitía llegar al antiguo
`eagle_set_island_aura` con iOS 26. La rama nativa `iosMajor >= 18` habría
tratado iOS 26 como iOS 18. Se corrigió con una comprobación antes de `rcinit`
en la interfaz y otra antes de iniciar la operación nativa. Las rutas 17/18
siguen pasando por el mismo código. Esta corrección no amplía el renderer.

El interruptor duplicado de ocultar Island en `GestaltView` también se reforzó:
para esa preferencia solamente, guarda el plist previo, exige lectura exacta
tras escribir y recupera los bytes anteriores si la escritura fue parcial.
Reset usa la misma ruta. Cuando el dominio no existía y su creación falla, no
hay una eliminación protegida segura que permita demostrar la ausencia previa;
se informa estado no verificado, nunca éxito. Los demás interruptores Gestalt
conservan su ruta anterior. La lectura del plist no demuestra por sí sola el
resultado visual después de respring/reinicio.

Apple describe cambios visuales de iOS 26, incluidos Dock e iconos Liquid
Glass, pero no publica la estructura privada de SpringBoard que Eagle usa
para aplicar un tema. Véase [el anuncio del diseño de iOS 26 de Apple](https://www.apple.com/newsroom/2025/06/apple-introduces-a-delightful-and-elegant-new-software-design/).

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

Una revisión posterior encontró además que su fixture no reproduce un fallo
del retorno de `eagle_main_read` con `succeededOut = true`: podría interpretar
un valor no leído como ausencia. Véase la
[revisión de Dock Restore](experiments/eagle-dock-restore-readback-2026-12-15.md).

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

A fecha de esta revisión (13 de diciembre), solo se había confirmado por el
usuario la aplicación y restauración de Dock Custom Media en iOS 18.6.2. No
había una prueba física equivalente en iOS 26.0. Durante esta revisión no se
generó un IPA ni se ejecutó Prepare o un efecto en el iPhone emparejado.

## Actualización del 15 de diciembre

El usuario [comunicó que Prepare funcionó en iOS 26](experiments/eagle-device-feedback-ios26-prepare-20261215.md),
pero el modelo (cree 15 Pro Max o 14 Pro Max), la build exacta de iOS y el IPA
no están confirmados. Este resultado se registra aparte del efecto visible de
cada función.

**Aclaración posterior del 20 de diciembre:** el usuario aportó el IPA de
prueba 1.0.7 (102) y precisó que no conoce con certeza el modelo, la versión
de iOS ni el efecto de Apply o Restore. Recuerda la activación de Hide Island
en una combinación que la versión pública marcaba como no compatible. El
[registro actualizado](experiments/eagle-device-feedback-ios26-prepare-20261215.md)
contiene la huella del IPA. El archivo es distinto de las builds 102 y 103 de
integración. Los límites del renderer de Dock/Island/Aura de esta rama siguen
en iOS 17/18; la activación de Hide Island usa otra preferencia y no prueba
esos efectos.

El aviso de «Ocultar Island» en iOS 26 distingue ahora el valor de la
preferencia verificado por Eagle del efecto visible tras respring y reinicio.
Restore informa que el ajuste está desactivado, tanto si la clave está ausente
como si está presente con valor `false`. No cambió su admisión ni la puerta del
renderer de temas Dock/Island.

La restauración de dígitos de Passcode desde Styles verifica ahora la retirada
de su registro de recuperación antes de declarar éxito. Si ya verificó las
imágenes restauradas pero no puede confirmar la limpieza, informa un estado
incierto, conserva Undo y continúa con Card y fondos. El mensaje pide pausar
los cambios de Styles hasta revisar el estado, porque el registro puede haber
desaparecido tras la retirada y antes de la comprobación final. Véase
[el análisis y las pruebas de limpieza](experiments/eagle-styles-passcode-restore-cleanup-2026-12-15.md).
Esta corrección no demuestra todavía la restauración física de Styles Passcode
ni cambia la compatibilidad de iOS 26.

Antes de escribir un tema Passcode de Styles, Eagle relee ahora todas las
variantes y exige que sus rutas y bytes coincidan con la instantánea guardada
para Undo. Si la caché cambió durante la preparación o descarga, detiene los
dígitos sin escribirlos. El preflight reduce esa ventana de carrera; no ofrece
un bloqueo atómico frente a otra escritura externa entre la última lectura y
el primer write. El fixture integrado prueba cambio de bytes y aparición de
una variante nueva antes de Apply.
