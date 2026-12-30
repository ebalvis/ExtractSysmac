# Muestra sintética de importación

`Proyecto.json` es un modelo de prueba del esquema de análisis 1, no una
extracción de `.smc2`. Incluye FB_Test, FC_Double y Main; parámetros, comentarios
Unicode, local retentiva, constante, VAR_IN_OUT, array de dos dimensiones y
global Shared en `%IX0.1`.

Generar y validar desde la raíz:

```powershell
python Tools/get_iec_schema.py Output/IEC_Schema
python Tools/sysmac_xml.py Samples/IEC61131-10/Proyecto.json --include-globals --output Output/XML_Prueba --xsd Output/IEC_Schema/IEC61131_10_Ed1_0.xsd
```

El modelo sirve para comprobar representación y aceptación del importador.
Main requiere asignación manual a una tarea en el proyecto de prueba. Shared
requiere revisar su dirección según CPU y contexto de simulación. El estado
retentivo no se modifica en el cuerpo: añadir un escenario específico para
probar retentividad si el contexto de simulación permite evaluarla.

No se ha importado ni compilado en Sysmac Studio. El texto de prueba no pretende
controlar una máquina. Ver `Documentation/Exportador_XML.md` para el recorrido.
