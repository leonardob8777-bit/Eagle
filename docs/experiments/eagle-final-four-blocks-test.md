# Validación de los cuatro bloques finales

Rama: `independence/integration`. Referencia previa: `8c5b54a`.
Las comprobaciones de código y compilación no sustituyen esta prueba física.
Todavía no se ha instalado esta revisión en el iPhone del usuario.

## Preparación

Usar una actualización sobre la instalación existente, conservando su bundle
ID y una firma válida. No desinstalar Eagle para esta prueba: se deben validar
los datos de la actualización. Conservar el IPA anterior y exportar el reporte
de diagnóstico antes de actualizar. Anotar modelo, versión/build de iOS,
commit probado y método de firma/instalación.

## Preferencias y acceso

1. Abrir Eagle sin preparar acceso. Confirmar que temas, repositorios y
   selecciones guardados siguen visibles. Abrir Herramientas no debe preparar
   el motor ni emitir un token nuevo por sí solo.
2. Si había un token o una reparación de iconos pendiente, comprobar que el
   valor o estado visible se conserva. Registrar el estado; no emitir tokens
   adicionales ni forzar una reparación únicamente para probar la migración.
3. En un dispositivo/build ya compatible con el motor, preparar una sola vez
   siguiendo el flujo normal. Registrar éxito/error y tiempo. No ampliar la
   matriz de compatibilidad a partir de esta actualización.
4. Cerrar y reabrir la app. Confirmar que no reaparecen preferencias retiradas
   y que no se considera válido un estado del motor de otro dispositivo/build.
   No editar manualmente offsets o identidades del motor para simularlo.

## Fuentes y recursos

1. Si ya había repositorios guardados, confirmar nombres, orden y fuentes
   descargadas. Los repositorios elegidos por el usuario se conservan, incluso
   si uno apunta al catálogo antiguo. No retirarlos para forzar el nuevo.
2. En una instalación sin lista explícita, el predeterminado debe ser
   **Eagle Fonts**. El catálogo es local; descargar sus archivos requiere red.
   Las tres familias oficiales tienen revisión y SHA256 fijados.
3. Fira Sans Regular, Go Regular y Go Mono son candidatos originales sin la
   preparación para sustituir fuentes de iOS. Deben indicar **Requiere
   preparación para iOS**. Se pueden descargar y previsualizar. Intentar
   aplicarlas desde el catálogo debe mostrar el mensaje y conservar la fuente
   actual, sin escritura nativa.
4. Las copias antiguas descargadas deben aparecer como entradas guardadas
   cuando se usa el catálogo de Eagle. No deben confundirse con el candidato
   oficial del mismo nombre. No se afirma que toda fuente antigua o importada
   manualmente sea compatible con cualquier iOS.
5. Compartir la guía desde Repositorios y comprobar que abre el archivo de
   texto con su ejemplo JSON. Las licencias de las familias oficiales están
   incluidas en el paquete.
6. El botón de overlay experimental ya estaba comentado y sigue así. No
   activarlo para esta validación. Su recurso compilado ahora es EagleBrandMark
   local; el cambio no añade un efecto disponible al producto.

## Registros y recuperación

1. Exportar un reporte después del intento de Preparar. El actual debe usar
   `eagle.log`; los antiguos sirven solo como historial.
2. Comprobar Deshacer/Restaurar únicamente sobre una operación descartable que
   ya se haya validado para ese dispositivo. Los originales deben conservarse;
   un error al leer un respaldo debe detener el flujo con un mensaje.
3. Registrar por separado: instalación, inicio, preferencias, acceso preparado,
   efecto visible y recuperación. Si hay congelamiento/reinicio, conservar el
   diagnóstico y no encadenar otros efectos sobre un estado incierto.

Las pruebas de sondas de sandbox/RemoteCall realizadas en el Mac usan archivos
temporales e IPC simulado. Su cambio de nombre requiere la observación del
Prepare normal en el dispositivo; no prueba acceso nuevo ni compatibilidad
pública. No fusionar ni publicar como validación física completada.
