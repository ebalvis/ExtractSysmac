# ExtraerSysmac 2.3

Extractor y herramienta de análisis de proyectos Omron Sysmac Studio `.smc2`.
Aplicaciones Windows en Delphi: GUI VCL y consola, con un motor compartido.
No necesita Sysmac Studio para leer exportaciones sin protección.

## Funcionalidades

- Resolución de POUs y secciones mediante el árbol OEM del proyecto.
- Variables conservadas por POU, ámbito y fichero de origen, sin mezclar homónimos.
- Extracción de Structured Text, incluyendo cuerpos breves y llamadas aisladas.
- Declaraciones con VAR_INPUT, VAR_OUTPUT, VAR_IN_OUT, VAR_EXTERNAL y retentiva individual.
- Recuperación del tipo de retorno de FUNCTION desde sus declaraciones.
- InlineST y pines FB mediante parsing JSON, con soporte de escapes y objetos concatenados.
- Estructuras DUT/STRUCT, mapa de E/S, interfaces compiladas y configuración del PLC.
- CPU NX/NJ, incluyendo IP de doble puerto NX5xx.
- Paquete JSON/ST con procedencia, métricas, referencias léxicas y dependencias ST identificadas.
- Informe de candidatos para revisión y utilidad de comparación entre exportaciones.
- GUI con selección de salidas, carpeta automática, drag & drop, progreso y log.

## Salidas

| Archivo | Contenido |
| --- | --- |
| `Variables_Sysmac.csv` | Declaraciones, tipo, dirección, ámbito, retentiva, inicialización, POU y GUID |
| `Codigo_Fuente_Completo.txt` | Documentación del código por POU, declaraciones y secciones InlineST |
| `Estructuras_Datos.txt` | DUT/STRUCT y offsets |
| `Mapa_IO_Hardware.txt` / `.csv` | Direcciones y clasificación de E/S |
| `Estructura_POUs.txt` | Inventario de POUs y sus variables |
| `Conexiones_FB.txt` | Pines FB conectados en Ladder/FBD |
| `Configuracion_PLC.txt` | CPU, red, tarea y metadatos |
| `Analisis/Proyecto.json` | Modelo estructurado, cuerpos originales, procedencia, referencias, llamadas y hallazgos |
| `Analisis/Informe_Analisis.md` | Cobertura, candidatos para revisión y enlaces a cuerpos ST |
| `Analisis/ST/<SHA256>/NNNN.st` | Cuerpos de sección ST/InlineST, con líneas referenciables |

CSV usa `;` y UTF-8. Se mantienen las primeras nueve columnas del CSV de
variables; POU y GUID se añaden al final. Los recuentos pueden crecer respecto a
2.2 porque las declaraciones homónimas de diferentes POUs se conservan.
El CSV de E/S también conserva sus primeras nueve columnas y añade POU, ámbito
y GUID. El recuento de E/S representa declaraciones con dirección, que pueden
compartir un punto físico.
Conexiones y configuración generan un archivo también cuando están vacías.

El JSON es determinista para el mismo `.smc2`. Su `input_sha256` identifica la
exportación, y `source_sections` vincula cada cuerpo a GUID, POU, sección y archivo
interno. Los estados ST anteriores se conservan por hash; seguir los archivos
referenciados por el JSON actual al analizar una nueva exportación.

## Compilar y verificar

Compilación sin dependencias externas en Delphi/RAD Studio, usando RTL y VCL.
Se ha verificado con Delphi 37.0. Versiones anteriores requieren comprobar su
compatibilidad con las unidades RTL utilizadas.

Abrir `Source/ProjectGroup1.groupproj` en el IDE, o desde PowerShell con `dcc32`
o `dcc64` disponible en PATH:

```powershell
./Tools/build.ps1 -Platform Win32 -RunTests -LocalFixtures
./Tools/build.ps1 -Platform Win64 -RunTests -LocalFixtures
```

El script compila ambos ejecutables en `Output/Build/<Platform>` con comprobación
de rangos y overflow, usando directamente los `.dpr`. No aplica personalizaciones
del `.dproj` del IDE. Las pruebas necesitan Python 3, sin paquetes externos.
`-LocalFixtures` añade todos los `.smc2` locales de `Tests/`; las demás pruebas
crean proyectos sintéticos en carpetas temporales.

## Uso

En la GUI: seleccionar o arrastrar el `.smc2`, elegir la carpeta y salidas, y
pulsar **Extraer proyecto**. **Crear carpeta automática** añade una subcarpeta
con el nombre del proyecto; cambiar esa casilla recalcula la carpeta propuesta.
La carpeta también se puede escribir manualmente.

```powershell
Output/Build/Win32/ExtraerSysmac.exe Tests/CraneGuardLMI.smc2 -o Output/CraneGuard -strict
```

| Opción | Efecto |
| --- | --- |
| `-o <carpeta>` | Destino; por defecto, la carpeta del `.smc2` |
| `-no-csv`, `-no-code`, `-no-dut` | Desactivar variables, código o estructuras |
| `-no-io`, `-no-pou`, `-no-fb`, `-no-plc` | Desactivar esas salidas |
| `-no-analysis` | Desactivar JSON, ST separados e informe |
| `-solo-csv`, `-solo-code`, `-solo-pou`, `-solo-analysis` | Seleccionar únicamente esa salida |
| `-strict` | Devolver código 2 si hay avisos de extracción |
| `-q` | Omitir log detallado; conservar resumen, errores y avisos finales |
| `-h`, `--help`, `/?` | Ayuda |

Las opciones se aplican de izquierda a derecha. Retornos: **0** extracción
terminada, **1** error, **2** extracción con avisos cuando se usa `-strict`.
Un diagnóstico de análisis, como revisar un WHILE, no es un aviso de extracción
y no produce código 2. Un fallo al escribir puede dejar salidas parciales:
comprobar el retorno antes de utilizarlas.

## Analizar y comparar

El informe señala secciones largas, abundancia de decisiones, bucles WHILE/REPEAT,
retornos desconocidos y variables locales sin referencia léxica ST. Estas últimas
solo se proponen en POUs con ST, sin Ladder/FBD y sin avisos de extracción.
Se excluyen comentarios, cadenas y nombres de miembros de estructuras del conteo.

Son candidatos de revisión, no errores confirmados. No se eliminan ni refactorizan
automáticamente variables o instrucciones. Los accesos externos de HMI, SCADA,
monitorización y llamadas indirectas requieren comprobación adicional.

```powershell
python Tools/sysmac_workflow.py compare Output/Anterior Output/Actual --output Output/Diferencias
python Tools/sysmac_workflow.py watch D:\ExportacionesSysmac --exe Output/Build/Win32/ExtraerSysmac.exe --output Output/Analizados
```

`compare` produce JSON y Markdown con cambios de código, variables, DUT, pines FB
y PLC. `watch` analiza `.smc2` estables y distintos; no pulsa Exportar ni controla
el PLC. Consultar [Integración con Sysmac Studio](Documentation/Integracion_Sysmac.md)
para importación oficial IEC 61131-10 XML, Git y opciones de automatización.

## Exportación experimental para Sysmac

`Tools/sysmac_xml.py` convierte el modelo de análisis en **IEC 61131-10 Ed.1 XML**
para POUs íntegramente ST. Es una herramienta Python separada de la GUI.
Incluye selección de POUs, tipos/STRUCT alcanzables, arrays, parámetros, retorno,
retentiva, globales opcionales y manifiesto de procedencia. Rechaza extracción
con avisos, Ladder/FBD, InlineST aislado y atributos que no pueda representar.

```powershell
python Tools/get_iec_schema.py Output/IEC_Schema
python Tools/sysmac_xml.py Samples/IEC61131-10/Proyecto.json --include-globals --output Output/XML_Prueba --xsd Output/IEC_Schema/IEC61131_10_Ed1_0.xsd
```

El XML se ha validado contra el esquema oficial, incluyendo un FB real del
corpus. **Importación, compilación y simulación en Sysmac pendientes.**
No reconstruye tareas, configuración de red ni mapa I/O; no es un proyecto completo.
Los cuerpos `.st` separados no se sincronizan automáticamente con el JSON.

Ver [guía completa del exportador](Documentation/Exportador_XML.md),
[muestra sintética](Samples/IEC61131-10/README.md) y
[entrega para revisión con Claude Code](Documentation/Revision_Claude_Code.md).

## API y arquitectura

- `Source/uSysmacExtractor.pas`: lectura, resolución, extracción y salidas TXT/CSV.
- `Source/uSysmacAnalysis.pas`: paquete estructurado y análisis léxico.
- `Source/uMainForm.pas` / `.dfm`: interfaz gráfica.
- `Source/ExtraerSysmac.dpr` / `ExtraerSysmacGUI.dpr`: entradas CLI y GUI.
- `Tools/`: compilación, comparación, vigilancia y exportación XML experimental.
- `Tests/test_*.py`: pruebas de comportamiento de los ejecutables y del flujo.

La API principal es `ExtraerDatosSysmac(Archivo, Carpeta, Opciones, Resultado,
LogCB, ProgCB)`. Inicializar opciones con `OpcionesTodas`. El resultado incluye
contadores, configuración, `Exito`, `MensajeError`, `Avisos`, `Parcial` y la lista
de archivos generados. El llamador debe liberar `Resultado.FicherosGenerados`
también tras un error, y antes de reutilizar el mismo resultado para otra llamada.
Los callbacks se ejecutan síncronamente en el hilo del llamador.

## Límites actuales

- El análisis es léxico: no compila IEC, prueba equivalencia ni calcula tiempos de ciclo.
- Ladder/FBD conserva JSON original y pines FB; no reconstruye toda la ejecución.
- Los ST exportados son cuerpos, no POUs importables. El TXT es documentación.
- DUT se centra en STRUCT; no se garantiza cobertura de todos los tipos propietarios.
- El formato XML antiguo de Sysmac no se lee: si salen 0 variables, no usar el resultado.
- Motion, cam, Safety, HMI y bibliotecas protegidas no tienen extracción completa.
- Proyectos con POUs homónimos de varios controladores/namespaces requieren revisión;
  los nombres repetidos detectados en OEM producen avisos.
- No modifica `.smc2`, importa cambios, compila en Sysmac ni transfiere al PLC.
- La GUI sigue usando extracción síncrona; evita cierre y cambios de archivo durante
  el proceso, pero no ofrece cancelación ni trabajo en segundo plano.

Ver [CHANGELOG.md](CHANGELOG.md). Licencia [MIT](LICENSE).
