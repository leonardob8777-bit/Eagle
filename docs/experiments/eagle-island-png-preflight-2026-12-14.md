# Preflight del encabezado PNG de Island

Fecha: 14 de diciembre de 2026. Base `d89b3675`, rama aislada
`experiment/island-png-preflight-2026-12-14`.

## Riesgo y cambio

El paquete validaba hash y límite de 2 MiB, pero pasaba los bytes a `UIImage`
antes de comprobar las dimensiones. El lector nativo hacía lo mismo al aplicar.
Un PNG con IHDR que declarara dimensiones enormes podía llegar al decodificador
aunque más tarde se rechazara por no medir 1200 × 500. La carga real de memoria
de ImageIO depende de su implementación; el riesgo se identificó en el orden
del código y no se atribuye a un cierre observado de Eagle.

`EagleIslandPNGHeader.isExpectedFrame` y
`eagle_island_has_expected_png_header` comprueban en los bytes ya leídos la
firma PNG, la longitud y posición obligatorias de IHDR y el ancho/alto exacto
1200 × 500. Exigen al menos 33 bytes para el primer chunk completo. Ambos se
ejecutan antes de `UIImage`; siguen vigentes el hash SHA-256, el límite de
tamaño, la comprobación de geometría tras decodificar y la reversión anterior.
Esto es un preflight dimensional, no un parser PNG completo. ImageIO conserva
la validación del resto del archivo. No se modificaron Dock, Restore, el
motor kernel ni las puertas por versión.

## Comprobación

El fixture nuevo falló en la base por ausencia del gate Swift. Con el cambio,
el helper Swift compiló en Swift 6 estricto y, al igual que el lector Objective-C
real, aceptó un PNG 1200 × 500 completo y rechazó firma alterada, encabezado
truncado e IHDR 250000 × 250000. El lector nativo rechazó ese archivo aun con
un hash correcto para sus bytes. Pasaron `verify_island_readtime_identity.py`,
`verify_eagle_custom_media_frames.py` y los 70 escenarios
`verify_eagle_island_package.py` en simulador.

`verify_island_live_animation.py` pasó en un simulador iOS 26.5 temporal con
17 PNG completos y distintos: poster, bucle visible, geometría, Reduce Motion
y rechazo de falta de recibo. El primer intento de ese test falló al instalar
en un simulador todavía apagado; se arrancó y repitió correctamente. Se borraron
el simulador y los fotogramas temporales. Estas pruebas no aplican nada a
SpringBoard físico ni prueban iOS 26.0 en un teléfono.
