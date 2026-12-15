# Eagle: Custom Media y Card Theme Gallery

Fecha: 2 de diciembre de 2026. Especificación funcional proporcionada por el desarrollador para la rama `feature/eagle-custom-media-gallery`.

## Base y límites comprobados antes de implementar

- Base estable de comparación: `origin/main` (`318b9c9`). Base de trabajo: `independence/integration` (`1b84650`), conservada intacta junto con la estable.
- La integración conserva los identificadores de instalación y preferencias existentes, separa más lógica de app y acceso en componentes Eagle y conserva el backend nativo heredado. Eagle sigue siendo derivado de Lara bajo AGPL-3.0.
- Ambas bases admiten Prepare en iOS 26.0 y 26.0.1 para hardware permitido. Island Gallery, Dock Gallery y Aura bloquean sus efectos en iOS 26; Prepare no demuestra que estas funciones sean compatibles allí.
- Los ejecutores de Island y Dock reciben paquetes de fotogramas con dimensiones y formatos concretos. Ninguno acepta directamente una foto o un video de Photos. La conversión a un paquete nativo y su aplicación requieren validación de la ruta completa, lectura del resultado en el dispositivo y restauración selectiva.

## Dynamic Island — Custom Media

Conservar todos los estilos existentes. Permitir importar fotografías y videos desde la galería del dispositivo, ajustar recorte, posición y escala, previsualizar antes de aplicar, reproducir videos en bucle cuando sea viable, guardar y reutilizar personalizaciones, eliminar recursos importados y restaurar la apariencia original.

La biblioteca y vista previa local siguen separadas de SpringBoard. «Aplicar» en la misma ventana prepara fotogramas con la máscara alfa existente y llama al ejecutor nativo Island; solo comunica éxito si el ejecutor valida PID, transporte y respuesta. «Restaurar original» usa el ejecutor de Restore existente. Una vista previa correcta no acredita un efecto aplicado ni sustituye la prueba física.

## Dock — Custom Media

Compartir la infraestructura de importación, validación y biblioteca con Island. Permitir fotografías y videos propios, vista previa con proporciones del Dock, recorte, escala, posición y transparencia, y bucle de animación cuando sea viable. Guardar y reutilizar recursos, conservar las funciones actuales de ocultar o modificar el Dock y proporcionar restauración completa del estado original.

Evaluar consumo de memoria, almacenamiento y batería. Las restricciones de formato del ejecutor nativo y los límites por versión/dispositivo se comunican en la interfaz antes de cualquier intento de aplicación.

## Card — Theme Gallery

Ampliar la sección Card actual sin crear otro tipo de tarjeta ni sustituir su implementación. Incorporar temas prediseñados con miniaturas y vista previa individual, categorías, favoritos, identificación del tema activo y restauración del original. El catálogo debe permitir añadir temas en versiones futuras. Los recursos visuales deben ser originales o contar con permiso adecuado.

La aplicación utiliza la ruta existente de Card, incluidos sus respaldos y comprobaciones. La vista previa y la selección no se presentan como cambios aplicados al sistema.

## Arquitectura y puertas de validación

1. Una biblioteca Eagle compartida valida tamaño, formato, dimensiones y duración antes de guardar medios, limita el trabajo en memoria y almacena metadatos y miniaturas con nombres seguros. Los ajustes de encuadre son datos persistidos por recurso y superficie.
2. Island y Dock consumen esa biblioteca en vistas independientes. La importación, edición y eliminación no requieren Prepare ni modifican el sistema. Los botones Aplicar y Restaurar están en esa misma ventana, pero sus operaciones nativas siguen pasando por los ejecutores protegidos existentes.
3. Card reutiliza descubrimiento de tarjetas, escritura, respaldo y restauración actuales. Los temas prediseñados solo aportan arte y metadatos.
4. Verificar compilación, importación de archivos válidos e inválidos, persistencia, eliminación, recorte y vista previa, accesibilidad y regresiones de funciones existentes. Medir rendimiento y batería en dispositivo para contenido animado.
5. Registrar para cada efecto nativo: modelo, chip, iOS/build, commit de Eagle, operación, resultado, lectura en destino, restauración y anomalías. Sin esas pruebas, el efecto permanece **pendiente de validación física**.

No se amplían los gates nativos de iOS ni se cambian las protecciones de seguridad para implementar estas vistas.

## Estado de implementación de esta rama

- La biblioteca compartida importa fotos, videos y GIF compatibles desde Photos, guarda copias privadas, miniaturas y ajustes por recurso. Sus límites actuales son 24 MiB por foto, 12 MiB por GIF, 120 MiB por video, 30 segundos y 40 recursos/512 MiB por superficie. Las imágenes fijas se normalizan antes de guardarse; los videos se conservan como archivo validado. Se rechazan rutas simbólicas y un índice o archivo ausente.
- Island y Dock ya abren la biblioteca local desde sus galerías, muestran previsualización con recorte, escala y posición, y Dock incluye transparencia. La reproducción de video se pausa al salir, pasar a segundo plano o activar Reducir movimiento. El GIF conserva su primer fotograma en esta vista; su animación de vista previa requiere trabajo adicional.
- La vista previa de Dock usa ahora la proporción y el radio de esquina del PNG de 1146×318 que produce el renderizador, incluso en iPad y en ventanas divididas; antes calculaba el ancho con `UIScreen.main.bounds` y en iPad podía mostrar un Dock demasiado largo y estrecho. Esta corrección alinea la vista local con el paquete generado; el efecto visible y las dimensiones de SpringBoard en iPad siguen pendientes de prueba física por dispositivo.
- «Aplicar» y «Restaurar original» son visibles en la misma ventana de medios propios. Un renderizador compartido prepara 17 PNG de 1200×500 para Island y 1 o 17 PNG de 1146×318 para Dock; la máscara alfa Island reutiliza `PhotoAuraVortex`. Cada fotograma se limita a 2 MiB y el paquete a 30 MiB. La foto es estática, un video usa hasta sus primeros 2,83 segundos a 6 fotogramas/s y el GIF usa su primer fotograma. La vista previa de video limita su bucle al mismo intervalo. Tras la llamada nativa se elimina el paquete temporal; el archivo original permanece en la biblioteca. La insignia de activo requiere el ID del recurso, flag y PID actuales. La acción utiliza los gates de iOS 17/18, sesión, transporte y lectura de resultado ya existentes. El usuario confirmó aplicación y restauración física de la foto del Dock en iOS 18.6.2; faltan el log nativo de ese intento y pruebas equivalentes de Island, video y otros dispositivos.
- Card Theme Gallery incorpora diez diseños abstractos generados localmente, con categorías, miniaturas, favoritos y vista previa. Aplica mediante el flujo Card existente, comprueba bytes después de escribir y conserva la copia original. La insignia de activo depende de la lectura actual de la tarjeta. Su efecto visible y restauración aún requieren prueba física.

Validación local del 2 de diciembre de 2026: build iOS arm64e Debug sin firma correcto; verificador del almacén (persistencia, ajustes, autorización obsoleta, symlink y borrado selectivo), render de fotogramas Dock/Island con foto y video sintéticos y la máscara alfa incluida, galería Card (tipos y selección), respaldo Card, resultado Restore de Island/Dock, cobertura vietnamita y pertenencia de 291 fuentes al proyecto pasaron. El test de video detectó que la tolerancia temporal predeterminada repetía un único fotograma; se fijó tolerancia cero y pasó la prueba de fotogramas distintos. Posteriormente, en esta conversación, el usuario confirmó que una foto se aplicó y se restauró en iOS 18.6.2 tras probar Dock Custom Media. Se trata de un reporte físico positivo para esa superficie, sin log ni lectura independiente del destino; el modelo exacto y el hash del IPA instalado no fueron reconfirmados en la respuesta. No se publicó compatibilidad nueva.

Artefacto local: `build/Eagle.ipa` (13 634 191 bytes; SHA-256 `ad8a1ccef8e63d053560b53f44bdab6dbfaff9d0aaa9c82497c600a68af61f39`). El ZIP pasó verificación de integridad y contiene `com.leonardobaptiste.laracustom`, versión 1.0.7 (102). Se genera con `./scripts/build_ipa.sh` y debe firmarse para el dispositivo de prueba antes de intentar una instalación.

Los ejecutores nativos actuales de Island y Dock aceptan las versiones iOS 17/18 que ya soportaban; iOS 26 está cerrado para esos efectos, aunque Prepare pueda admitir 26.0/26.0.1 en hardware elegible. La biblioteca y sus vistas previas son funciones locales de la app y no demuestran un cambio en SpringBoard. Falta medir en dispositivo Island, video, consumo de recursos y restauración en más modelos/versiones. Card requiere prueba física de escritura, lectura, aspecto visible y restauración en una tarjeta compatible.

## Ruta de compatibilidad iOS 26.0

- La matriz pública admite intentar Prepare en 26.0/26.0.1 para hardware elegible, pero Island Gallery, Dock Gallery y Aura tienen un gate de efecto limitado a iOS 17/18. El Centro de Compatibilidad distingue ahora esos dos estados; el botón de medios propios rechaza una versión no admitida antes de generar fotogramas.
- La rama local `Eagle-IOS26-Lab` conserva cambios **sin commit** para un iPhone 14 Pro con iOS 26.0 RC build `23A340`, incluidas sondas de host/superficie. No se mezclaron con esta rama: su objetivo exacto y la ausencia de resultado físico no justifican habilitar iOS 26.0 en todos los dispositivos.
- Apple documenta un fallo conocido al usar la búsqueda del selector de Fotos en iOS 26. No demuestra una regresión de la importación de Eagle ni un fallo de SpringBoard. Véase [iOS & iPadOS 26 Release Notes](https://developer.apple.com/documentation/ios-ipados-release-notes/ios-ipados-26-release-notes).
- Para ampliar una superficie se requiere modelo y build finales concretos, Prepare aislado, sonda de host sin mutación, una sola aplicación, verificación visible y de lectura, Restore y registro de reinicios o bloqueos. La prueba positiva de Dock en iOS 18.6.2 no se extrapola a iOS 26.
