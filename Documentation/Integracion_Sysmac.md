# Integración con Sysmac Studio

La interacción es posible mediante archivos e importadores oficiales. No se ha
identificado en las fuentes oficiales consultadas una API pública general o una
CLI documentada que permita abrir, editar, compilar y simular arbitrariamente
proyectos Sysmac Studio. Esto no prueba que Omron no disponga de opciones bajo
acuerdo o de herramientas específicas: conviene consultarlo para la versión y
licencia instaladas.

## Flujo implementado: exportar, analizar y comparar

1. Exportar el proyecto como `.smc2` desde Sysmac Studio.
2. Extraerlo con la GUI o con `ExtraerSysmac.exe Proyecto.smc2 -o Carpeta -strict`.
3. Revisar `Analisis/Informe_Analisis.md`, `Proyecto.json` y los ST referenciados.
4. Preparar cambios por POU, indicando variables afectadas y pruebas necesarias.
5. Aplicarlos en una copia del proyecto en Sysmac Studio.
6. Compilar y simular los casos relevantes; exportar de nuevo.
7. Comparar ambos paquetes para revisar el alcance real del cambio.

El extractor nunca modifica el `.smc2`. Los `.st` generados contienen cuerpos de
sección, no proyectos ni POUs completos directamente importables. El TXT completo
es documentación, no un fichero que se deba pegar íntegramente al editor.

```powershell
python Tools/sysmac_workflow.py compare SalidaAnterior SalidaActual --output Output/Comparacion
```

Se comparan cuerpos ST/InlineST, JSON Ladder/FBD, declaraciones (incluyendo
retentivas y direcciones), miembros de DUT, pines FB y configuración del PLC.
GUIDs y hashes de procedencia distintos no se interpretan por sí solos como
cambios de código. Renombrar una sección o POU aparece como baja y alta.

## Analizar automáticamente nuevas exportaciones

```powershell
python Tools/sysmac_workflow.py watch D:\ExportacionesSysmac `
  --exe Output\Build\Win32\ExtraerSysmac.exe `
  --output Output\Proyectos
```

La utilidad vigila únicamente los `.smc2` del primer nivel de esa carpeta,
espera a que tamaño y fecha permanezcan estables y calcula SHA-256. Analiza
solamente exportaciones distintas, evita repetirlas tras reiniciar y reintenta
fallos. `--once` analiza el contenido actual y termina. Ctrl+C detiene la vigilancia.

Esto automatiza el análisis después de la exportación; no automatiza el botón
Exportar de Sysmac Studio. No instala servicios ni tareas programadas. Los
estados ST anteriores se conservan por hash de entrada, y `Proyecto.json` indica
qué archivos pertenecen a la extracción actual.

## Importación oficial IEC 61131-10 XML

Omron documenta importación de programas, funciones, FB, variables globales y
tipos en formato IEC 61131-10 XML desde Sysmac Studio 1.30. También documenta
importación de ST creado por Simulink PLC Coder; eso no implica que cualquier
archivo `.st` arbitrario pueda importarse como un proyecto.

Existe ahora un exportador experimental separado (`Tools/sysmac_xml.py`) y una
muestra sintética. Se ha validado contra el XSD oficial IEC 61131-10 Ed.1;
no se ha validado con el importador real. Ver [guía completa](Exportador_XML.md)
y [entrega de revisión](Revision_Claude_Code.md).

Para validar y ampliar el exportador de refactorizaciones:

1. Confirmar en la instalación real la disponibilidad del importador, las
   condiciones de licencia y el manual correspondiente.
2. Crear una muestra mínima con un PROGRAM, un FB, una FUNCTION con retorno REAL,
   un DUT, VAR_IN_OUT y variables retentivas. Obtener un XML aceptado por el
   importador, mediante un ejemplo oficial o una herramienta compatible.
3. Añadir un generador separado que transforme el modelo del extractor al
   esquema y las convenciones que acepte esa versión. Preservar nombres,
   namespaces, orden de secciones, direcciones, retornos y atributos.
4. Empezar con POUs exclusivamente ST; marcar como no convertibles las secciones
   Ladder/FBD, Motion, Safety y otros elementos sin representación completa.
5. Importar en un proyecto de prueba, compilar, simular y volver a extraer para
   comparar. Mantener esas muestras como pruebas de integración del exportador.

El exportador está implementado para un subconjunto ST conservador. Falta
validar una muestra aceptada por la instalación real. Generar XML conforme al
XSD no demuestra que Sysmac lo importe ni que preserve el comportamiento.

## Control de versiones Git

La opción Team Development documentada por Omron integra Git y permite trabajar
por POU, comparar revisiones y combinar cambios. Puede proporcionar una vía más
cómoda de revisión y trazabilidad si la licencia y CPU lo permiten. No implica
que editar externamente cualquier archivo interno del repositorio sea una API
soportada de Sysmac.

Es posible versionar los paquetes de análisis junto con los proyectos para
revisar cambios en Git. El `Proyecto.json` es determinista para una misma
exportación; las salidas TXT antiguas conservan su fecha de generación.

## Automatización de la interfaz de Windows

Como alternativa de ingeniería, una aplicación externa podría usar Windows UI
Automation o Power Automate Desktop para exportar, importar y recoger resultados
de compilación. Sería un adaptador específico de versión/idioma: tendría que
identificar controles accesibles, gestionar diálogos y esperar resultados reales.
Requiere escritorio y sesión interactiva; es menos estable que un importador de
archivos. No está implementado ni validado en este proyecto.

Para empezar, limitar ese adaptador a exportar una copia y leer el resultado de
compilación. Mantener separadas las acciones sobre un proyecto de prueba y las
transferencias al PLC. La herramienta actual no compila IEC ni descarga código.

## Comunicación mediante ORiN2 SDK

Para Sysmac, el manual ORiN2 SDK lista el proveedor en Runtime y superiores;
la edición Free limitada no lo incluye. Hay evaluación temporal y no se ha
confirmado precio público. Ver [manual oficial](https://www.orin.jp/en/orin_enAdmin/wp-content/uploads/2024/03/ORiN2SDK_UsersGuide_en.pdf).
ORiN2 no es necesario para el flujo de extracción y exportación por archivos.

El consorcio ORiN y DENSO WAVE listan un **Sysmac Studio Provider** incluido en
ORiN2 SDK. Su ficha de registro identifica `CaoProv.OMRON.Sysmac.Studio`, la DLL
`CaoProvSysStd.dll` y la dependencia `NexSock.dll`. La ficha es de 2014: confirma
la existencia del proveedor, pero no su compatibilidad con la instalación actual.

Esta vía debe evaluarse para interacción y pruebas. La ficha pública no acredita
que permita modificar código fuente, importar POUs, compilar o manejar todo el
simulador. No se debe tratar como una API general de edición del IDE.

Para incorporarla al proyecto:

1. Obtener ORiN2 SDK y su guía específica `SysmacStudio_ProvGuide_ja.pdf` a través
   del distribuidor/soporte, y comprobar licencia, versión y arquitectura de
   Sysmac Studio y del proveedor.
2. Probar las operaciones documentadas del proveedor en un proyecto de simulación:
   conexión, variables accesibles y comandos permitidos. Registrar capacidades
   reales antes de ofrecerlas en la GUI.
3. Crear un adaptador Delphi separado del extractor, mediante la interfaz COM
   de CAO que documente el SDK. Inicializar COM en su hilo y usar una aplicación
   auxiliar de 32 bits si el proveedor instalado lo exige.
4. Si la guía admite leer/escribir variables de simulación, construir escenarios
   con valores iniciales, estímulos y resultados esperados. Guardar esas trazas
   junto al paquete de análisis para comparar el proyecto original y el refactorizado.
5. Mantener la incorporación del código refactorizado mediante el importador
   oficial o el editor, salvo que la guía del proveedor documente otra operación.

Es un diseño de integración, no una conexión implementada. No se ha instalado
ORiN2 ni realizado una llamada a Sysmac Studio durante este trabajo.

## Fuentes oficiales consultadas

- [Especificaciones Sysmac Studio: archivos, importación IEC XML, simulación y Team Development](https://www.ia.omron.com/products/family/3077/specification.html).
- [Manual W589 de control de versiones de proyectos](https://files.omron.eu/downloads/latest/manual/en/w589_project_version_control_function_operation_manual_en.pdf?v=1).
- [Importación y exportación en Sysmac Studio, base de conocimiento Omron](https://automation-knowledge-base.omron.eu/support/solutions/articles/103000352660-importing-and-exporting-with-sysmac-studio).
- [Proveedores registrados en ORiN2](https://www.orin.jp/en/concept/provider/list/).
- [Ficha del proveedor Sysmac Studio, ProgID y dependencias](https://www.orin.jp/en/orin_enAdmin/wp-content/uploads/2021/10/ProviderRegistration_ja_CaoProvOMRON_SysmacStudio.pdf).
- [ORiN2 SDK, producto de DENSO WAVE](https://www.denso-wave.com/en/robot/product/software/orin2.html).

Consulta: 4 de octubre de 2026. Las funciones disponibles deben verificarse en la
versión y licencia concretas antes de construir un adaptador bidireccional.
