# Identidades y pantalla de traslado de datos

La app principal usa `app.eagle.personalization`, nombre visible Eagle y
versión 1.0.8 (105). El identificador histórico se conserva exclusivamente
para el puente Eagle Transfer, `com.leonardobaptiste.laracustom`. No se alteran
retroactivamente los manifiestos públicos de las versiones anteriores.

`EagleMigrationBridge/EagleMigrationBridge.xcodeproj` es un proyecto separado
con una única aplicación. Sus siete fuentes explícitas son la entrada SwiftUI
propia, la vista de transferencia, los tres archivos Core de migración, el
lector/escritor ZIP y el lector acotado de datos. Enlaza zlib y frameworks del
sistema; no incorpora el arranque de Eagle, fuentes nativas, frameworks
empaquetados ni fases de scripts. Copia los 16 avisos y licencias existentes.
Tiene schemes compartidos, al igual que el proyecto principal. No requiere
ni declara App Group o permisos adicionales.

El puente solo ofrece Exportar. La instalación principal ofrece Importar en
su bienvenida o iniciar una instalación nueva tras confirmar que la app
anterior conserva sus datos. Settings enlaza únicamente a Exportar; no
reemplaza datos debajo de propietarios de app ya inicializados. El gate de
arranque de la app principal es responsable de recuperar una importación
interrumpida antes de crear esos propietarios.

Las operaciones del servicio son síncronas y se ejecutan en workers. La
pantalla mantiene el acceso security-scoped del archivo durante toda la
importación. La exportación produce un archivo en disco y usa
`UIDocumentPickerViewController(forExporting:asCopy:)`; no crea un
`FileDocument` con todo el paquete en memoria. La copia temporal conserva un
recibo de inode, se elimina después de que Files termine o cancele y retira
únicamente su archivo y un directorio vacío. La pareja `lstat`/`unlink` no
constituye una operación atómica frente a un proceso externo.

La UI recuerda conservar la instalación anterior y el paquete hasta revisar
favoritos, medios y originales de recuperación en la nueva. Aclara que el
paquete contiene datos dentro del contenedor y que archivos externos y
permisos no se transfieren automáticamente. La etiqueta de Settings tiene
las cinco traducciones actuales. La pantalla compartida usa español o inglés
según la preferencia de la instalación; los otros idiomas muestran inglés.
No se presenta como una traducción completa de ese flujo a los cinco idiomas.

Los verificadores de identidad ahora distinguen el ejecutable principal
Eagle del exportador EagleTransfer y conservan la identidad histórica de los
manifiestos públicos. No permiten identificadores arbitrarios. Las pruebas
de fixtures incluyen un ID no permitido, el ID antiguo con ejecutable
incorrecto y el puente correcto. `verify_eagle_identity_projects.py` también
comprueba la lista de fuentes locales y, opcionalmente, el `.app` del puente.

La configuración del proyecto no acredita que el puente se instale sobre la
app anterior con la firma real del usuario. La continuidad del contenedor,
el flujo de Files y la importación en el dispositivo requieren prueba física.
No se generó IPA ni se modificaron herramientas de empaquetado.
