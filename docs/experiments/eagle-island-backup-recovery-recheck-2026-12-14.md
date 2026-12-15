# Recuperación selectiva del respaldo de Island

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/island-backup-recovery-recheck-2026-12-14`, basada en
`b5a614fa`. Reevalúa el laboratorio `dfa49c4d` sin modificarlo.

Cuando fallaban tanto la publicación de una caché nueva como la devolución de
la anterior, Eagle podía dejar la copia previa en
`.previous-<id>-<UUID>`. El laboratorio anterior podía reconocer esa copia,
pero no se integró porque el lector nativo volvía a abrir los PNG por ruta sin
comprobar su identidad. El lector actual recibe los 17 SHA-256 del manifiesto
y verifica los bytes obtenidos mediante descriptor en el punto de uso. Si la
ruta cambia después de esta selección, Apply rechaza el fotograma distinto.

`prepareVerified` consulta un respaldo solo cuando la caché canónica no es
válida y su nombre no está ocupado. Limita el recorrido a 256 entradas y
ocho candidatos con nombre exacto. Abre el directorio con `O_NOFOLLOW`, exige
exactamente 17 PNG regulares sin hardlinks, lee como máximo 2 MiB por frame
desde descriptores, y compara hash, cabecera y 1200 × 500 con el manifiesto
seleccionado. Comprueba otra vez la identidad del directorio y de la raíz
antes de devolver un `EagleIslandLiveFrameReceipt` con esos hashes. El
respaldo permanece en su sitio: esta ruta no mueve ni borra el respaldo, la
caché canónica ni otros archivos. Un respaldo inválido pasa al flujo normal
de descarga; si no hay red, se informa error.

La prueba del paquete ejecuta los 70 escenarios anteriores y nueve estados de
respaldo preexistente: válido, hash distinto, archivo extra, destino ocupado,
enlace al directorio, enlace a un frame, hardlink, nombre ajeno y cancelación. El caso
válido devuelve el respaldo antes de descargar; los rechazos dejan los
archivos originales intactos. El fixture nativo mueve el directorio validado,
coloca otro PNG válido de 1200 × 500 bajo el nombre antiguo y confirma que el
lector rechaza sus bytes en el punto de uso. La fuente antigua congelada
carecía de esa comparación; el laboratorio `dfa49c4d` ya había reproducido
la sustitución de ruta.

Esto recupera el uso de una copia, no garantiza almacenamiento duradero: iOS
puede purgar Caches. Sin un manifiesto disponible y coincidente no se usa el
respaldo; si la caché canónica está ocupada, la recuperación tampoco desplaza
ese contenido. Tampoco confirma efectos en SpringBoard ni Restore en un
iPhone. La comprobación en simulador y el build sin firma sólo prueban el
código y sus límites de fallo.
