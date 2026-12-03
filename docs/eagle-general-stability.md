# Eagle: estabilidad general de archivos y restauración

Fecha: 2 de diciembre de 2026. Actualizado: 3 de diciembre de 2026.
Rama `stability/eagle-general`, basada en
`feature/eagle-custom-media-gallery`. La rama estable, la integración de
independencia y el laboratorio de iOS 26 permanecen separados.

Estas correcciones se ejecutan en las rutas existentes de Eagle para cualquier
modelo y versión que el motor correspondiente admita. No añaden modelos ni
versiones a las matrices nativas. Los resultados locales acreditan la lógica
de la app; la aplicación visual en cada dispositivo requiere su propia
comprobación física.

## Cambios

- Card/Wallet exige lectura completa de `pass.json` antes de editar, confirma
  los bytes escritos y revierte una escritura parcial a los bytes anteriores.
  Restore usa el mismo mecanismo. La caché del diseño se borra tras un
  rollback solo cuando se comprobó su resultado. El descubrimiento distingue
  carpetas leídas sin diseños compatibles, acceso denegado y estructura de
  Wallet desconocida. El enlace Card exige ahora sandbox listo, igual que la
  pantalla y su operación de escritura.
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
  plists de este flujo a 16 MB e informa cuáles preferencias auxiliares
  rechazaron la escritura, sin presentar un reset parcial como completo.
  Reset ya no crea un plist auxiliar ausente para quitar una clave.
- SystemColor conserva la primera copia capturada por modelo y build, limita
  la lectura a 8 MB y solo habilita Apply/Restore cuando la copia está íntegra.
  Confirma el archivo resultante y recupera los bytes anteriores si una
  escritura parcial falla. La primera copia capturada podría reflejar cambios
  previos: no se presenta como original de fábrica sin una referencia externa.
  Las copias de builds pasados permanecen en Application Support (hasta 8 MB
  cada una) para no perder un posible punto de restauración.
- Show Hidden Icons exige un plist completo, conserva preferencias ajenas,
  verifica la escritura y recupera los bytes anteriores cuando falla. La
  reconstrucción de `applicationState.db`, `-wal` y `-shm` queda bloqueada:
  el código anterior los vaciaba mientras SpringBoard podía usarlos, sin
  copia, quiescencia ni restauración comprobable. La preferencia sigue
  disponible y la pantalla indica cuando su estado no se pudo leer.
- dirtyZero resuelve los interruptores guardados contra el catálogo vigente y
  aplica solo las rutas oficiales admitidas por versión y por el permiso de
  tweaks arriesgados. Una selección antigua o inyectada no puede añadir una
  ruta arbitraria. El motor nativo aún pone a cero mapas completos sin copia,
  límite de tamaño ni readback; Eagle no puede garantizar una restauración al
  reiniciar ni deshacer un lote parcial. La pantalla ya no promete ninguna de
  esas garantías. No se amplía su catálogo para iOS 26 sin pruebas físicas.
- PosterBoard limita a un descriptor cada importación `.tendies` cuando el UUID
  guardado solo ofrece escritura. Un paquete múltiple exige Prepare y acceso
  de lectura para que una falla posterior no deje un lote parcial imposible de
  revisar. Si la recuperación de un lote falla, Eagle lo informa de forma
  explícita. El UUID guardado no concede un Restore del descriptor: esa
  limitación sigue requiriendo acceso preparado y validación en dispositivo.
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

## Segunda pasada de estabilidad

- VarClean vuelve a derivar las rutas permitidas de sus reglas al borrar.
  Rechaza selecciones ajenas al catálogo, raíces críticas, rutas no canónicas
  y padres simbólicos; cuenta solo borrados reales y deja visible que no hay
  Restore. Persiste una carrera entre comprobar la ruta y eliminarla que
  requiere operaciones basadas en descriptores para cerrarse por completo.
- Custom Overwrite limita fuente y destino a 8 MB, exige lectura completa,
  comprueba cada byte escrito y trata de restaurar los anteriores si falla la
  verificación. Informa cuando tampoco puede comprobar la recuperación.
  Las copias temporales importadas se eliminan al cambiar de archivo o cerrar
  la vista, sin retirarlas durante una operación en curso. La operación puede
  pausar la interfaz; el acceso VFS no permite demostrar la
  identidad del inode de destino cuando la ruta no es legible localmente.
- La biblioteca de medios propios revisa en segundo plano como máximo 256
  entradas y limpia hasta 32 archivos huérfanos antiguos por apertura, solo
  con índice válido y nombres exactos creados por Eagle. Conserva recursos
  activos, enlaces simbólicos, archivos ajenos y archivos de importación
  recientes. No cambia Apply ni demuestra un efecto de Dock o Island en
  nuevas versiones de iOS.
- Los traductores chino, ruso y vietnamita declaran explícitamente su acceso
  no aislado y conservan la caché protegida por lock. Se añadieron 39 mensajes
  recientes de Apply, Restore y compatibilidad a los tres idiomas.
- Los tipos puros de ruta Prepare y el sink de callbacks ya sincronizado
  tienen aislamiento explícito. No se silencian las capturas de `RemoteCall`
  entre hilos: requieren revisar propiedad y vida útil de la sesión.

## Verificación local

- Pruebas con fallos inyectados: cambios completos, escrituras parciales,
  respuestas falsas de éxito, límites de tamaño, readback, rollback y
  recuperación incierta en Wallet, Passcode, Liquid Glass, MobileGestalt,
  SystemColor, Hidden Icons y SpringBoard; selección obsoleta o manipulada en
  dirtyZero y estados de descubrimiento de Wallet.
- Prueba del importador PosterBoard: paquete múltiple bloqueado en la ruta de
  UUID con solo escritura y fallo de recuperación comunicado al llamador.
- VarClean: rutas críticas, catálogo vigente, padres simbólicos, enlaces
  colgantes y recuento. Custom Overwrite: lectura completa, tamaño, readback,
  rollback fallido y limpieza de copias mientras cambia la selección.
- Medios propios: índice inválido o ausente, recursos activos y ajenos,
  archivos recientes, symlinks y límite de recolección. Localización: frases
  y plantillas ejecutadas en Swift, con chequeo estricto de concurrencia.
- Compilaciones genéricas iOS Debug y Release sin firma. No se generó IPA.
- Release conserva advertencias de aislamiento de actor, especialmente en
  `RemoteCall`, FileView y DirectoryView, además de nulabilidad nativa.
  Esta compilación Swift 5 no acredita una migración a Swift 6 estricto.
- Pendiente: prueba física por modelo/build con aplicación visible, lectura
  del destino y restauración verificada. Una compilación no acredita efectos
  en SpringBoard ni compatibilidad completa con iOS 26.
