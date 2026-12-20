# Candidato de efectos nativos en iOS 26.0 y 26.0.1

## Alcance

El motor DarkSword existente puede admitir Prepare en hardware elegible con
iOS 26.0/26.0.1. Este cambio permite intentar Island y Dock por separado
después de Prepare. No declara que el resultado sea visible ni que Restore
funcione en un teléfono con iOS 26: no hay prueba física de esta ruta.
iOS 26.0.2, 26.1+ y hardware excluido por el motor no entran en ella.

La rama iOS 17/18 conserva sus descubridores y renderizadores. La ruta
iOS 18 que modifica la superficie adaptable de Island nunca recibe iOS 26.
No se ha importado código de otro motor.

## Island

La ruta nueva exige una ventana visible de clase
`SBSystemApertureWindow` con límites plausibles. Tint devuelve `-17`,
porque el destino nativo de iOS 18 no está identificado en iOS 26.
Las otras variantes colocan un hijo etiquetado en esa ventana. Antes de
Apply se comprueba que no haya etiquetas de staging, rollback o bloom
anteriores; en caso ambiguo se devuelve `-24` sin borrar el tema activo.
El instalador conserva el core anterior durante la preparación y verifica
el nuevo antes del cambio. Restore elimina las etiquetas de Eagle y exige
lectura posterior; si falta el host, devuelve `-18`.

## Dock

La inspección offline del Simulator iOS 26.5, build 23F77, halló la ruta
`SBRootFolderView.dockView` y la clase `SBDockView`. Es una hipótesis para
26.0/26.0.1, no un host confirmado en dispositivo. La nueva ruta exige
ambas clases, una ventana y límites plausibles. Si falla, devuelve `-20`
antes de cambiar un tema.

Apply inspecciona únicamente hijos directos del Dock y rechaza estados de
staging/rollback ambiguos. La inspección de iOS 26 usa el hilo principal
de SpringBoard y exige un recibo de lectura incluso si el conteo es cero;
el lector histórico de iOS 17/18 permanece separado. Conserva con
referencia los dos hijos previos,
prepara dos hijos nuevos, instala el recurso visual de Gallery cuando
corresponde y verifica sus etiquetas y su pertenencia al Dock. Solo entonces
promueve los nuevos y retira los anteriores. En un fallo intenta quitar los
nuevos y restaurar los antiguos; un rollback incierto devuelve `-24`.
Esta ruta no cambia clipping, bordes ni sombras del Dock original.

Restore inspecciona hasta 16 hijos directos y selecciona todos los que
tienen una de las seis etiquetas Eagle, incluidos duplicados, staging y
rollback tras una operación interrumpida. Retiene y prevalida cada uno,
los retira sin tocar hijos stock y vuelve a leer la ausencia de todas las
etiquetas. Cada lectura exige confirmación de entrega y retorno: un conteo
cero sin lectura confirmada no demuestra que el Dock esté limpio. Un error
parcial devuelve `-19`; si la
sesión sigue sana, otro Restore puede quitar las etiquetas restantes. Si
RemoteCall falla o vence el tiempo, no se puede garantizar que el aspecto
anterior siga intacto. La interfaz debe retirar la insignia de aplicado y
poner la sesión en cuarentena en ese caso.

Los resultados `0` de Restore y positivos de Apply significan lectura
nativa correcta en SpringBoard. No prueban por sí solos que el efecto sea
visible en Home Screen, que sobreviva un cambio de app o que persista tras
reiniciar.

## Funciones que siguen pendientes

Battery Aura conserva su puerta nativa de iOS 17/18. Su ruta busca hasta
32 vistas entre varias raíces del status bar y modifica la clase de cada
vista con una subclase Objective-C. Restore cuenta vistas restauradas; no
demuestra una transacción completa de un host iOS 26. Abrirla cambiando
solo la versión expondría un riesgo distinto del overlay etiquetado de
Island/Dock.

Los proyectos [W0lfSword](https://github.com/kaffeindecaf/W0lfSword) y
[ClearSword](https://github.com/TheRealClarity/ClearSword) anuncian rangos
del exploit de kernel, pero no demuestran los hosts y Restore de estos
efectos Eagle. [worse_query](https://github.com/forcequitOS/worse_query)
y las rutas hotd0g de [WQFiles](https://github.com/kolbicz/WQFiles/releases)
son alternativas de acceso a archivos, no renderizadores de SpringBoard.
La comparación detallada y las licencias están en
[alternativas al motor](../architecture/eagle-engine-alternatives-2026-12-15.md).

## Comprobación disponible

- Build Debug para dispositivo iOS sin firma: `BUILD SUCCEEDED`.
- `scripts/verify_eagle_ios26_renderer_native_contract.py`: pasó los
  invariantes de host antes de escritura, staging, rollback, Restore y
  separación de iOS 17/18. Es una comprobación de código fuente.
- `scripts/verify_eagle_ios26_dock_staging_cleanup.py`: extrajo el helper
  nativo y simuló un fallo de lectura después de adjuntar staging. Verificó
  que el llamador conserva la referencia y trata de retirar ambos hijos,
  incluso si el primer retiro falla.
- `scripts/verify_eagle_ios26_dock_restore_duplicates.py`: extrajo el
  snapshot de Apply y Restore nativos. Apply leyó los hijos por la ruta de
  hilo principal con recibo; rechazó un conteo cero sin recibo y etiquetas
  duplicadas. Dos hijos Eagle con el mismo tag se retiraron
  sin retirar un hijo stock; un fallo parcial devolvió error y un segundo
  Restore retiró el residuo. Un conteo cero cuya lectura falló, antes o
  después de retirar los hijos, devolvió error. Son mocks, no llamadas
  remotas al dispositivo.
- `scripts/analyze_eagle_dock_restore_gap.py`: pasó el fixture previo de
  Restore de Dock y fallos de transporte. Ese fixture cubre la ruta anterior.
- La prueba UIKit de Pulse en Simulator iOS 26.5 pasó; no ejecuta RemoteCall.
- `scripts/verify_dock_aura.py` no se ejecuta en el estado anterior del
  proyecto: busca la declaración antigua `static void
  eagle_aura_remove_dock_overlay`, que hoy devuelve `bool`.

Falta registrar en un iPhone real el identificador de modelo, build de iOS,
build de Eagle, Prepare, Apply, efecto visible, Restore y cualquier reinicio.
Un fallo de host debe producir reporte sin insignia de éxito. Un timeout o
rollback incierto requiere recuperar la sesión antes de otro intento.
