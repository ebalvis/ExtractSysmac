# Changelog

Todas las novedades destacables de ExtraerSysmac.
El formato sigue [Keep a Changelog](https://keepachangelog.com/es-ES/).

## [2.3] — 2026-12-30

### Añadido

- Exportador experimental Python IEC 61131-10 Ed.1 para POUs íntegramente ST,
  declaraciones, arrays, STRUCT alcanzables y globales opcionales. Selección
  explícita, rechazos conservadores y manifiesto con hashes/procedencia.
- Validación XSD local .NET sin DTD/resolución externa; descarga opcional del
  esquema oficial, muestra sintética, pruebas XML y documentación de revisión
  para Claude Code. Validado con XSD; importación real en Sysmac pendiente.

- Paquete de análisis determinista JSON/ST/Markdown con procedencia, hash de
  entrada, declaraciones por ámbito, JSON Ladder original, métricas, referencias
  léxicas y llamadas ST a POUs del proyecto.
- Candidatos de revisión: bucles, secciones largas, muchas decisiones, retornos
  desconocidos y locales sin referencia ST cuando la cobertura lo permite.
- Comparación de exportaciones y vigilancia de archivos `.smc2` con Python 3.
- Modo CLI `-strict` (retorno 2 ante avisos), `-solo-analysis` y `-no-analysis`.
- Script de compilación Win32/Win64 y pruebas de regresión con proyectos sintéticos
  y corpus local opcional. Guía de integración con Sysmac Studio.

### Corregido

- Deduplicación que mezclaba homónimos entre POUs y conservaba índices inválidos.
- Duplicados compatibles combinan campos complementarios; tipos, direcciones,
  inicializaciones o atributos incompatibles generan avisos de extracción.
- Pérdida de código ST breve, llamadas aisladas y ST sin correspondencia OEM.
- Orden de cuerpos ST: se respeta el árbol OEM, no el orden de un diccionario.
- Resolución OEM con contexto jerárquico; se conservan POUs sin variables.
- VAR_IN_OUT y ámbitos individuales cuando Sysmac agrupa entradas y salidas.
- Tipo de retorno FUNCTION: se obtiene de RETURN, sin asumir BOOL.
- Declaraciones retentivas: se separan de las no retentivas.
- InlineST con comillas, Unicode y escapes: lectura mediante JSON real.
- Marca BOM UTF-8 en archivos internos: se elimina antes de clasificar Ladder/FBD.
- Entidades XML decodificadas una sola vez, incluyendo numéricas Unicode y CDATA.
- Casilla de carpeta automática conectada a la selección de salidas; carpeta
  manual, rutas drag & drop y recuperación de controles tras fallos.
- Normalización de rutas de salida relativas y separadores `/` en Windows.
- Avisos accesibles en el resultado y modo silencioso; ZIP sin datos reconocibles
  rechazado. Archivos opcionales vacíos se regeneran para evitar salidas antiguas.

### Compatibilidad

- CSV de variables conserva las primeras nueve columnas y añade POU/GUID.
  Los contadores ahora reflejan declaraciones por ámbito, no nombres únicos.
- CSV de E/S conserva las primeras nueve columnas y añade POU/ámbito/GUID para
  identificar alias y homónimos; sus contadores no representan puntos únicos.
- Los `.st` exportados son cuerpos de sección para revisión, no POUs importables.
- Interfaz y documentación actualizadas a 2.3. No se alteran los `.smc2` de entrada.

### Limitaciones conocidas

- Proyectos con el formato XML antiguo de Sysmac (visto en CPU NJ101 y similares):
  no se extraen variables ni secciones Ladder, y no se genera aviso. Si el resumen
  muestra 0 variables, el resultado no es válido.
- Con varias tareas, `Configuracion_PLC.txt` puede mezclar sus periodos y programas.
- El atributo `Const` y otros atributos de red de las variables no se conservan.
- Las E/S EtherCAT (`ECAT://`) no aparecen en el mapa de hardware.
- Los ficheros de Safety pueden producir un aviso de lectura.
- Una ruta de salida muy larga puede hacer fallar el paquete de análisis.

`Tests/test_revision_hallazgos.py` recoge parte de estos defectos como fallos esperados.

## [2.2] — 2026-07-04

Soporte para las CPU **Omron NX5xx** (probado en NX502-1300 v1.66). Los proyectos
de esta serie usan un formato interno distinto que dejaba fuera dos bloques de
información importantes; ahora se extraen correctamente.

### Corregido

- **Dirección IP del PLC en CPU de doble puerto.** En los NX5xx la IP salía en
  blanco en `Configuracion_PLC.txt` (la máscara y la puerta de enlace sí
  aparecían). Ahora se detectan ambos puertos y se muestran los dos, p. ej.
  `192.168.250.82 (Port1) / 192.168.100.82 (Port2)`. Se mantiene la compatibilidad
  con los modelos anteriores (NJ, NX1P).

- **Conexiones de bloques funcionales (Ladder/FBD).** En proyectos con el formato
  reciente de Sysmac, `Conexiones_FB.txt` no se generaba y se informaba de
  **0 conexiones**, perdiéndose toda la lógica de llamadas a FB (válvulas, bombeo,
  variadores, etc.) y sus pines conectados a variables. Ahora se extraen
  correctamente: en un proyecto de embotellado de ejemplo se pasó de **0 a 3573
  conexiones**, cada una con su bloque, instancia, sección de origen, pin y variable.

### Interno

- El análisis de la lógica FBD se ha reescrito con un analizador JSON robusto
  (`System.JSON`) en lugar de expresiones regulares, más fiable ante variaciones
  del formato.

## [2.1]

- Versión base: extracción de variables, código fuente (ST), estructuras de datos
  (DUT/STRUCT), mapa de E/S de hardware, estructura de POUs y configuración del PLC
  desde archivos `.smc2` de Sysmac Studio, en modo GUI y línea de comandos.
