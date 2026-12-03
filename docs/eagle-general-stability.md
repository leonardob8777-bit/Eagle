# Eagle: estabilidad general de archivos y restauración

Fecha: 2 de diciembre de 2026. Rama `stability/eagle-general`, basada en
`feature/eagle-custom-media-gallery`. La rama estable, la integración de
independencia y el laboratorio de iOS 26 permanecen separados.

Estas correcciones se ejecutan en las rutas existentes de Card/Wallet,
Passcode y SpringBoard Customizer para cualquier modelo y versión que Eagle
admita. No añaden modelos ni versiones a las matrices nativas. Los resultados
locales acreditan la lógica de la app; la aplicación visual en cada dispositivo
requiere su propia comprobación física.

## Cambios

- Card/Wallet exige lectura completa de `pass.json` antes de editar, confirma
  los bytes escritos y revierte una escritura parcial a los bytes anteriores.
  Restore usa el mismo mecanismo. La caché del diseño se borra tras un
  rollback solo cuando se comprobó su resultado.
- Passcode limita a 8 MB el archivo, la copia y la imagen nueva. Rechaza
  lecturas locales o VFS incompletas, verifica Restore y recupera la imagen
  inmediatamente anterior cuando una escritura queda parcial.
- Liquid Glass exige copia válida, lectura completa del archivo actual y
  verificación de Apply/Restore. Recupera los bytes anteriores si una
  escritura queda parcial y limita a 16 MB las preferencias y la copia.
- MobileGestalt guarda y valida la copia original antes de Apply, comprueba
  los bytes escritos y recupera los anteriores ante un fallo. Reset ahora
  escribe y verifica el caché original antes de empezar a quitar otras
  preferencias; antes solo cargaba un borrador en el editor. Limita los
  plists de este flujo a 16 MB.
- SpringBoard Customizer valida todas las recetas de color/desenfoque y lee
  todos los destinos antes de escribir. Exige tamaño idéntico, verifica cada
  lectura posterior y recupera el lote si falla una parte. Una recuperación
  no comprobada se informa como fallo y no ofrece respring. Los plist dañados
  dejan de provocar un cierre por conversión forzada.
- Dock, Island y medios propios contrastan la versión del ejecutor y el PID
  actual de SpringBoard antes de mostrar un estilo como activo. En versiones
  sin ejecutor validado, la importación y la vista previa siguen disponibles,
  pero Apply/Restore del efecto del sistema aparecen como vista previa. El
  Centro de Compatibilidad usa la misma regla de versión.
- Home Bar queda temporalmente fuera de Apply/Reset en todas las versiones:
  el código heredado escribía tres bytes en `Assets.car` y no tenía una
  restauración real. La opción y preferencia se conservan para implementar
  un camino reversible cuando haya bytes y restauración verificados. Un fallo
  al restaurar Switcher ya se refleja en el resultado general.

## Verificación local

- Pruebas con fallos inyectados: cambios completos, escrituras parciales,
  respuestas falsas de éxito, límites de tamaño, readback, rollback y
  recuperación incierta en Wallet, Passcode, Liquid Glass, MobileGestalt y
  SpringBoard.
- Compilaciones genéricas iOS Debug y Release sin firma. No se generó IPA.
- Pendiente: prueba física por modelo/build con aplicación visible, lectura
  del destino y restauración verificada. Una compilación no acredita efectos
  en SpringBoard ni compatibilidad completa con iOS 26.
