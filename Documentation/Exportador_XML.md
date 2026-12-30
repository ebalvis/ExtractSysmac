# Exportador IEC 61131-10 y validación en Sysmac

Estado a 2026-10-04: exportador experimental 0.1 implementado en Python 3,
independiente del motor Delphi 2.3. Genera XML conforme al XSD oficial en los
casos probados. **No se ha probado la importación, compilación ni simulación en
Sysmac Studio.** No considerar el resultado un proyecto listo para producción.

## Objetivo y arquitectura

Flujo: `.smc2` → extractor Delphi → `Analisis/Proyecto.json` → revisión/modificación
del JSON → `Tools/sysmac_xml.py` → `Proyecto.xml` + `Manifest.json` → importación
manual en una copia del proyecto Sysmac. ORiN2 no interviene en este flujo.

Se mantiene el JSON como contrato entre extracción y exportación para poder
probar el exportador sin Delphi o el IDE. No se escribe en los archivos internos
de `.smc2`: el archivo propietario no es el formato de intercambio.

Los `.st` sueltos del analizador contienen cuerpos de sección. Editarlos NO
actualiza automáticamente el JSON: por ahora hay que cambiar el campo `code`
de la sección correspondiente en una copia de `Proyecto.json`. El exportador
usa ese campo, no `export_file` ni el hash anterior de la sección. El manifiesto
calcula hashes nuevos de los cuerpos emitidos y del JSON realmente utilizado.

## Formato correcto

Se utiliza IEC 61131-10 Edition 1, con:

- Namespace literal `www.iec.ch/public/TC65SC65BWG7TF10` (sin añadir `https://`).
- Raíz `Project`, atributo `schemaVersion="1.0"`.
- `FileHeader`, `ContentHeader`, `Types/GlobalNamespace`, `Instances`.
- POUs `Program`, `FunctionBlock`, `Function`; `ResultType` para funciones.
- Parámetros en `Parameters`, con `orderWithinParamSet`.
- Cuerpos en `MainBody/BodyContent xsi:type="ST"/ST`.
- Tipos polimórficos con `xsi:type`, usando el namespace por defecto.

No confundirlo con PLCopen TC6 v2.01: su raíz, nombres y namespace difieren.
No basta con cambiar el namespace de un XML TC6. Se descargó y utilizó el
XSD oficial IEC para verificar este diseño, no un esquema reconstruido.

`creationDateTime` se fija a `1970-01-01T00:00:00Z` para permitir resultados
reproducibles. Es un valor técnico del paquete, no la fecha original del proyecto.

## Uso

Desde la raíz del repositorio, con Python 3 y PowerShell/.NET en Windows:

```powershell
# Obtener el esquema oficial en carpeta nueva. Requiere Internet.
python Tools/get_iec_schema.py Output/IEC_Schema
$xsdPath = (Resolve-Path Output/IEC_Schema/IEC61131_10_Ed1_0.xsd).Path

# Muestra sintética: programa, FB, función, retentiva, array y global direccionada.
python Tools/sysmac_xml.py Samples/IEC61131-10/Proyecto.json --include-globals --output Output/XML_Prueba --xsd $xsdPath

# POU real que se ha exportado y validado contra XSD durante el desarrollo.
Output/Build/Win32/ExtraerSysmac.exe Tests/CraneGuardLMI.smc2 -o Output/CraneGuardXML -strict
python Tools/sysmac_xml.py Output/CraneGuardXML --pou FB_FiltroEMA --output Output/XML_FiltroEMA --xsd $xsdPath

# Si un tipo/FB existe ya en el proyecto destino: declararlo explícitamente.
python Tools/sysmac_xml.py Output/MiAnalisis --pou MiFB --external-type TON --output Output/XML_MiFB --xsd $xsdPath
```

Las carpetas de paquete deben ser nuevas: el exportador rechaza destinos
existentes para evitar que un fallo deje un XML anterior aparentando ser actual.
Retornos: 0 paquete generado, 1 error, 2 error de sintaxis CLI de argparse.
Sin `--xsd` solo se verifica que el XML esté bien formado y el manifiesto
deja `xsd_validated=false`. Para comprobarlo posteriormente:

```powershell
./Tools/validate_xml.ps1 -Xml Output/XML_Prueba/Proyecto.xml -Xsd $xsdPath
```

La validación externa posterior no actualiza el manifiesto. Para disponer de
evidencia conjunta, generar otro paquete con `--xsd`. El lector .NET prohíbe DTD
y resoluciones externas: no descarga esquemas ni entidades durante la validación.

## Cobertura y rechazo conservador

| Elemento | Comportamiento actual |
| --- | --- |
| PROGRAM / FUNCTION_BLOCK / FUNCTION | Solo cuerpos íntegramente ST |
| Varias secciones ST | Concatenadas por `order`, con salto de línea; orden único requerido |
| Ladder/FBD, InlineST, POU sin cuerpo | Rechazo; no se inventa la ejecución que los rodea |
| VAR_INPUT, VAR_OUTPUT, VAR_IN_OUT | Parámetros ordenados; atributos no representables se rechazan |
| VAR | `Vars` privadas en programa/FB; `TempVars` en funciones |
| VAR_EXTERNAL | Declaración externa sin inicializador, dirección ni retentiva |
| VAR_TEMP | Temporal; retentiva rechazada |
| RETURN | Tipo de función en `return_type`; no se emite como variable |
| Retain y read_only locales | Listas separadas; `read_only` se representa como `constant` |
| Globales | Omitidas por defecto; `--include-globals` en Configuration |
| Direcciones | `%[IQM][XBWDL]n[.n...]`; no convierte automáticamente formatos Omron |
| Tipos elementales | Nombre IEC; STRING[n]/WSTRING[n] con longitud numérica |
| ARRAY | Dimensiones y límites enteros explícitos; recursión para arrays anidados |
| STRUCT | Solo tipos alcanzables; layout/offset explícito rechazado |
| Dependencias de tipos/FB | Deben incluirse en selección o en `--external-type` |
| Inicializadores | SimpleValue; compuestos rechazados, sin parser IEC completo |
| Nombres | Identificadores ASCII simples; no se renombran símbolos |
| Avisos de extracción | Rechazo del paquete completo |
| Nombres duplicados | Rechazo, ignorando mayúsculas/minúsculas |
| Tasks, I/O map, redes, bibliotecas | No reconstruidos; conservar configuración del destino |
| Motion, Safety, HMI, enums, alias, métodos | Sin exportación completa implementada |

`EN` implícito de función marcado `read_only` se rechaza actualmente. Se ha
observado en `FC_SensorOK` del corpus real. No se elimina ni se convierte a
parámetro ordinario: hace falta contrastar su tratamiento con una muestra Omron.

Una selección parcial puede requerir funciones invocadas desde ST y globales
del proyecto destino. El exportador comprueba tipos declarados, pero NO resuelve
semánticamente llamadas ni referencias ST. Que el XSD pase no garantiza que
los símbolos existan ni que compile. Los tipos externos son una afirmación
explícita del usuario, no una comprobación de la instalación.

El mapeo `read_only` local a `constant`, VAR de función a temporal y las listas
individuales de parámetros requieren pruebas específicas en Sysmac. El XSD
solo confirma su representación estructural. No interpretar este subconjunto
como soporte de todas las variantes del estándar.

## Procedencia del paquete

`Manifest.json` incluye hashes SHA-256 del JSON leído, `.smc2` original indicado
por el analizador, XML emitido, cuerpos ST y XSD si se utilizó. Conserva nombres,
GUID, orden y archivo de origen de cada sección. Lista POUs y DUT omitidos,
globales omitidas, dependencias externas utilizadas y limitaciones.

El hash `.smc2` es procedencia declarada por el JSON; el exportador no vuelve a
abrir el `.smc2` ni acredita que el JSON no se haya editado. El hash del análisis
identifica exactamente la versión revisada utilizada para exportar.

Se escribe primero `Proyecto.pending.xml`, se valida, se escribe el manifiesto
y finalmente se publica `Proyecto.xml`. Si falla la validación queda un candidato
pendiente para diagnóstico; no hay XML final. No se prometen transacciones entre
archivos ante corte de energía. Exigir siempre ambos archivos y verificar hashes.
`sysmac_import_validated` permanece false: el exportador no tiene conexión al IDE.

## Prueba manual con tu instalación

1. Registrar versión/build de Sysmac, CPU/firmware, idioma y bibliotecas.
2. Localizar la opción de importación IEC 61131-10 XML. Omron la documenta
   desde versión 1.30. Si no aparece, verificar compatibilidad con el soporte.
3. Revisar las muestras instaladas. El manual W504 consultado menciona
   `C:\Program Files\OMRON\Sysmac Studio\Sample\IEC 61131-10 XML\Controller`;
   la ruta puede variar según versión y arquitectura. No se ha encontrado una
   instalación en las rutas habituales de este equipo.
4. Crear proyecto de prueba/copia compatible. Importar primero la muestra mínima
   sin conectar con PLC. Registrar opciones de importación y conflictos de nombres.
5. Guardar mensajes completos de importación y Build/Rebuild. Comprobar tablas:
   entradas/salidas/inout, retorno REAL, retentiva, constantes, tipos y direcciones.
6. Asignar Main a una tarea en el proyecto de prueba: el exportador no lo hace.
7. Simular escenarios de la muestra: Enable falso/verdadero y FC_Double con
   valores 0, negativos y positivos. Añadir entradas límite y reset/arranque para
   comprobar retentividad en el contexto que realmente permita el simulador.
8. Repetir con FB_FiltroEMA real: revisar parámetros y contrastar resultados con
   el original utilizando los mismos estímulos. Elegir tolerancias numéricas.
9. Exportar la copia validada como `.smc2`, extraerla y usar `compare`. Verificar
   especialmente declaraciones y código; el importador puede cambiar GUID,
   formato, agrupación de secciones o configuración sin que todo sea un error.
10. Registrar conclusión y evidencia. Compilar y comparar texto no demuestran
    equivalencia funcional, tiempos de ciclo o seguridad de la máquina.

Datos útiles de la prueba: versión, muestra utilizada y SHA, salida de importación,
log de compilación, tabla antes/después de declaraciones, escenarios/resultados,
`.smc2` reexportado y lista de discrepancias. Evitar adjuntar contraseñas o credenciales.

## ORiN2: coste y papel posible

El manual ORiN2 SDK 2.1.58 lista una edición Free limitada cuyo inventario no
incluye Sysmac Studio Provider. Este figura en Runtime, Runtime + Utilities y
Provider Development. Para Sysmac hay que presupuestar licencia; existe evaluación
temporal y no se ha confirmado un precio público. El manual contiene duraciones
de evaluación distintas en sus apartados; confirmar condiciones con distribuidor.

Proveedor registrado: `CaoProv.OMRON.Sysmac.Studio`, `CaoProvSysStd.dll`, dependencia
`NexSock.dll`. La ficha pública de 2014 no demuestra edición de POUs, compilación
ni exportación del IDE. Pedir guía `SysmacStudio_ProvGuide_ja.pdf` y matriz actual
de compatibilidad antes de desarrollar un adaptador Delphi COM.

Prueba recomendada si se obtiene licencia: conexión al simulador, variables
expuestas y comandos documentados; después, estímulos/resultados para comparar
original y refactorizado. Inicializar/liberar COM en el hilo correspondiente,
verificar bitness, límites de sesión y tratamiento de HRESULT. No inventar nombres
de métodos a partir de ejemplos de proveedores de robots. No hay adaptador ORiN
implementado ni llamada al proveedor probada en este repositorio.

## Esquema y licencias

El XSD se obtiene desde PLCopen mediante `get_iec_schema.py`, que descarga solo
el archivo conocido del ZIP, sin extraer rutas arbitrarias. Guarda URL y hashes.
Se mantiene bajo Output y no se redistribuye dentro del código MIT del proyecto.
PLCopen indica condiciones IEC Code Components: revisar licencias antes de
redistribuir esquemas o componentes oficiales. No asumir que la licencia MIT
del extractor se extiende a archivos de IEC, Omron o DENSO.

## Fuentes oficiales

- [Omron: funciones y versión de importación IEC XML](https://www.ia.omron.com/products/family/3077/specification.html).
- [Omron W504: manual Sysmac Studio](https://edata.omron.com.au/eData/NJ/W504-E1-35.pdf).
- [PLCopen: componentes IEC 61131-10 y condiciones](https://www.plcopen.org/standards/xml-echange/code-components/).
- [PLCopen: historia y diferencias respecto a TC6](https://www.plcopen.org/standards/xml-echange/).
- [IEC Code Components](https://www.iec.ch/CCv1).
- [ORiN2 SDK User's Guide](https://www.orin.jp/en/orin_enAdmin/wp-content/uploads/2024/03/ORiN2SDK_UsersGuide_en.pdf).
- [Producto ORiN2 SDK](https://www.denso-wave.com/en/robot/product/software/orin2.html).

Fecha de consulta: 2026-10-04. Las pruebas XSD son evidencia local; la compatibilidad
con Sysmac queda pendiente de la prueba manual anterior.
