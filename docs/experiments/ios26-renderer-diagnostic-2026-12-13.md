# Diagnóstico local del renderer en iOS 26

Esta rama experimental conserva intactas las puertas de Apply y Restore. No
incluye una sonda remota de SpringBoard ni habilita el renderer en iOS 26.

## Cómo obtener datos útiles sin tocar SpringBoard

En Eagle, abre **Compatibilidad → Resumen de soporte → Compartir**. El texto
incluye la versión y build de Eagle, el identificador/modelo de iPhone, la
versión y build de iOS, la evaluación local de admisión de Prepare y la puerta
local del renderer de Dock/Island. No adjunta logs, identificadores personales
ni inicia Prepare o RemoteCall. La nueva línea del renderer distingue:

- `blocked [simulator]`: un simulador no es evidencia de efecto físico.
- `blocked [Prepare admission]`: la matriz local no admite Prepare.
- `blocked [iOS renderer version]`: la versión de iOS no está admitida por el
  renderer actual. Es el resultado esperado en iOS 26.0/26.0.1 aunque Prepare
  pueda estar admitido.
- `version admitted; live host and effect not checked`: la versión pasó esta
  puerta, pero no se ha leído el host ni probado Apply/Restore.

Si alguien ya intentó Prepare y falló, el **Reporte de preparación** del mismo
Centro registra el resultado de esa operación. El resumen anterior muestra
admisión según la matriz, no éxito de Prepare. El diagnóstico de Aura Studio
registra una operación real de Aura cuando se solicita; no debe utilizarse para
forzar el renderer de iOS 26.

## Por qué no se añadió una sonda remota

`eagle_set_aura_studio` rechaza iOS fuera de 17/18 antes de descubrir hosts.
El descubrimiento de Dock usa `SBIconController.sharedInstance`,
`iconManager`, `rootFolderController` y seis rutas `dockView`/`dockListView`.
Island busca ventanas `SBSystemApertureWindow` y controladores de System
Aperture. Esos getters no escriben deliberadamente los temas, pero la vía
`RemoteCall` sí crea/reanuda un hilo en SpringBoard, reserva y escribe memoria
temporal, crea `NSInvocation` y ejecuta métodos en el hilo principal. Por
tanto, un botón que reutilice este transporte no sería una sonda pasiva y
podría afectar estabilidad antes de conocer el host de iOS 26.

Un Simulator iOS 26.5 local mostró un proceso SpringBoard mediante
`launchctl list`. Eso solo confirma que el simulador tiene ese proceso. No
identifica su host Dock/Island ni valida un iPhone 16 Pro con iOS 26.0.

### Inspección offline de símbolos del Simulator

El runtime local iOS 26.5, build `23F77`, permite leer sus binarios sin iniciar
el motor. `nm` mostró `SBIconController` y `SBSystemApertureWindow` en
`SpringBoard.framework`, y `SBHIconManager`, `SBDockView`,
`SBRootFolderController` y `SBRootFolderView` en `SpringBoardHome.framework`.
En este último aparecen `SBHIconManager.rootFolderController`,
`SBHIconManager.dockListView`, `SBRootFolderController.dockListView`,
`SBRootFolderView.dockView` y `SBDockView.dockListView`.

La ruta actual de Eagle prueba `dockView` en manager, controller y
rootFolderController antes de `dockListView` en esas instancias. Los símbolos
del Simulator 26.5 no muestran esos tres primeros métodos. Esto **sugiere**
una diferencia de topología; no prueba que un método esté ausente en ejecución,
ni que `dockListView` sea un contenedor visual correcto para el fondo del Dock.
El binario sí muestra `SBRootFolderView.dockView`; Eagle no navega hoy
`rootFolderController.view.dockView` en esa ruta. Es una candidata concreta
para un experimento aislado, no una ruta de Apply validada.
La clase `SBSystemApertureWindow` también existe, pero su símbolo no demuestra
que aparezca en la lista de ventanas o tenga la geometría esperada. Por tanto,
no se amplió ninguna puerta de efectos.

Como referencia externa, el [port de layout de Cyanide](https://github.com/0xjohnnydev/cyanide/blob/main/Cyanide/tweaks/darksword_layout.m)
describe `SBHIconManager` y un proveedor de layout distinto en iOS 26, y
advierte que invocar `layoutIconListsWithAnimationType:forceRelayout:` mediante
RemoteCall puede cerrar SpringBoard. Eagle no invoca ese selector en la ruta
actual. Ese código se ocupa de la disposición de
iconos, no identifica el host visual del fondo del Dock ni el de Island. Son
observaciones del proyecto externo; no se copiaron ni se trataron como prueba
de la ruta de Eagle. Refuerzan la necesidad de validar cada selector y su
efecto antes de habilitar una build nueva.

Inspección reproducible en este Mac, solo lectura de archivos:

```sh
IOS26_RUNTIME_ROOT='/Library/Developer/CoreSimulator/Volumes/iOS_23F77/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS 26.5.simruntime/Contents/Resources/RuntimeRoot'
nm -gj "$IOS26_RUNTIME_ROOT/System/Library/PrivateFrameworks/SpringBoard.framework/SpringBoard" | rg 'OBJC_CLASS_\$_(SBIconController|SBSystemApertureWindow)'
nm -gj "$IOS26_RUNTIME_ROOT/System/Library/PrivateFrameworks/SpringBoardHome.framework/SpringBoardHome" | rg 'OBJC_CLASS_\$_(SBHIconManager|SBDockView|SBRootFolderController|SBRootFolderView)'
nm -a "$IOS26_RUNTIME_ROOT/System/Library/PrivateFrameworks/SpringBoardHome.framework/SpringBoardHome" | rg ' [+-]\[[^]]+ (dockView|dockListView|rootFolderController|iconManager)\]'
```

`SpringBoard.app` enlaza `SpringBoard.framework`, que a su vez enlaza
`SpringBoardHome.framework` en ese runtime. Los binarios del Simulator 26.5 no
son evidencia de una build 26.0 en un iPhone real.

### Inventario offline reproducible

`scripts/ios_renderer_offline_symbols.py` lee únicamente el
`SystemVersion.plist` y los binarios locales de `SpringBoard.framework` y
`SpringBoardHome.framework` suministrados por el operador. Limita el tamaño de
cada archivo, la salida de `nm` y su duración. Emite JSON con versión/build,
SHA-256 de ambos binarios y presencia de clases/métodos de instancia candidatos de las rutas
Dock e Island. Deja explícitamente `unverified` el host vivo, la geometría y
formato de superficie, y el efecto/restauración. No abre la app, ejecuta
RemoteCall ni modifica SpringBoard.

```sh
python3 scripts/ios_renderer_offline_symbols.py \
  --runtime-root "$IOS26_RUNTIME_ROOT" > /tmp/eagle-ios26-offline-symbols.json
python3 scripts/verify_ios_renderer_offline_symbols.py
```

En el runtime Simulator iOS 26.5 (`23F77`), el informe encontró símbolos de
`SBIconController.iconManager`, `SBHIconManager.rootFolderController` y
`dockListView` en manager/controlador/vista, además de `SBRootFolderView.dockView`.
Encontró las clases `SBSystemApertureWindow` y
`SBSystemApertureViewController`, sin un símbolo de los dos selectores
`containerBackgroundParent` buscados. La ausencia de un símbolo no demuestra
que un selector no exista durante la ejecución; la presencia tampoco demuestra
que el objeto sea el host visual correcto. El verificador usa binarios
sintéticos, rechaza un método de clase que no sirve para navegar un objeto e
inspecciona un objeto Mach-O real para comprobar el proceso `nm` y sus límites
de tamaño, salida y tiempo. También confirma que las puertas de iOS 26 en los
ejecutores y el nativo siguen cerradas. El
[informe JSON de esa inspección](ios26-simulator-symbols-23F77.json)
incluye los hashes de ambos binarios para distinguir este runtime de otra
build.

## Evidencia pendiente para ampliar la puerta

1. Obtener el resumen de soporte del iPhone de prueba con modelo y build iOS
   exactos; registrar Prepare por separado.
2. Diseñar y demostrar una observación de host sin inyección de hilo, mensajes
   remotos ni escrituras. Si requiere tráfico remoto, tratarla como experimento
   activo con consentimiento y protección de sesión, no como diagnóstico
   pasivo.
3. Verificar clase, selector, PID, topología, formato de datos, respuesta,
   lectura posterior y restauración por superficie en un dispositivo físico.
4. Repetir Apply/Restore en iOS 17/18 y ampliar las puertas solo para las
   combinaciones físicas validadas.

Hasta entonces, `blocked [iOS renderer version]` significa que Eagle se
detiene antes del efecto. No significa que iOS 26 sea imposible de admitir.
