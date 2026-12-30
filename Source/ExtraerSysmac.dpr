program ExtraerSysmac;

{$APPTYPE CONSOLE}

{$R *.res}

uses
  SysUtils,
  StrUtils,
  Classes,
  System.Diagnostics,
  uSysmacExtractor in 'uSysmacExtractor.pas',
  uSysmacAnalysis in 'uSysmacAnalysis.pas';

// ===========================================================================
// AYUDA
// ===========================================================================

procedure MostrarAyuda;
begin
  Writeln('Uso: ExtraerSysmac <archivo.smc2> [opciones]');
  Writeln;
  Writeln('Opciones:');
  Writeln('  -o <carpeta>    Carpeta de salida (defecto: misma del .smc2)');
  Writeln('  -no-csv         No generar Variables_Sysmac.csv');
  Writeln('  -no-code        No generar Codigo_Fuente_Completo.txt');
  Writeln('  -no-dut         No generar Estructuras_Datos.txt');
  Writeln('  -no-io          No generar Mapa_IO_Hardware.txt/csv');
  Writeln('  -no-pou         No generar Estructura_POUs.txt');
  Writeln('  -no-fb          No generar Conexiones_FB.txt');
  Writeln('  -no-plc         No generar Configuracion_PLC.txt');
  Writeln('  -no-analysis    No generar paquete JSON/ST/informe de analisis');
  Writeln('  -solo-csv       Generar solo Variables_Sysmac.csv');
  Writeln('  -solo-code      Generar solo Codigo_Fuente_Completo.txt');
  Writeln('  -solo-pou       Generar solo Estructura_POUs.txt');
  Writeln('  -solo-analysis  Generar solo paquete de analisis');
  Writeln('  -strict         Codigo 2 si hay avisos de extraccion parcial');
  Writeln('  -q              Modo silencioso (solo errores y resumen)');
  Writeln('  -h, --help      Mostrar esta ayuda');
  Writeln;
  Writeln('Ficheros generados (por defecto todos):');
  Writeln('  Variables_Sysmac.csv       Variables con scope, retentiva, valor inicial');
  Writeln('  Codigo_Fuente_Completo.txt Codigo ST con declaraciones IEC 61131-3');
  Writeln('  Estructuras_Datos.txt      Estructuras DUT/STRUCT');
  Writeln('  Mapa_IO_Hardware.txt       Mapa de E/S fisicas (texto)');
  Writeln('  Mapa_IO_Hardware.csv       Mapa de E/S fisicas (CSV)');
  Writeln('  Estructura_POUs.txt        Arbol de POUs con variables locales');
  Writeln('  Conexiones_FB.txt          Conexiones de FBs en Ladder');
  Writeln('  Configuracion_PLC.txt      Hardware, red y tarea');
  Writeln;
  Writeln('Ejemplos:');
  Writeln('  ExtraerSysmac MiProyecto.smc2');
  Writeln('  ExtraerSysmac MiProyecto.smc2 -o C:\Salida');
  Writeln('  ExtraerSysmac MiProyecto.smc2 -no-io -no-fb');
  Writeln('  ExtraerSysmac MiProyecto.smc2 -solo-csv');
  Writeln('  ExtraerSysmac MiProyecto.smc2 -solo-code -o D:\Docs');
end;

// ===========================================================================
// APLICAR MODO "SOLO": desactiva todo excepto el indicado
// ===========================================================================

procedure AplicarModoSolo(var Opciones: TOpcionesExtraccion; const Modo: string);
begin
  Opciones.GenVariablesCSV     := False;
  Opciones.GenCodigoFuente     := False;
  Opciones.GenEstructurasDatos := False;
  Opciones.GenMapaIO_TXT       := False;
  Opciones.GenMapaIO_CSV       := False;
  Opciones.GenEstructuraPOUs   := False;
  Opciones.GenConexionesFB     := False;
  Opciones.GenConfigPLC        := False;
  Opciones.GenAnalisis         := False;

  if SameText(Modo, 'csv')  then Opciones.GenVariablesCSV   := True
  else if SameText(Modo, 'code') then Opciones.GenCodigoFuente := True
  else if SameText(Modo, 'pou')  then Opciones.GenEstructuraPOUs := True
  else if SameText(Modo, 'analysis') then Opciones.GenAnalisis := True;
end;

// ===========================================================================
// MAIN
// ===========================================================================

var
  ArchivoEntrada, CarpetaSalida, Param: string;
  Opciones: TOpcionesExtraccion;
  Resultado: TResultadoExtraccion;
  Cronometro: TStopwatch;
  I: Integer;
  ModoSilencioso, ModoEstricto: Boolean;
begin
  try
    Writeln;
    Writeln('  ExtraerSysmac v2.3');
    Writeln('  Extractor de proyectos Sysmac Studio (.smc2)');
    Writeln('  Resolucion OEM determinista + Interfaces compiladas');
    Writeln('  ' + StringOfChar('=', 55));
    Writeln;

    // --- Sin parametros: mostrar ayuda ---
    if ParamCount < 1 then
    begin
      MostrarAyuda;
      Exit;
    end;

    // --- Parsear parametros ---
    ArchivoEntrada := '';
    CarpetaSalida := '';
    Opciones := OpcionesTodas;
    ModoSilencioso := False;
    ModoEstricto := False;

    I := 1;
    while I <= ParamCount do
    begin
      Param := ParamStr(I);

      if SameText(Param, '-h') or SameText(Param, '--help') or
         SameText(Param, '/?') then
      begin
        MostrarAyuda;
        Exit;
      end
      else if SameText(Param, '-o') then
      begin
        Inc(I);
        if I <= ParamCount then
          CarpetaSalida := IncludeTrailingPathDelimiter(ParamStr(I))
        else
        begin
          Writeln('ERROR: -o requiere una carpeta de destino');
          ExitCode := 1;
          Exit;
        end;
      end
      else if SameText(Param, '-no-csv')  then Opciones.GenVariablesCSV     := False
      else if SameText(Param, '-no-code') then Opciones.GenCodigoFuente     := False
      else if SameText(Param, '-no-dut')  then Opciones.GenEstructurasDatos := False
      else if SameText(Param, '-no-io')   then
      begin
        Opciones.GenMapaIO_TXT := False;
        Opciones.GenMapaIO_CSV := False;
      end
      else if SameText(Param, '-no-pou')  then Opciones.GenEstructuraPOUs := False
      else if SameText(Param, '-no-fb')   then Opciones.GenConexionesFB   := False
      else if SameText(Param, '-no-plc')  then Opciones.GenConfigPLC      := False
      else if SameText(Param, '-no-analysis') then Opciones.GenAnalisis := False
      else if SameText(Param, '-solo-csv')  then AplicarModoSolo(Opciones, 'csv')
      else if SameText(Param, '-solo-code') then AplicarModoSolo(Opciones, 'code')
      else if SameText(Param, '-solo-pou')  then AplicarModoSolo(Opciones, 'pou')
      else if SameText(Param, '-solo-analysis') then AplicarModoSolo(Opciones, 'analysis')
      else if SameText(Param, '-strict') then ModoEstricto := True
      else if SameText(Param, '-q') then ModoSilencioso := True
      else if (Param <> '') and (Param[1] <> '-') and (ArchivoEntrada = '') then
        ArchivoEntrada := Param
      else
      begin
        Writeln('ERROR: Parametro desconocido: ', Param);
        Writeln('Use ExtraerSysmac -h para ver la ayuda.');
        ExitCode := 1;
        Exit;
      end;

      Inc(I);
    end;

    // --- Validaciones ---
    if ArchivoEntrada = '' then
    begin
      Writeln('ERROR: No se especifico archivo .smc2');
      Writeln('Use ExtraerSysmac -h para ver la ayuda.');
      ExitCode := 1;
      Exit;
    end;

    if not FileExists(ArchivoEntrada) then
    begin
      Writeln('ERROR: No se encuentra el archivo: ', ArchivoEntrada);
      ExitCode := 1;
      Exit;
    end;

    if CarpetaSalida = '' then
    begin
      CarpetaSalida := ExtractFilePath(ExpandFileName(ArchivoEntrada));
      if CarpetaSalida = '' then
        CarpetaSalida := IncludeTrailingPathDelimiter(GetCurrentDir);
    end;

    if not ModoSilencioso then
    begin
      Writeln('  Archivo:  ', ExtractFileName(ArchivoEntrada));
      Writeln('  Ruta:     ', ExtractFilePath(ExpandFileName(ArchivoEntrada)));
      Writeln('  Salida:   ', CarpetaSalida);
      Writeln;
    end;

    // --- Ejecutar extraccion ---
    Cronometro := TStopwatch.StartNew;

    ExtraerDatosSysmac(
      ArchivoEntrada,
      CarpetaSalida,
      Opciones,
      Resultado,
      procedure(const Msg: string)
      begin
        if not ModoSilencioso then
          Writeln(Msg);
      end,
      nil  // Sin callback de progreso en consola
    );

    Cronometro.Stop;

    // --- Mostrar resultado ---
    Writeln;
    if Resultado.Exito then
    begin
      Writeln(StringOfChar('=', 60));
      Writeln('  EXTRACCION COMPLETADA');
      Writeln(StringOfChar('=', 60));
      Writeln;
      Writeln(Format('  Variables:      %d', [Resultado.NumVariables]));
      Writeln(Format('  POUs:           %d', [Resultado.NumPOUs]));
      Writeln(Format('  DUTs:           %d', [Resultado.NumDUTs]));
      Writeln(Format('  Puntos E/S:     %d', [Resultado.NumIO]));
      Writeln(Format('  Conexiones FB:  %d', [Resultado.NumConexiones]));
      Writeln(Format('  Interfaces:     %d', [Resultado.NumInterfaces]));
      Writeln(Format('  Avisos:         %d', [Length(Resultado.Avisos)]));
      if Resultado.Parcial then
      begin
        Writeln('  ATENCION: extraccion con avisos; revisar la cobertura.');
        for I := 0 to Length(Resultado.Avisos) - 1 do Writeln('    ', Resultado.Avisos[I]);
        if ModoEstricto then ExitCode := 2;
      end;
      if Resultado.Config.Modelo <> '' then
        Writeln(Format('  PLC:            %s %s',
          [Resultado.Config.Modelo, Resultado.Config.Version]));
      Writeln;
      Writeln(Format('  Ficheros generados: %d', [Resultado.FicherosGenerados.Count]));
      for I := 0 to Resultado.FicherosGenerados.Count - 1 do
        Writeln('    ', ExtractFileName(Resultado.FicherosGenerados[I]));
      Writeln;
      Writeln(Format('  Tiempo: %.2f segundos', [Cronometro.Elapsed.TotalSeconds]));
      Writeln;
    end
    else
    begin
      Writeln('ERROR: ', Resultado.MensajeError);
      ExitCode := 1;
    end;

    // --- Liberar resultado ---
    if Assigned(Resultado.FicherosGenerados) then
      Resultado.FicherosGenerados.Free;

  except
    on E: Exception do
    begin
      Writeln;
      Writeln('ERROR FATAL: ', E.ClassName, ': ', E.Message);
      ExitCode := 1;
    end;
  end;
end.
