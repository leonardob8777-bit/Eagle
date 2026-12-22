# Eagle 1.0.8 (106): funciones de la app sobre el motor del snapshot 104

Base exacta: `073d98710b77e029862833f6f782afc9ba9e33cf`.
Rama: `build/eagle-108-app-on-104-engine-20261222`.

Esta integración trae la nueva identidad `app.eagle.personalization`, el icono,
Compatibility y el flujo Transfer Eagle Data de 1.0.8. Incluye el arreglo de
primera apertura `d1da2a4f`, que usa Library para el espacio de migración.
Los proyectos principal y de transferencia conservan 1.0.8 (106).

Se seleccionaron `03bcdc3c`, `753f5e0b`, `aa9dc911`, `693e0161` y la serie de
aplicación desde `9db52df5` hasta `045110d1`, más `d1da2a4f`. No se trajeron
los cambios de motor posteriores al snapshot 104: el árbol kexploit, los
adaptadores de acceso, EagleAccessManager y el tratamiento histórico de
Passcode coinciden con esa base. Esta selección no declara resueltas las
observaciones previas de auditoría.

El empaquetado principal valida la identidad nueva. El puente Eagle Transfer
es una app separada de exportación, con siete fuentes Swift locales y
bibliotecas del sistema. Necesita conservar la identidad antigua para poder
acceder a su contenedor cuando se instale con una firma compatible.

## Traslado de una instalación anterior

1. Conservar la app anterior y sus datos.
2. Instalar Eagle Transfer como actualización sobre esa app usando la misma
   identidad de firma; si el instalador no permite actualizarla conservando
   los datos, detener ese paso.
3. Exportar el archivo `.eaglemigration` a Archivos.
4. Instalar Eagle 1.0.8 con su identidad nueva e importar el archivo en la
   primera apertura.
5. Conservar el archivo exportado y la instalación anterior hasta comprobar
   favoritos, medios y copias de recuperación.

Las firmas ad hoc del IPA se sustituyen al instalar con el método habitual.
La compilación y la verificación del paquete no prueban continuidad del
contenedor, importación real, efectos visuales ni Restore en un iPhone.
