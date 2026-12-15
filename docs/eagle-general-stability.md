# Eagle: estabilidad general de archivos y restauración

Fecha: 2 de diciembre de 2026. Actualizado: 11 de diciembre de 2026.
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
- El borrado de medios propios consulta de nuevo el ID y la bandera guardados.
  Si coinciden y la lectura del PID actual falla, conserva el recurso hasta
  restaurar o confirmar un SpringBoard nuevo con PID distinto. La insignia de
  «aplicado» sigue exigiendo identidad verificada; un PID desconocido no se
  presenta como efecto activo comprobado.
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
  recientes. La edad de limpieza exige tanto modificación como cambio de inode
  antiguos: FileManager puede copiar un video reciente conservando la fecha
  antigua del original. No cambia Apply ni demuestra un efecto de Dock o
  Island en nuevas versiones de iOS.
- Los traductores chino, ruso y vietnamita declaran explícitamente su acceso
  no aislado y conservan la caché protegida por lock. Se añadieron 39 mensajes
  recientes de Apply, Restore y compatibilidad a los tres idiomas.
- Los tipos puros de ruta Prepare y el sink de callbacks ya sincronizado
  tienen aislamiento explícito. En esta pasada aún quedaba por revisar la
  propiedad de las sesiones `RemoteCall` entre hilos.

## Tercera pasada de estabilidad

- Un interruptor auxiliar de MobileGestalt actualiza su estado visible solo
  después de confirmar la escritura. Al desactivarlo, no crea un plist que
  todavía no existía.
- JIT espera la preparación y validación de SpringBoard y reserva la sesión
  remota en exclusiva antes de usarla. Una sesión que falla la comprobación
  posterior bloquea nuevos intentos durante esa ejecución de Eagle. Las
  enumeraciones de apps que terminan después de una actualización o de perder
  el sandbox ya no reemplazan la lista vigente.
- El retoque de YouTube no intenta acceder a una sesión nula. La declaración
  nativa refleja el valor opcional que el llamador ya podía pasar; también se
  corrigió el tipo del formato bitmap usado para medios del Dock y Island.
- Prepare, Setup, Fresh y Teardown retienen fuera de `sbProc` cualquier sesión
  cuya destrucción nativa no pudo completarse, incluso si el resultado llega
  después de un timeout. Eagle bloquea nuevas llamadas durante esa ejecución
  para evitar reutilizar puertos o hilos de estado incierto. Los candidatos
  descartados siguen la misma regla.
- Las acciones comunes de RemoteCall Customizer y JIT reservan una sesión
  validada hasta terminar la llamada. El HUD se aplica con un botón explícito
  y compara el valor leído después; una coincidencia del registro no demuestra
  que el HUD sea visible. Cambiar el selector ya no dispara una llamada nativa
  involuntaria. Custom RemoteCall y las operaciones de los
  daemons conservan en cuarentena cualquier sesión secundaria que agote el
  tiempo o no se pueda limpiar y dejan visible el fallo. Respring también
  adquiere la reserva exclusiva.
- YouTube crea una sesión nueva al pulsar la acción, comprueba su estado y
  que el PID sea positivo, y comprueba la limpieza antes de liberarla. La
  vista solo indica que envió la
  solicitud: el efecto dentro de YouTube no tiene lectura de confirmación.

## Cuarta pasada de estabilidad

- Medios propios bloquea Apply, Restore y Delete mientras otra operación de
  importación o aplicación sigue en curso. Un recurso marcado como activo en
  la sesión actual debe restaurarse antes de borrarlo; así se conserva la
  copia asociada a ese estado. Los errores de importación, edición
  y borrado se presentan como fallos en la vista. La nueva indicación se
  tradujo también al chino, ruso y vietnamita.
- El coordinador de daemons exige un dueño para la sesión devuelta, valida
  SpringBoard antes y después de despertarlos, descarta resultados que llegan
  después de un cambio de generación y retiene en cuarentena cualquier
  limpieza fallida. Las solicitudes en cola reciben un fallo si ya no pueden
  arrancar. Una inicialización que devuelve `nil` no se registra como éxito.
- Los contratos de nulabilidad de `rc.h` reflejan dónde se admiten argumentos
  ausentes y dónde el llamador debe entregar una sesión válida. Upside Down y
  las operaciones HUD rechazan ahora una sesión nula en el código nativo.
- El explorador captura el motor VFS seleccionado y su disponibilidad en el
  hilo principal antes de leer. Sus lecturas de archivos y directorios se
  serializan en una cola propia y descartan resultados de vistas cerradas o
  búsquedas sustituidas. La exportación VFS sigue limitada a 128 MiB y avanza
  por bloques de hasta 1 MiB, incluso cuando el motor entrega bloques
  parciales. Un bloqueo compartido serializa las llamadas nativas VFS desde
  Swift, incluidas las del lector heredado y la inicialización del motor.
  Cada bloque de una exportación obtiene su propia reserva: otro cliente
  puede modificar el archivo entre bloques. La exportación captura una
  generación de escritura; si Eagle intenta una mutación VFS durante la
  copia, se rechaza el bloque y se elimina el temporal incompleto. No retiene
  el bloqueo durante los 128 MiB ni detecta escrituras de otros procesos, por
  lo que la copia completa no es una transacción atómica. El listado nativo
  comprueba fallos de memoria al crear o ampliar la lista y termina siempre
  los nombres; el adaptador descarta
  recuentos fuera del límite nativo y libera la lista recibida.

## Quinta pasada de estabilidad

- Las sesiones `RemoteCall` que salen hacia trabajadores nativos o regresan a
  la cola principal pasan por un contenedor de entrega única protegido por
  bloqueo. El almacén declara su propiedad `@MainActor`. Prepare, Setup,
  Fresh y Teardown separan primero la sesión activa del almacén; el daemon
  toma prestada la de SpringBoard mientras mantiene su reserva de ciclo de
  vida. Una destrucción fallida devuelve el objeto a la cola principal solo
  para conservarlo en cuarentena, incluso si la vista
  dueña ya desapareció durante Prepare. El objeto nativo mutable no se
  declara `Sendable`.
- El test de segundo plano se ajustó al contrato de seguridad vigente: una
  destrucción fallida conserva la sesión separada en cuarentena y bloquea la
  reutilización, incluso cuando llega después de otra sesión.
- El verificador de galerías permite una lectura de PID exclusivamente para
  comprobar si la insignia activa corresponde al SpringBoard actual; sigue
  prohibiendo que la vista ejecute efectos nativos o admita `RemoteCall`.

## Sexta pasada de estabilidad

- La transferencia manual de KRW a `launchd` exige ahora Prepare verificado,
  primer plano y ausencia de operaciones de archivo, Prepare, RemoteCall o
  daemon en curso y de bloqueo de seguridad. Reserva una generación antes de
  iniciar el trabajo nativo. Si expira el tiempo de segundo plano o cambia la
  generación mientras el trabajador sigue activo, su respuesta tardía se
  comunica como fallo y no sustituye el diagnóstico de seguridad. La
  respuesta del botón se entrega en el actor principal.
- Las rutas nativas de persistencia en iOS 16 y otras versiones terminan
  mediante una limpieza común. Si `destroyRemoteCall` falla, retienen la
  sesión en cuarentena durante esta ejecución y devuelven fallo. Solo guardan
  `KRWPrimitive` después de limpiar correctamente; los tokens ausentes se
  tratan como fallos recuperables en vez de aserciones. El diccionario de
  persistencia ya no se escribe en el log porque contiene tokens de acceso.
  La copia remota de cada token está limitada al espacio restante de la
  página de trabajo y rechaza cadenas truncadas; la creación de ambos
  `fileport` debe confirmar éxito antes de registrarlos.
  Un registro parcial en `launchd` todavía exige comprobación física antes de
  afirmar recuperación completa.
- El lector heredado de cadenas de `RemoteCall` usa una longitud remota
  limitada a 64 KiB. Rechaza una longitud fuera de límite y un fallo de lectura
  en vez de reservar memoria sin límite o construir una cadena con bytes no
  inicializados. Los tokens reales requieren validación física.
- La información de versión y nombre visible de la app usa valores de respaldo
  legibles cuando el `Info.plist` generado no aporta una clave; no fuerza un
  cast de `CFBundleName` que podría cerrar la pantalla de Ajustes.

## Séptima pasada de estabilidad

- Custom Media crea las celdas de miniatura a medida que entran en la zona
  visible, evitando cargar simultáneamente toda la biblioteca. La vista de
  video registra cuándo está presentada; un import o cambio de selección
  tardío tras cerrarla ya no configura ni reanuda el reproductor. Al volver a
  abrirla, sincroniza de nuevo el recurso seleccionado.
- Custom Media, Island Gallery y Dock Gallery comprueban primero si existe un
  efecto activo que corresponda al recurso. Solo entonces consultan el PID de
  SpringBoard. Esto evita recorrer procesos del motor en redibujados de
  galería y ajustes cuando no hay nada aplicado, sin relajar la verificación
  del PID cuando sí hay un efecto activo.

## Octava pasada de estabilidad

- La limpieza de medios propios comprueba también el cambio de inode para
  conservar videos recién copiados aunque la fuente tenga una fecha de
  modificación antigua. La importación y el renderizado buscan el primer
  tramo de video con imágenes: un MOV que comienza en el segundo 1 ya genera
  miniatura y fotogramas.
- Custom Media impide cerrar la hoja con Listo o con el gesto mientras importa,
  aplica o restaura. Una importación ya guardada no se descarta por una
  cancelación tardía de la vista; si esta se cerró por otra navegación, Eagle
  comunica el guardado. Apply y Restore muestran su resultado también mediante
  la notificación global.
- Card limita a 16 MB la lectura de una imagen elegida en Archivos, de acuerdo
  con el límite ya usado para leer el diseño de la tarjeta. Al limpiar la
  caché cambia solo la extensión de la carpeta `.pkpass`, sin alterar los
  componentes de ruta anteriores.

## Novena pasada de estabilidad

- Card reduce la imagen elegida a un máximo de 2048 píxeles por eje antes de
  crear el PNG o PDF de Wallet. Rechaza fuentes de más de 100 megapíxeles y
  comprueba que el resultado no supere 16 MiB antes de crear la copia o
  escribir. Así evita una escritura cuyo readback fallaría por tamaño.
- Las vistas previas de galería comprueban tamaño y tipo del archivo local
  antes de leerlo: rechazan enlaces simbólicos y archivos de más de 40 MiB.
  Tanto el contenido local como el descargado deben declarar una imagen de
  hasta 8192 píxeles por eje y 32 megapíxeles. La validación de metadatos
  no garantiza que todos los píxeles de un archivo truncado sean decodificables.
- Los ZIP de temas de iconos y Passcode se copian por fragmentos, con un
  máximo de 64 MiB. Antes de extraer, el lector limita el tema a 4096 entradas,
  16 MiB por entrada extraída y 128 MiB expandidos; el límite de entradas se
  aplica antes de materializar cada entrada. Los archivos auxiliares de macOS
  que Eagle ya omitía y las rutas de recorrido rechazadas tampoco consumen
  la cuota de expansión. Los PNG de temas
  de iconos se validan antes de `UIImage`: máximo 16 MiB, 4096 píxeles por eje
  y 16 megapíxeles.
  Paquetes que superen estas cuotas se rechazan. No hay ZIP de temas incluidos
  en el repositorio para comprobar paquetes históricos por encima de ellas.

## Décima pasada de estabilidad

- Card usa un selector de Fotos propio que prepara la representación temporal
  dentro de su callback: admite una foto de hasta 128 MiB sin cargarla entera
  en memoria, reduce con ImageIO a 2048 píxeles o menos si el PNG excede
  16 MiB, y comprueba el resultado antes de entregarlo a la vista. Archivos
  mantiene el límite de 16 MiB de entrada. El selector de Passcode permanece
  intacto. Fotos y Archivos llevan un identificador por solicitud; al recibir
  la imagen, Card confirma que sigue disponible el
  mismo fondo y el acceso sandbox antes de aplicar. La interacción real del
  selector aún necesita prueba en iPhone.
- El icono manual valida el archivo seleccionado antes de decodificarlo:
  máximo 64 MiB de entrada y 100 megapíxeles, reducción a 1024 píxeles o
  menos para que el PNG final no exceda 8 MiB. El gestor repite la
  normalización si recibe los bytes directamente. Los paquetes de temas
  conservan sus límites separados.
- La lectura de plists por la ruta de preferencias abre un archivo regular y
  lee como máximo 16 MiB. También rechaza la salida serializada que exceda
  ese tamaño antes de llamar al escritor, conservando el destino anterior.
- La caché de vistas previas guarda el tipo MIME junto a los bytes. Una
  animación recibida como `image/gif` conserva ese tipo al mostrarse de nuevo
  aunque su URL no tenga extensión.

## Undécima pasada de estabilidad

- El logger de Eagle abre `eagle.log` sin seguir enlaces, confirma por
  descriptor que es un archivo regular con un solo enlace y crea uno nuevo
  de forma exclusiva si falta. La rotación lee como máximo 512 KiB desde un
  descriptor validado y no usa destinos de archivo simbólicos o especiales.
  Los dos escritores nativos comparten la misma admisión antes de añadir
  líneas; no se cambió la lógica del exploit. Un archivo nuevo se crea sin
  cambiar atributos por una ruta que pueda sustituirse. El fixture reprodujo
  la truncación de un archivo víctima mediante un enlace en `eagle.log`
  antes de la corrección y comprobó que ya no ocurre.
- El generador de fotogramas de Dock/Island solicita a ImageIO una miniatura
  acotada de fotos o GIF antes de componer el PNG. Rechaza metadatos de tamaño
  ausentes o fuera del límite; la prueba incluye un GIF válido de 4000 por
  4000 píxeles. La memoria transitoria interna de ImageIO sigue dependiendo
  del decodificador y requiere observación en dispositivo.
- Custom Overwrite solo habilita la fuente preparada si aún es un archivo
  regular de 1 a 8 MiB. Directorios, enlaces, archivos vacíos o demasiado
  grandes quedan deshabilitados antes de pulsar Apply; las comprobaciones
  de lectura y escritura del Apply existente permanecen.
- Prepare descarta valores de progreso no finitos recibidos por callback y
  acota los finitos a `0...1` antes de publicarlos. Así la conversión del
  porcentaje visible a entero no puede fallar por `NaN` o infinito; los
  valores normales mantienen su orden y precisión.

## Duodécima pasada de estabilidad

- La captura del logger conserva bytes UTF-8 entre lecturas del pipe antes de
  formar las líneas. Un emoji partido entre dos lecturas ya no hace que se
  descarte el fragmento completo. La línea incompleta conserva como máximo
  16 KiB; los bytes inválidos se sustituyen sin perder el resto de la línea.
- El lector del estado OTA/Screen Time abre `disabled.plist` como archivo
  regular sin seguir un enlace final. Lee como máximo 16 MiB y exige una
  lectura completa antes de presentar un estado como verificado. Un archivo
  inválido, una carpeta o un pipe producen estado no disponible.
- El progreso de Marketplace descarta `NaN` e infinitos y limita los números
  finitos a `0...1` antes de que RemoteView los convierta a porcentaje. El
  ejecutor actual emite constantes finitas; la prueba cubre callbacks
  inválidos inyectados, no un cierre observado en dispositivo.
- Whitelist comprueba el destino local antes de truncarlo: rechaza enlaces,
  hardlinks y archivos especiales y valida el descriptor abierto. La ruta
  VFS conserva su comportamiento anterior cuando el sistema no permite el
  acceso local; este cambio no la convierte en una operación reversible.
- Los verificadores históricos de las vistas de Whitelist, OTA y Screen Time
  reconocen ahora el gate de sandbox de Card introducido anteriormente. No
  cambió la vista host en esta pasada.

## Decimotercera pasada de estabilidad

- El escritor sandbox comprueba el tipo del destino antes de la operación de
  atributos de iOS 16, abre sin seguir enlaces ni truncar y valida el
  descriptor antes del truncado. Ambos caminos de `overwriteFile` impiden que
  un enlace, hardlink o archivo especial visible reaparezca por el fallback
  VFS, incluso cuando sandbox no está preparado. Una ruta protegida que no se
  puede inspeccionar localmente conserva el fallback anterior. Persisten la
  carrera de una comprobación por nombre, los ancestros simbólicos y las
  llamadas directas al primitivo VFS; no se afirma protección absoluta.
- El lector de Whitelist exige un archivo regular abierto sin seguir un
  enlace final y lee solo el prefijo solicitado en bloques acotados. Una
  lectura completa incompleta o un archivo que crece durante ella se rechaza.
  La indicación de copia de Screen Time solo considera presente un archivo
  regular, no una carpeta o un enlace.
- `fetchkcache()` aparca el caché anterior fuera de la ruta activa, captura en
  un archivo temporal y publica por renombrado exclusivo tras comprobar
  tamaño, cabecera y `fsync`. Si falla una lectura, escritura o publicación,
  la ruta activa no contiene un archivo parcial y el respaldo queda
  recuperable. El aparcamiento tampoco sobrescribe un respaldo anterior.
  El arranque omite XPF cuando la identidad guardada no corresponde a
  modelo/build actuales o la ruta es un enlace, hardlink o archivo no regular;
  conserva los offsets estructurales usados antes de cargar el caché.
- Borrar datos del kernelcache elimina tanto la ruta activa como el respaldo
  exacto, sin seguir un enlace final, y limpia las preferencias de caché y
  offsets sin borrar otras preferencias del motor. Informa una eliminación
  parcial. La función nativa heredada ya no usa una ruta mutable guardada en
  preferencias para decidir qué archivo borrar.
- El overwrite nativo VFS abre fuente y destino sin bloqueo y exige
  descriptores de archivos regulares no vacíos antes de mapearlos. Así un FIFO
  no deja el trabajador bloqueado en `open`. El primitivo todavía resuelve
  enlaces finales de rutas del sistema por compatibilidad; no se ha probado
  físicamente que todos esos destinos sean seguros o que la escritura sea
  atómica.

## Decimocuarta pasada de estabilidad

- La importación manual de kernelcache en Laboratorio abre un archivo regular
  en modo de lectura sin bloqueo y lo copia por bloques de 16 KiB, con un
  límite de 1 GiB. Rechaza lectura incompleta, crecimiento o cambios de
  identidad y fecha del archivo durante la copia. Valida tamaño y cabecera
  del temporal antes de apartar el caché activo; publica con renombrado
  exclusivo. Si XPF no resuelve offsets, intercambia el archivo anterior de
  vuelta y retira el importado, siempre que el inode publicado siga siendo el
  mismo. Cuando no había copia previa, elimina el importado fallido. Un
  conflicto con otro escritor se conserva y se informa como recuperación
  incompleta; Eagle borra las preferencias de offsets en ese caso para no
  tratar el archivo incierto como válido al próximo arranque.
- La vista informa el rechazo o una recuperación incompleta y conserva un
  respaldo preexistente. Las pruebas locales cubren archivo válido, cabecera
  errónea, FIFO, carpeta, archivo disperso mayor del límite, enlace hacia un
  archivo víctima, respaldo ocupado, XPF simulado fallido y sustitución
  concurrente de la ruta publicada. No acreditan que un kernelcache importado
  corresponda realmente al build del dispositivo.
- Las tres rutas de captura, la importación y la limpieza comparten una
  reserva exclusiva que rechaza una segunda operación mientras XPF o la ruta
  de Documentos está en uso. El rechazo no espera ni bloquea la interfaz. El
  fixture confirma que solo una operación entra y que la siguiente puede
  arrancar al liberar la reserva.

## Decimoquinta pasada de estabilidad

- La ruta de captura consulta primero `/private/preboot/active` para obtener
  el hash del arranque actual. Abre ese marcador sin seguir enlaces, exige un
  archivo regular único, limita su lectura a 256 bytes y valida el texto como
  hash hexadecimal. Si no puede leerlo, mantiene la búsqueda anterior como
  fallback para no cerrar el acceso en dispositivos donde el marcador no esté
  disponible. La [descripción externa del marcador](https://theapplewiki.com/wiki/Filesystem:/private/preboot/active)
  no acredita por sí sola su formato o permiso en iOS 26; hace falta lectura
  física del dispositivo. El fallback recursivo aún puede elegir otra carpeta
  si hay varios hashes y el marcador está inaccesible.

## Decimosexta pasada de estabilidad

- Laboratorio muestra «Quitar kernelcache» también cuando los offsets no están
  listos. Así el usuario puede ejecutar la recuperación indicada tras un
  fallo de importación. La acción sigue bloqueada mientras la propia vista
  captura o importa y participa en la reserva común del kernelcache.
- La limpieza elimina el caché activo, el respaldo, los temporales de captura
  con el prefijo exacto y un UUID válido, y los cuatro nombres temporales
  heredados. Rechaza carpetas y retira enlaces finales sin tocar su destino;
  conserva archivos que solo se parecen al nombre de staging. Un fallo se
  comunica como limpieza parcial. Los temporales de una captura interrumpida
  permanecen hasta que el usuario ejecute esta acción.

## Decimoséptima pasada de estabilidad

- El registro de intentos Prepare lee como máximo 64 KiB desde un descriptor
  regular abierto sin seguir enlaces, sin bloqueo y con un único enlace duro.
  Exige lectura completa y que la identidad/tamaño del descriptor sigan
  iguales. Un registro corrupto, grande o especial no fuerza una carga sin
  límite. El escritor rechaza un JSON serializado mayor del mismo límite.
  Se conservaron las decisiones de intento único del laboratorio y la
  secuencia de checkpoints.

## Decimoctava pasada de estabilidad

- El fallback del catálogo Island ya comprueba tamaño y tipo del archivo de
  caché antes de cargarlo. Abre sin seguir enlaces, exige un archivo regular
  con un solo enlace duro y lee como máximo 2 MiB completos. Rechaza FIFO,
  carpeta, enlace y archivo excesivo, conservando los resultados y códigos de
  error del cargador anterior para los casos ordinarios. La descarga de red
  todavía llega como `Data` antes de comprobar su tamaño; esta corrección
  cubre el caché local, no el límite de memoria de una respuesta HTTP maliciosa.

## Decimonovena pasada de estabilidad

- El creador ZIP deja de convertir un fallo de lectura de una fuente en una
  entrada vacía aparentemente correcta. Propaga el error antes de crear el
  archivo de salida; un archivo realmente vacío sigue siendo válido. El
  formato y el orden de las entradas normales no cambiaron.

## Verificación local

- Decimonovena pasada: `verify_zip_source_read_failure.py` ejecuta el helper
  real con un archivo vacío y una ruta ausente; comprueba que la lectura
  sucede antes de crear el ZIP. Pasan la paridad del archivo Core, el
  constructor de paquetes Dock y la extracción de temas. Core/adaptadores y
  la app completa compilaron Debug/Release arm64 iOS sin firma. No se generó
  IPA.
- Decimoctava pasada: `verify_island_catalog_cache_reader.py` ejecuta el
  lector real con caché válido, límite exacto, exceso, enlaces, FIFO y carpeta.
  `verify_eagle_island_catalog_loader.py` conserva 528 casos de paridad entre
  el cargador público y Eagle, incluidos errores y caché sin red. El módulo
  Core/adaptadores y la app completa compilaron Debug/Release arm64 iOS sin
  firma. No se generó IPA.
- Decimoséptima pasada: `verify_prepare_attempt_journal_file.py` ejecuta el
  lector real con archivo pequeño, límite exacto, exceso de tamaño, enlace,
  hardlink, FIFO y carpeta. Las pruebas de cleanup y diagnósticos de Prepare
  vuelven a pasar, así como la compilación aislada Core Debug/Release arm64
  iOS. La app completa compiló Debug y Release iOS sin firma. No se generó IPA.
- Decimosexta pasada: el fixture de publicación verifica que «Quitar
  kernelcache» queda fuera de la rama de offsets listos, elimina temporales
  con UUID, conserva un archivo ajeno y el destino de un enlace, y rechaza
  carpetas y enlaces colgantes sin seguirlos. Debug y Release iOS compilaron
  sin firma; no sustituye la prueba visual de la pantalla en iPhone ni se
  generó IPA.
- Decimoquinta pasada: `verify_boot_manifest_hash.py` comprueba que el hash
  activo gana al primer directorio enumerado y que marcador inválido, enlace,
  FIFO o longitud excesiva conservan el fallback. La captura existente vuelve
  a pasar. La app compiló Debug y Release iOS sin firma. No se generó IPA.
- Decimocuarta pasada: `verify_kernelcache_import.py` compila y ejecuta el
  helper real con resolución simulada; el fixture de captura y publicación
  anterior vuelve a pasar. `verify_kernelcache_operation_gate.py` inyecta
  dos operaciones simultáneas y comprueba las cinco rutas de llamada. La app
  compiló Debug y Release iOS sin firma después del cambio de importación. No
  se generó IPA.
- Decimotercera pasada: fixtures reales del escritor sandbox y ambos
  overloads del manager, Whitelist, launchd, captura/publicación del
  kernelcache, identidad de arranque, limpieza de preferencias y preflight
  VFS. Incluyen enlaces, hardlinks, carpetas, FIFO, lecturas parciales,
  colisiones de nombres, captura fallida y preferencias ajenas. Pasaron las
  pruebas adyacentes de Whitelist, Screen Time, permisos, Passcode,
  MobileGestalt, rutas de Laboratorio y bloqueo VFS. El módulo Core y
  adaptadores, y la app completa, compilaron Debug/Release arm64 iOS sin
  firma y sin advertencias. No se generó IPA.
- Duodécima pasada: fixtures de UTF-8 partido, plist de launchd grande o
  simbólico, progreso inválido de Marketplace y destino local peligroso de
  Whitelist. Las pruebas de las pantallas adyacentes y los logs compartidos
  volvieron a pasar.
- Undécima pasada: los fixtures de logger Swift/nativo comprueban archivo
  normal, rotación, symlink, hardlink, directorio, FIFO y reapertura; los de
  medios, Custom Overwrite y Prepare cubren GIF grande, fuente sustituida y
  progreso no finito. `verify_eagle_native_names.py` vuelve a pasar tras
  reconocer la lectura remota acotada ya presente en el código.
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
  archivos recientes, symlinks y límite de recolección. Una prueba reprodujo
  el borrado incorrecto de una copia nueva con fecha original antigua y
  confirmó que ahora permanece mientras es reciente. Otra genera un MOV con
  primer fotograma en el segundo 1 y comprueba su miniatura y 17 PNG del Dock.
  La prueba de la hoja comprueba cierre bloqueado durante import/Apply/Restore
  y entrega global del resultado; sigue siendo una prueba de contrato SwiftUI,
  no una prueba del gesto en iPhone. Card comprueba el límite de lectura y que
  limpiar `card.cache` deja intacto un ancestro llamado `ancestor-cache`.
  Localización: frases y plantillas ejecutadas en Swift, con chequeo estricto
  de concurrencia.
- Card: un JPEG de 2700 × 2700 píxeles que antes producía un PNG superior a
  16 MiB ahora se reduce; la prueba verifica el límite antes de backup y
  escritura. Las pruebas de copia, acceso y observación de Wallet siguen
  pasando. Galería: una imagen real de Dock se carga; cabeceras malformadas,
  dimensiones excesivas, archivos locales grandes y enlaces simbólicos se
  rechazan. Los flujos restantes de red, caché, reintento y cancelación se
  comparan con Eagle 1.0.7.
- Temas: ZIP con más de 4096 entradas, entrada extraíble mayor de 16 MiB o
  expansión total superior a 128 MiB se rechazan antes de escribir archivos.
  Un ZIP con icono válido y archivos auxiliares de macOS grandes conserva el
  icono. Una imagen PNG válida pasa; otra con dimensiones excesivas, un archivo
  demasiado grande o un enlace simbólico se rechaza. Pasan la paridad
  histórica del extractor, la importación de Passcode y los casos de
  estabilidad del lector ZIP.
- Card/Fotos: archivo temporal grande, JPEG válido reducido, PNG RGBA detallado
  aceptado con escala menor, resultado acotado y selección tardía asociada a
  la solicitud vigente. Icono manual: PNG grande válido, PNG RGBA de 16 bits
  aceptado con escala menor, dimensiones extremas, archivo local superior a
  64 MiB, enlace simbólico y entrada inválida. Preferencias: plist de más de 16 MiB
  y salida serializada excesiva se rechazan sin invocar el escritor ni alterar
  el archivo. Un servidor local reproduce el cambio incorrecto de MIME de
  una animación GIF sin extensión después de entrar en caché; ahora conserva
  el MIME HTTP.
- RemoteCall: pruebas con transportes simulados cubren admisión, sesión activa
  frente a cuarentena, destrucción fallida y tardía, cancelación por timeout,
  reintentos bloqueados, reserva exclusiva y liberación incluso cuando falta
  un símbolo. El flujo Prepare también pasa con destrucción fallida. La prueba
  del traspaso comprueba que solo uno de 200 consumidores concurrentes puede
  tomar el mismo objeto mutable. La prueba de persistencia rechaza nueve
  estados ocupados o bloqueados, comprueba éxito y fallo nativos y descarta
  un éxito tardío tras el cambio de generación. Una prueba Objective-C del
  helper nativo comprueba fallo de cleanup, retención del objeto, límites de
  copia de tokens y el orden entre cleanup y publicación de preferencias.
  Otro harness Objective-C comprueba la lectura remota válida, vacía,
  demasiado larga y fallida.
- MobileGestalt: la prueba de preferencias comprueba que el cambio visible
  dependa del resultado de escritura y que desactivar una clave no cree un
  archivo ausente.
- Explorador: rutas del motor inyectado, resultados de directorio obsoletos,
  cancelación al cerrar la vista y exportación VFS simulada de 128 MiB con
  respuestas parciales de 64 KiB y solicitudes de hasta 1 MiB. El harness de
  daemons cubre admisión, cola FIFO, generación tardía y limpieza fallida.
  La prueba del bloqueo VFS confirma exclusión con 300 llamadas concurrentes
  y entrada anidada sin bloqueo mutuo. Una escritura inyectada durante una
  exportación invalida el resultado y elimina su copia parcial; la exportación
  normal de 128 MiB sigue pasando. El harness de Prepare rechaza recuentos
  nativos inválidos de directorio y comprueba la liberación de su memoria.
- Compilaciones genéricas iOS Debug y Release sin firma. No se generó IPA.
- Nueve verificadores de Island (Apply/Restore, carga, colección, selección,
  favoritos, filtro, paquete, transporte y catálogo) pasan otra vez. Cada uno
  comprueba su puente o modelo y sus escenarios ejecutables sin exigir que
  la pantalla entera conserve una firma visual antigua. Se mantienen las
  comparaciones pertinentes con el código público, las mutaciones negativas
  y los escenarios de datos; la prueba de paquete pasó en un simulador
  temporal. Ninguna de estas pruebas acredita un efecto en SpringBoard.
- Informes de Prepare: la lectura de los registros actuales y anteriores abre
  únicamente archivos regulares sin seguir enlaces simbólicos. El harness
  aislado confirmó el orden de sesiones Eagle/Lara, la coexistencia con los
  escritores nativos, el tratamiento de archivos inválidos y que un enlace
  hacia otro archivo no incorpora su contenido al informe. El informe se
  prepara en Application Support con la opción de protección hasta el primer
  desbloqueo; se publica con renombrado exclusivo dentro de la carpeta de
  informes abierta sin seguir enlaces. La poda enumera y borra desde ese
  descriptor. Las pruebas reprodujeron la sustitución de la carpeta antes de
  publicar y durante la poda: no hubo escritura ni borrado en el destino
  sustituido, los informes previos no se podaron tras un fallo de publicación
  y se limpiaron los temporales. Tras crear quince informes, quedaron diez y
  se conservó el último. Aún falta comprobar la protección del archivo en
  un dispositivo físico. Como el informe se comparte por una URL en
  Documentos, otro actor con acceso a Documentos puede cambiar esa ruta
  después de que Eagle la devuelve; el anclaje protege la operación de Eagle,
  no una URL compartida indefinidamente.
- Los verificadores de logger, historial y composición de Dock vuelven a pasar
  sin depender de la firma completa de una pantalla anterior. Mantienen las
  comparaciones precisas del logger, Store, rutas de diagnóstico y cambio de
  seguridad del informe; el Store se ejercitó en un simulador temporal que se
  eliminó después. El módulo aislado Core/adaptadores compiló en Debug y
  Release arm64 con comprobación estricta de concurrencia y sin símbolos del
  motor nativo. El registro exacto de archivos sigue siendo la puerta de
  membresía, sin recuentos manuales obsoletos.
- El modelo Dock vuelve a pasar 746 casos de paridad con el formato público y
  siete mutaciones negativas, incluidos identificadores de caché inseguros.
  Apply remoto, Restore y Apply integrado pasan con puertos de grabación y
  720 escenarios combinados; el filtro conserva 9632 comparaciones de
  clasificación y un fixture SwiftUI aislado. El borrado de medios propios
  se probó para Island y Dock con PID coincidente, desconocido y distinto,
  Restore y cambio de versión de iOS, sin invocar SpringBoard.
- Debug y Release terminan sin advertencias después del traspaso explícito.
  El contenedor usa `@unchecked Sendable` únicamente para sincronizar la
  entrega de una referencia; no convierte `RemoteCall` en un objeto seguro
  para uso simultáneo. La compilación Swift 5 no acredita una migración a
  Swift 6 estricto.
- La disponibilidad VFS se captura antes de encolar cada lectura y podría
  cambiar mientras la operación avanza. El bloqueo cubre las entradas VFS
  conocidas desde Swift; el contador detecta sus escrituras durante la
  exportación, pero no protege de escrituras ajenas al proceso. La reserva del
  daemon impide destruir su sesión mientras el trabajador la usa; la
  propiedad global frente a todos
  los consumidores de código nativo requiere validación adicional antes de
  afirmar exclusión completa.
- Pendiente: prueba física por modelo/build con aplicación visible, lectura
  del destino y restauración verificada. Una compilación no acredita efectos
  en SpringBoard ni compatibilidad completa con iOS 26. El 4 de diciembre de
  2026, `devicectl` mostró el iPhone 16 Pro registrado como `unavailable`; no
  se ejecutó una prueba de aplicación en ese dispositivo.
- La validación de una captura o importación comprueba cabecera y longitud,
  no certifica completamente IMG4 ni que sus bytes correspondan al build
  actual. Los temporales de captura pueden quedar tras un cierre inesperado
  hasta que el usuario ejecute «Quitar kernelcache».
  La comprobación de identidad de arranque y la restauración de importación
  se hacen por pathname y tienen una ventana de carrera frente a otro proceso
  que modifique Documentos. La reserva cubre las rutas conocidas dentro de
  Eagle, no cambios hechos por Files u otra herramienta. Queda pendiente una
  prueba física de captura, importación, Apply y Restore por dispositivo.
- El creador ZIP actual escribe por bloques de 64 KiB, rechaza tamaños,
  offsets y entradas fuera de ZIP32 y pasó una exportación local de 128 MiB.
  [El temporal de salida](experiments/eagle-zip-exclusive-output-2026-12-14.md)
  se abre exclusivamente y se comprueba antes de publicarlo. Estas pruebas
  no miden una exportación física ni cierran la carrera final de pathname
  frente a un escritor concurrente del directorio privado.
- El lector de `disabled.plist` conserva la interpretación heredada de una
  etiqueta ausente como habilitada. Un plist sin ninguna etiqueta consultada
  puede significar valores por defecto o nombres cambiados en otra versión;
  requiere evidencia del dispositivo antes de cambiar esa semántica.
