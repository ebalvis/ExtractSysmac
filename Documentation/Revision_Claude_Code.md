# Entrega técnica para revisión con Claude Code

Fecha: 2026-10-04. Versión de trabajo Delphi 2.3, exportador Python experimental
0.1. Cambios locales sin commit; no atribuir todo el diff al último turno.

## Objetivo de la revisión

Evaluar si la extracción conserva información suficiente para revisar código
Sysmac y si el nuevo exportador expresa correctamente el subconjunto IEC XML.
Priorizar pérdidas silenciosas, mezcla de ámbitos, ejecución ST mal ordenada,
errores de formato/tipos y falsas garantías de compatibilidad.

No dar por hecho que XML válido compila, que compilar prueba equivalencia o que
un diagnóstico léxico justifica eliminar una variable. El proyecto aún no tiene
una prueba de importación realizada en Sysmac Studio.

## Mapa del código

| Archivo | Responsabilidad |
| --- | --- |
| Source/uSysmacExtractor.pas | ZIP, OEM jerárquico, XML/JSON internos, declaraciones, E/S, DUT, ST y TXT/CSV |
| Source/uSysmacAnalysis.pas | JSON contractual, fuentes por hash, métricas, llamadas/referencias léxicas |
| Source/uMainForm.pas/.dfm | VCL, selección de archivo/carpeta/salidas y control de proceso |
| Source/ExtraerSysmac.dpr | CLI, opciones y códigos de salida |
| Source/ExtraerSysmacGUI.dpr | Entrada GUI |
| Tools/build.ps1 | Compilación directa dpr Win32/64 y suite Python |
| Tools/sysmac_workflow.py | Comparación de modelos y vigilancia de exportaciones estables |
| Tools/sysmac_xml.py | Exportador IEC 61131-10 ST, tipos, selección, manifiesto |
| Tools/validate_xml.ps1 | Validación local .NET/XSD sin DTD/resolución externa |
| Tools/get_iec_schema.py | Descarga opcional del esquema oficial y procedencia |
| Tests/test_extractor.py | Extracción sintética, regresiones y corpus local opcional |
| Tests/test_workflow.py | Diferencias y vigilancia/cache |
| Tests/test_xml.py | Subconjunto XML, rechazos, determinismo, CLI y XSD opcional |
| Samples/IEC61131-10 | Modelo sintético mínimo para importación manual |

## Cambios ya presentes en el árbol

La sesión incorporó resolución por contexto OEM, deduplicación por POU/ámbito,
fusión de campos compatibles con avisos ante conflictos, conservación de ST breve
y huérfano, orden de secciones, retornos de funciones, VAR_IN_OUT, retentiva
individual, parser JSON de InlineST y BOM/entidades XML. Añadió análisis, comparación,
vigilancia y controles GUI. Consultar CHANGELOG 2.3 para detalles.

La última ampliación añade el exportador XML y su documentación. No modifica
los `.smc2` originales ni integra un botón de exportación en la GUI. Python es
una herramienta separada para mantener revisable el contrato y validar el formato.

Cambios del usuario preexistentes: `.dproj`, `.res`, fixtures/carpetas de Tests.
Preservarlos. El corpus local contiene proyectos que pueden no estar disponibles
en otra máquina. No convertir su ausencia en una prueba superada.

## Reproducción

Python 3 y Delphi dcc32/dcc64 en PATH. Actualmente disponible Delphi 37.0.

```powershell
python Tools/get_iec_schema.py Output/IEC_Schema
$env:IEC_XML_XSD = (Resolve-Path Output/IEC_Schema/IEC61131_10_Ed1_0.xsd).Path
./Tools/build.ps1 -Platform Win32 -RunTests -LocalFixtures
./Tools/build.ps1 -Platform Win64 -RunTests -LocalFixtures
```

Si no hay Delphi:

```powershell
python -m unittest discover -s Tests -p test_xml.py -v
python -m unittest discover -s Tests -p test_workflow.py -v
```

Sin IEC_XML_XSD, la prueba XSD se omite explícitamente. Sin EXTRACTOR_EXE,
las pruebas de ejecutable y vigilancia dependientes del motor se omiten.
El script de build establece EXTRACTOR_EXE por plataforma y descubre test_*.py.
La compilación directa no reproduce configuraciones particulares del dproj.

## Contratos y puntos de atención

1. Analisis/Proyecto.json esquema 1 conserva `pous.declarations` y también
   `variables`. El exportador usa declarations para locales y variables para
   globales. Revisar consistencia y cobertura del modelo, especialmente POU sin
   interfaz completa, bibliotecas y fuentes huérfanas.
2. `extraction_has_warnings` o `extraction_warnings` impiden exportar. Esto es
   conservador, pero ausencia de avisos no demuestra extracción exhaustiva.
3. Selección POU explícita para proyectos mixtos. Todos los cuerpos del POU deben
   ser ST y el orden debe ser conocido/único. No convertir InlineST aislado como
   si fuera toda la ejecución Ladder.
4. Se exportan solo STRUCT alcanzables desde tipos de declaraciones/retorno y
   globales elegidas. Revisar dependencia circular y tipos omitidos; no hay parser
   de alias/enums ni detección semántica de funciones invocadas en ST.
5. Tipo/FB no incluido exige --external-type. Eso documenta una dependencia,
   pero no verifica que exista en la instalación. Los parámetros `TypeName`
   admiten cadenas a nivel XSD; verificar tipos también con el compilador real.
6. Revisar constantes vs RO Omron, EN implícito, retentiva, orden de parámetros,
   constantes externas, VAR de función convertido a TempVars y agrupación de
   listas. Los casos con atributos no representables se rechazan.
7. Direcciones Omron y offsets DUT no tienen conversión universal. No corregir
   diferencias multiplicando unidades sin especificación de origen/destino.
8. Código ST se conserva como texto XML escapado; no se refactoriza automáticamente.
   Comprobar saltos de línea, Unicode, caracteres XML ilegales y comentarios.
9. Hash original es procedencia declarada; analysis_sha256 refleja cambios reales
   de la copia editada. No exigir que el hash viejo de una sección coincida si se
   ha editado `code`: el manifiesto calcula el hash del cuerpo emitido.
10. Paquete requiere destino nuevo. XML final se publica tras validar y escribir
    manifiesto. Los fallos pueden dejar candidatos pending; no usar esos archivos
    como evidencia de exportación exitosa. No hay transacción ante corte eléctrico.
11. No resolver DTD/red al validar. Probar que un namespace ajeno produce error
    y que --xsd no pueda ofrecer un falso éxito de documento sin esquema.
12. `compare` es textual/declarativo. Una importación puede alterar configuración
    y formato. Un diff vacío no acredita equivalencia de comportamiento o timing.
13. GUI síncrona, sin cancelación; revisar reentrancia y callbacks. No se ha
    realizado prueba visual de la GUI en esta sesión.

## Evidencia y pendientes

Validación de esta entrega (2026-10-04): CLI y GUI compilados en Win32 y Win64
con Delphi 37.0, sin avisos. Suite final: **25 pruebas superadas por plataforma**,
incluyendo corpus local y validación XSD; ninguna omitida en esas ejecuciones.
La prueba visual GUI y las pruebas dentro de Sysmac no se han ejecutado.

Esquema utilizado: IEC61131_10_Ed1_0.xsd, SHA-256
`f2d595c077fc2294be5a48ca097848e582afec977de47c0c91ab2a035d5c7680`.
ZIP oficial descargado: SHA-256
`154efd2f9159a96c1c36688541256060361f60e5d6dc3932ba749f09e502f992`.
La herramienta de descarga se ejecutó y conservó procedencia en
Output/IEC_Schema/Source.json. Una descarga futura distinta exige revisar el
esquema y repetir pruebas; el script registra hashes, no fija el contenido remoto.

Se validaron contra el XSD oficial ejemplos sintéticos con FB, funciones,
estructuras, arrays y globales; y el FB_FiltroEMA del corpus CraneGuardLMI.
`FC_SensorOK` se rechazó por EN read_only: rechazo deliberado, no exportación
validada. Hay pruebas negativas de documentos inválidos y namespace desconocido.

La muestra actual generada para importación está en Output/XML_Muestra_Revision
y el FB real en Output/XML_FiltroEMA_Revision en esta máquina; Output no se versiona.
Reproducirlos desde Samples y Tests; las pruebas XSD no requieren esos outputs.

Pendientes que no deben presentarse como terminados: aceptación en Sysmac,
compilación, simulación, reexportación y comparación del recorrido completo;
soporte EN implícito; importación de layouts/estructuras propietarios; interfaz
de edición de cuerpos ST que sincronice JSON; exportación gráfica, tareas e I/O;
adaptador ORiN2 o automatización Windows.

## Prompt sugerido para iniciar la revisión

> Lee CONTEXT.md, README.md, Documentation/Exportador_XML.md y este documento.
> Revisa el estado y diff del repositorio sin sobrescribir cambios del usuario.
> Busca errores concretos en extracción, conservación del código y exportación
> IEC 61131-10. Ejecuta las pruebas que permita el entorno y distingue omitidas
> de superadas. Prioriza pérdidas silenciosas y falsas garantías. No cambies
> formatos Omron ni elimines EN/variables sin evidencia. No modifiques .smc2
> ni transfieras código al PLC. Entrega hallazgos con archivo, línea, impacto,
> caso reproducible y corrección propuesta; señala lo que requiere Sysmac real.

## Lecturas de apoyo

Exportador_XML.md contiene comandos, matriz de cobertura, procedimiento manual,
coste/licencia ORiN2 y fuentes oficiales. Integracion_Sysmac.md describe las vías
de integración y README documenta CLI/API. Estas notas no sustituyen una
revisión independiente ni la documentación de la versión instalada.
