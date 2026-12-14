# PosterBoard: comprobar selector antes del refresco de idioma

`PosterBoardWriter.refreshCollections()` conserva su escritura de preferencias
de refresco. En iOS 18 y posteriores intentaba además llamar al método privado
`+[IPSettingsUtilities setLanguage:]` si la clase estaba presente. La presencia
de la clase no prueba que el selector exista en cada versión: una llamada
desconocida puede cerrar Eagle durante la actualización de fondos.

La ruta ahora exige `responds(to:)` antes de `perform`. Si falta el selector,
omite solo ese aviso de idioma y devuelve el resultado de la escritura de
preferencias. No cambia los gates de instalación, el contenido de los fondos
ni las rutas de acceso a PosterBoard.

`verify_posterboard_writer.py` compila el writer real con una clase de prueba
`IPSettingsUtilities` sin el selector y comprueba que `refreshCollections()`
termine sin invocarlo. `verify_posterboard_safety.py` conserva los casos de
preferencias, staging y exclusión de importaciones. Un build iOS sin firma
comprueba tipos y enlace; el refresco visual en iOS 26 requiere un dispositivo.
