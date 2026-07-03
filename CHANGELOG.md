# Changelog

Todas las novedades destacables de ExtraerSysmac.
El formato sigue [Keep a Changelog](https://keepachangelog.com/es-ES/).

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
