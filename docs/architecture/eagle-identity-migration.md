# Cambio de identidad de Eagle con traslado de datos

La rama `feature/eagle-identity-migration-20261221` parte de Eagle 1.0.8 (105)
con el identificador anterior; esa referencia permanece en
`feature/eagle-access-expansion-20261220` / `9db52df5`.

| Producto | Nombre visible | Identificador |
| --- | --- | --- |
| Aplicación principal | Eagle | `app.eagle.personalization` |
| Puente de exportación local | Eagle Transfer | `com.leonardobaptiste.laracustom` |

El puente es un proyecto separado y solo incluye la interfaz de traslado,
el servicio de datos, el codec, la política de rutas y las utilidades de
archivos/ZIP. No arranca Eagle ni enlaza su motor nativo. Los créditos y
licencias históricas se conservan; cambiar la identidad no cambia la autoría.

## Transición para el mismo iPhone

1. Conservar la instalación actual. Instalar el puente **como actualización
   de esa identidad**, usando una firma compatible con la instalación
   existente. Comprobar físicamente que sus datos siguen presentes antes de
   asumir que se obtuvo el contenedor anterior. Otro identificador o una
   firma que no permita la actualización no garantiza acceso a ese contenedor.
2. Exportar desde Eagle Transfer y guardar `Eagle-Transfer.eaglemigration`
   fuera del contenedor de la app antigua, por ejemplo en una ubicación de
   Archivos elegida por el usuario. Conservar esa copia privada.
3. Instalar Eagle con la nueva identidad. En la primera apertura, importar el
   archivo. La interfaz normal y sus almacenes se crean después de terminar
   la importación o de confirmar expresamente una instalación nueva.
4. Revisar idioma, favoritos, composiciones, medios, escenas y las copias
   guardadas. Validar la restauración de cada función que se utilizaba antes.
5. Mantener el puente y el archivo exportado hasta terminar esas pruebas.
   El programa no desinstala la app anterior ni elimina sus originales.

La migración está implementada en código; esta secuencia aún requiere una
prueba física con las firmas y métodos de instalación que usarán los usuarios.
No se ha empaquetado ni publicado un IPA de esta transición.

## Datos incluidos y autoridad

- Se trasladan `Documents`, `Library/Application Support` y `Library/Caches`,
  incluidos nombres ocultos, medios y originales locales de restauración.
- Las preferencias proceden únicamente del dominio persistente de la app.
  Se conservan favoritos y ajustes; se adaptan las rutas al contenedor nuevo.
- Se verifican y adaptan los recibos locales que dependen de una ruta. Los
  PNG, vídeos, fuentes y datos originales opacos conservan sus bytes.
- Los archivos externos al contenedor no se leen, trasladan ni eliminan.
  Sus referencias y recibos previos se conservan sin crear confianza nueva;
  su accesibilidad y restauración necesitan comprobación en el dispositivo.
- No se trasladan estados runtime, offsets, tokens, bookmarks de acceso,
  kernelcaches ni solicitudes de atajos pendientes de la instalación anterior.
  No se convierte una preferencia en un permiso válido para la nueva app.
- Tampoco se vuelven a incluir paquetes `.eaglemigration` guardados en
  Documents, para evitar copiar archivos de traslado dentro de otros.

## Publicación y recuperación

Exportación comprueba un inventario antes y después de crear su snapshot y
paquete. Un cambio concurrente invalida el intento, sin anunciarlo completo.
Importación verifica el paquete y adapta metadatos en staging antes de
publicar. Las raíces y preferencias anteriores de la nueva instalación se
conservan en `Library/.EagleIdentityMigration/Import-…/Previous` y
`PreviousPreferences.plist`. No se hace una mezcla silenciosa de originales
de dos perfiles: el traslado sustituye el perfil de la nueva instalación y
retiene su estado previo para recuperación.

Desde el build 106, las instalaciones nuevas guardan el estado de traslado
en `Library/.EagleIdentityMigration`, fuera de las tres raíces que sustituye
la importación. El build 105 intentaba crearlo directamente en la raíz del
contenedor, donde una instalación con sandbox puede rechazar la escritura
y bloquear la primera apertura. Si ya existe la carpeta de la ubicación
anterior, se conserva y utiliza allí; dos ubicaciones simultáneas detienen
la apertura para no elegir silenciosamente un estado de recuperación.

La regresión del build 106 comprueba el primer arranque, la elección de una
instalación nueva y la reapertura con una raíz de prueba `0555` y `Library`
`0700`; también comprueba una recuperación interrumpida en la ubicación
anterior y conflictos sin cambios de datos. Es una prueba de permisos de
archivos en el host, no una validación física del sandbox ni de la importación
en iOS.

El journal permite restaurar las raíces anteriores tras una interrupción
previa a la confirmación, o completar una importación ya confirmada. Se procesa
antes de abrir los almacenes de funciones. Una recuperación incierta detiene
la apertura del perfil y conserva el journal y sus archivos.

Un marcador de importación completada impide que un journal residual vuelva a
escribir preferencias o favoritos que el usuario haya cambiado después.
Una exportación rechazada después de publicar el paquete retira solo ese
archivo si conserva el recibo de identidad; un sustituto se mantiene intacto.

El arranque normal conserva los efectos globales ejecutados una sola vez y
la observación agregada de `scenePhase` en `App`. El gate no convierte el
initializer repetible de un View en un segundo arranque global.

## Evidencia del corte integrado

Código compilado: `592b1a32`. Los cambios posteriores de documentación no
modifican los ejecutables.

| Producto | Compilación sin firma | SHA-256 del ejecutable |
| --- | --- | --- |
| Eagle 1.0.8 (105), `app.eagle.personalization` | Release iPhoneOS arm64e, salida 0 | `62c8535934e6c949a9ed3512c44b6016ded35a21d41ec56e7bcc2346fdb8ccc4` |
| Eagle Transfer 1.0.8 (105), identidad anterior | Release iPhoneOS arm64, salida 0 | `508c9f779f32a2966ad76786b57d398a82584914b7a3f77f7dc25a30d679f203` |

Registros: `/tmp/eagle-identity-main-592b1a32.log` y
`/tmp/eagle-identity-bridge-592b1a32.log`. El principal no registró errores ni
avisos. El puente emitió el aviso de Xcode que omite extraer AppIntents porque
no depende de ese framework; compiló correctamente.

Los `.app` compilados conservan los 16 textos de licencia/avisos exactos.
La inspección del puente confirma siete fuentes locales explícitas, solo
bibliotecas del sistema y ausencia de símbolos o entradas del motor nativo.

Pasaron 13 verificadores enfocados: transacción de migración, política de
datos, codec, proyectos/identidades, dependencias y sus 13 fixtures negativos,
pertenencia de fuentes, vietnamita, migración de idioma, recuperación de
estilos, integración visual de arranque, barra de estado y logger. Los
registros de esta tanda usan `/tmp/eagle-identity-final-*.log`; idioma y
logger se repitieron después del cambio de arranque de una sola ejecución.

La prueba transaccional termina procesos en siete puntos de publicación y
recupera en un proceso nuevo. También comprueba originales exactos, marcadores
ocultos, preferencias, rechazo de perfiles ya iniciados, cambios concurrentes
durante exportación, journal residual/contradictorio y limpieza de exportaciones
fallidas sin borrar sustitutos. El codec pasó corrupción, hashes, rutas,
enlaces, destinos ocupados, vacíos, acentos y cancelación. Su traslado de
1.073.741.947 bytes usó unos 73 MiB de memoria residente en el host.

Los manifiestos públicos históricos conservan la identidad anterior. Una
futura distribución de la identidad nueva necesita una entrada diferenciada;
esta revisión no publica ni valida un canal de distribución nuevo.

## Límites comprobados

- Paquete y datos totales: hasta 3 GiB, con límites de archivos, carpetas y
  manifiesto. Un exceso falla; no se omiten datos de usuario silenciosamente.
- Se necesita espacio para las copias de trabajo: exportación reserva margen
  para snapshot, bloques y paquete; importación para entrada privada y staging.
- Los metadatos que necesitan adaptar referencias al contenedor tienen un
  límite de 256 MiB. Un registro mayor que requiera reescritura se rechaza;
  los blobs grandes sin referencias se conservan sin decodificar en memoria.
- Se rechazan enlaces, tipos especiales, rutas fuera de las raíces, colisiones
  de mayúsculas y paquetes dañados. Se conservan nombres distintos con acentos.
- El servicio requiere los identificadores exactos anteriores. No se ha
  validado una herramienta de firma que los cambie o añada sufijos.
- El asistente compartido usa español e inglés; los otros idiomas muestran
  inglés. La etiqueta de Ajustes está traducida a los cinco idiomas de Eagle.
- Los archivos de traslado contienen datos privados y no están cifrados.
  Sus hashes comprueban integridad, no autentican quién creó el paquete.

Las pruebas de proceso interrumpido no equivalen a una prueba de pérdida de
alimentación ni a una actualización física entre identidades.
