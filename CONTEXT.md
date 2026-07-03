# CONTEXT.md — ExtraerSysmac
Última actualización: 2026-07-04

## Stack
- Delphi (VCL, System.Zip, RegularExpressions, Generics) — RAD Studio
- Dos ejecutables desde `Source/ProjectGroup1.groupproj`:
  - `ExtraerSysmac.dpr` → CLI (motor por línea de comandos)
  - `ExtraerSysmacGUI.dpr` → GUI VCL (`uMainForm`)
- Lógica núcleo compartida: `uSysmacExtractor.pas`

## Qué hace
Extrae info de proyectos Sysmac Studio (`.smc2` = ZIP) de PLCs Omron NX/NJ y
genera TXT/CSV: Variables (CSV), Código fuente, Estructuras de datos (DUTs),
Mapa I/O hardware (TXT+CSV), Estructura de POUs, Conexiones de FB, Config PLC.
Salidas seleccionables por checkbox en la GUI (`TOpcionesExtraccion`).

## Decisiones tomadas
- Motor y GUI separados compartiendo `uSysmacExtractor.pas`: reutilización CLI/GUI.
- `.smc2` se tratan como ZIP y se parsean sus XML internos.

## Estado actual
- ✅ v2.1 funcional (último commit `df73a88`), rama `main`, 3 commits
- ✅ Batería de casos de prueba en `Tests/` (Seguridad Grua varias versiones,
     Embotellado, Refinería NJ501 V6, CraneGuard, TRAVEL_2025)
- ✅ `.gitignore` limpio: ignora `/Output/` y los 8 ficheros de salida del extractor
     (Variables_Sysmac.csv, Codigo_Fuente_Completo.txt, etc.) en todo el repo
- ✅ Salidas regeneradas desindexadas (`git rm --cached Tests/Seguridad Grua/`)
- ✅ `Documentation/referencias.url` ahora trackeado
- ✅ Borrado duplicado basura `ExtraerSysmac__256.png`
- ⚠️ `.exe`/`.dcu` YA estaban ignorados; solo `.res` se trackea (deliberado en Delphi)
- 🔧 Cambios en el índice sin commitear (a la espera de decisión)
- ⏳ Los `.smc2` de prueba (fixtures) siguen sin trackear — decidir si versionarlos

## Archivos clave
| Archivo | Propósito |
|---------|-----------|
| `Source/uSysmacExtractor.pas` | Motor de parsing (~61 KB), toda la lógica |
| `Source/uMainForm.pas` / `.dfm` | GUI VCL, opciones y log |
| `Source/ExtraerSysmac.dpr` | Entrada CLI |
| `Source/ExtraerSysmacGUI.dpr` | Entrada GUI |
| `Source/ProjectGroup1.groupproj` | Grupo de proyectos (ambos exe) |
| `README.md` | Doc completa del proyecto |

## Bugs resueltos
- **IP PLC vacía en NX5xx** (`uSysmacExtractor.pas`, func. ConfigPLC): el regex
  buscaba el literal `IPAddressSettingIPAddress`, pero el NX5xx usa doble puerto
  `...SettingPort1IPAddress` / `Port2IPAddress`. Fix: regex
  `IPAddressSetting(?:Port(\d+))?IPAddress>...` que captura ambos puertos y el
  formato antiguo (NJ/NX1). Ahora sale `192.168.250.82 (Port1) / 192.168.100.82 (Port2)`.
- **Conexiones FB = 0 (falso negativo)** (`ExtraerLadderJSON`): el regex antiguo
  `"__type":"FB"[^}]*?"Name"...` no cruzaba el array `"In"` (lleno de `}`).
  Fix: reescrito con **System.JSON** — nueva func. `SepararObjetosJSON` (separa los
  N objetos JSON concatenados del .xml respetando strings), `JSONStr` y
  `AgregarPinesFB`. La parte InlineST se mantiene por regex (ya funcionaba).
  Resultado en Embotellado: 0 → **3573 conexiones**, `Conexiones_FB.txt` generado.
- Validado recompilando (RAD 37.0, Release/Win32) y re-ejecutando sobre
  Embotellado_02_06_26.smc2. Ambos exes (CLI+GUI) reconstruidos.

## Mis preferencias (aprendidas)
- Responder en español, directo y técnico.
- Las salidas TXT/CSV de esta herramienta son fuente canónica para el proyecto
  AAEmbotellado→OmniGate (Sysmac NX502 → gateway MQTT/HA).
- Dirección Omron NX: `%D` en words, pero `Ch=` de UDT en bytes (ver memoria).

## Próximos pasos
1. Decidir limpieza de `.gitignore` (Output/, Documentation/, Tests/ regenerados, binarios).
2. Confirmar y borrar `ExtraerSysmac__256.png` si es duplicado.
3. Continuar integración con OmniGate según necesidad.
