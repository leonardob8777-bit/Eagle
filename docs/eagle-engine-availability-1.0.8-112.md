# Disponibilidad por motor en Eagle 1.0.8 (112)

Esta lista describe la admisión y las comprobaciones presentes en esta rama. **Candidato** significa que Eagle permite intentar la operación tras Preparar; no equivale a Apply/Restore confirmado en cada dispositivo. **Verificado** solo se usa para un resultado comprobado por el motor o por el proveedor de archivos en el dispositivo concreto.

## DarkSword en la build Release

Admite familias `iPhone` hasta `iPhone17,*` y `iPad` hasta `iPad16,*` que puedan ejecutar la versión indicada. `iPhone18,*`, `iPad17,*`, simuladores y familias futuras quedan fuera de este motor. La build Release no exige un identificador Darwin exacto dentro de sus franjas de iOS.

| iOS/iPadOS | Preparar | Dock | Island | Aura Studio | Card y Passcode | Fondos |
| --- | --- | --- | --- | --- | --- | --- |
| 16.x | Intento completo experimental; `iPhone11,4`/`11,6` en 16.7.2 tienen reporte limitado | Candidato solo en iPhone | Candidato solo en `iPhone15,2`/`15,3` | Candidato según superficie admitida | Solo tras acceso a sus archivos exactos | Ruta PosterBoard clásica, con acceso y verificación propios |
| 17.x | Intento completo admitido | Candidato | Candidato con hardware Dynamic Island identificado | Candidato según modo y host | Igual | Igual |
| 18.0–18.7.1 | Intento completo admitido; `iPhone17,3` en 18.5 figura como posible por reportes de reinicio | Candidato | Candidato con hardware Dynamic Island identificado | Candidato según modo y host | Igual | Igual |
| 26.0–26.0.1 | Intento completo admitido | Candidato | Candidato con hardware Dynamic Island identificado | Candidato según modo y host | Igual | Igual |

DarkSword no admite 18.7.2 o posterior dentro de iOS 18, 26.0.2 o posterior dentro de iOS 26, ni iOS 27. La variante privada `EAGLE_A18_PREPARE_LAB` no está activada en Release; su ruta aislada para `iPhone17,3 / 18.5 / 22F76` no modifica la tabla pública. Dock, Island y Aura requieren además Prepare listo, una sesión de SpringBoard válida y la comprobación del host y resultado. Card/Passcode requieren `sbxready` y la comprobación del archivo de destino. Fondos requieren su propia comprobación y restauración.

## Terminus en esta rama

Eagle ofrece diagnóstico Terminus a **cualquier dispositivo físico con iOS 27**, sin aplicarle los límites de versión ni familia de DarkSword. Terminus [anuncia iOS 27.0–27.2.1](https://github.com/Revealer-team/Terminus/tree/0d8a8480d589a60210fd8b4d599d2b688916bd49#readme), condicionado al modelo y la build; Eagle permite el diagnóstico en el resto de iOS 27 para registrar el resultado nativo, sin asumir compatibilidad. El motor publicado sigue usando perfiles exactos por dispositivo y build: fuera de ellos devuelve `unsupported exact target` antes de iniciar el transporte del kernel. El alcance integrado hoy es diagnóstico de capacidades y prueba aislada del kernel donde exista perfil: **Preparar completo, Dock, Island y Aura todavía no están disponibles**. La demo de SpringBoard de Terminus solo admite tres rutas y aún no es un renderer de Eagle. Consulta también la [matriz exacta para testers](terminus-tester-matrix.md).

| Dispositivo | Build | Prueba de kernel mapeado | Demo SpringBoard upstream | Preparar / efectos Eagle |
| --- | --- | --- | --- | --- |
| `iPad16,1` | `24B156` | Candidata | No | Pendiente |
| `iPhone12,1` | `24B156` | Candidata | No | Pendiente |
| `iPhone12,3` | `24B156` | Candidata | No | Pendiente |
| `iPhone12,8` | `24A446` | Candidata | No | Pendiente |
| `iPhone12,8` | `24B156` | Candidata | Sí | Pendiente |
| `iPhone19,2` | `24A446` | Candidata | Sí | Pendiente |
| `iPhone19,4` | `24A94425` | Candidata | Sí | Pendiente |
| `iPhone19,4` | `24C65` | Solo informe de capacidades; upstream no publica lectura/escritura mapeada | No | Pendiente |
| Cualquier otro dispositivo físico iOS 27, incluido `iPhone17,1` | Cualquier build sin perfil exacto | Diagnóstico de rechazo nativo; sin prueba KRW | No | Pendiente |

En las siete primeras filas, la app solo marca lectura/escritura/restauración del kernel como verificadas si la prueba nativa termina bien y cierra la sesión. `iPhone19,2` y `iPhone19,4` tienen hardware Dynamic Island, pero la comprobación del host de Eagle en iOS 27 sigue pendiente.

La intersección de **Isla Dinámica + perfil Terminus con KRW mapeado + demo de SpringBoard** es `iPhone19,2 / 24A446` e `iPhone19,4 / 24A94425`. `iPhone19,4 / 24C65` tiene Isla pero su perfil upstream solo publica `PersistentLifecycle`. Los demás iPhone con Isla identificada, incluido `iPhone17,1` (iPhone 16 Pro) y `iPhone19,3`/`19,7`, tienen ruta de diagnóstico si ejecutan iOS 27, pero aún no un perfil Terminus exacto. La pantalla Compatibilidad muestra esta evidencia sin autorizar Aplicar.

Esta rama ya prepara el relevo de sesión para un futuro `EaglePrepareEngine` Terminus y define contratos separados de VFS y sandbox. Todavía no hay backend de producción para los layouts de archivos y sandbox de iOS 27 ni una sesión reutilizable de SpringBoard para el renderer de Eagle. Por eso el motor no se registra como Preparar completo ni marca esas capacidades listas. `offsets_init()` del motor legado termina la app fuera de iOS 16–26.0.x y no se ejecuta en la ruta Terminus.

## Funciones restantes y proveedores independientes

La tabla siguiente enumera **todas** las rutas del perfil de funciones de Eagle. En DarkSword, cumplir la capacidad es una condición inicial; cada operación conserva sus comprobaciones de destino, archivo y restauración. La prueba Terminus de kernel no publica estas capacidades como listas.

| Capacidad necesaria | Funciones del perfil |
| --- | --- |
| Exploit + RemoteCall | RemoteCall Customizer |
| Exploit + VFS | Liquid Glass, SpringBoard Customizer, DirtyZero, Font Overwrite, Custom Overwrite |
| Exploit + sandbox | App Decrypt, ThreeApp, Unblacklist, JIT, MobileGestalt, Var Clean |
| Exploit + VFS **o** exploit + sandbox | Hidden Icons |
| Exploit + VFS + sandbox | System Color |
| Exploit | OTA, Screen Time, Extra Tools, File Manager, Respring, Panic |
| Exploit + VFS **o** archivos Card verificados | Card |
| Exploit + sandbox **o** caché Passcode verificada | Passcode |

Card y Passcode tienen una ruta de archivos Hotd0g independiente de ambos motores. También en iOS 27 pueden aparecer como candidatos **solo** después de seleccionar una carpeta de acceso y superar la prueba del archivo concreto; la carpeta por sí sola no habilita Apply. Estilos completos siguen requiriendo el acceso `sbxready` del motor. La vista previa y compartir fondos funcionan sin motor; el experimento PosterBoard de iOS 27 permite diagnóstico, mientras Importar y Restaurar permanecen pausados por un fallo reproducido en la eliminación selectiva.

Fuentes de código: `EagleSources/funcs/isunsupported.swift`, `EagleSources/EagleCore/Features/EagleSpringBoardEffectIdentity.swift`, `EagleSources/classes/EagleDynamicIslandCompatibility.swift`, `EagleSources/config/EagleFeatureProfile.swift`, `EagleSources/EagleCore/Access/EagleTerminusProfile.swift`, `EagleSources/EagleServices/Wallet/EagleHotd0gWalletCardProvider.swift`, `EagleSources/EagleCore/PosterBoard/EaglePosterBoardAccess.swift`.
