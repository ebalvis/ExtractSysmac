unit uSysmacAnalysis;

interface

uses System.SysUtils, System.Classes, System.Generics.Collections, uSysmacExtractor;

procedure GenerarPaqueteAnalisis(const Entrada, Salida: string;
  Variables: TList<TVarSysmac>; POUs: TList<TPOUInfo>; Fuentes: TList<TSeccionFuente>;
  Conexiones: TList<TFBConexion>; DUTs: TDictionary<string, TDUTInfo>;
  const Config: TPLCConfig; const Avisos: TArray<string>; Ficheros: TStringList);

implementation

uses System.JSON, System.IOUtils, System.Hash, System.Character,
  System.Generics.Defaults;

type
  TTokenST = record
    Texto: string;
    Linea: Integer;
  end;

// Analisis lexico conservador. Nunca modifica el codigo ni pretende compilar IEC.
// Se excluyen comentarios anidados y literales, respetando sus saltos de linea.
function TokenizarST(const Codigo: string): TArray<TTokenST>;
var
  Lista: TList<TTokenST>;
  I, Inicio, Linea, Nivel: Integer;
  Comilla: Char;
  Token: TTokenST;
begin
  Lista := TList<TTokenST>.Create;
  try
    I := 1;
    Linea := 1;
    while I <= Length(Codigo) do
    begin
      if Codigo[I] = #10 then
      begin
        Inc(Linea);
        Inc(I);
      end
      else if (Codigo[I] = '/') and (I < Length(Codigo)) and (Codigo[I + 1] = '/') then
      begin
        while (I <= Length(Codigo)) and (Codigo[I] <> #10) do Inc(I);
      end
      else if (Codigo[I] = '(') and (I < Length(Codigo)) and (Codigo[I + 1] = '*') then
      begin
        Nivel := 1;
        Inc(I, 2);
        while (I <= Length(Codigo)) and (Nivel > 0) do
        begin
          if Codigo[I] = #10 then Inc(Linea);
          if (I < Length(Codigo)) and (Copy(Codigo, I, 2) = '(*') then
          begin
            Inc(Nivel);
            Inc(I, 2);
          end
          else if (I < Length(Codigo)) and (Copy(Codigo, I, 2) = '*)') then
          begin
            Dec(Nivel);
            Inc(I, 2);
          end
          else Inc(I);
        end;
      end
      else if (Codigo[I] = '''') or (Codigo[I] = '"') then
      begin
        Comilla := Codigo[I];
        Inc(I);
        while I <= Length(Codigo) do
        begin
          if Codigo[I] = #10 then Inc(Linea);
          if (Codigo[I] = '$') and (I < Length(Codigo)) then
          begin
            if Codigo[I + 1] = #10 then Inc(Linea);
            Inc(I, 2);
          end
          else if Codigo[I] = Comilla then
          begin
            Inc(I);
            if (I <= Length(Codigo)) and (Codigo[I] = Comilla) then Inc(I)
            else Break;
          end
          else Inc(I);
        end;
      end
      else if Codigo[I].IsLetter or (Codigo[I] = '_') then
      begin
        Inicio := I;
        Inc(I);
        while (I <= Length(Codigo)) and
          (Codigo[I].IsLetterOrDigit or (Codigo[I] = '_')) do Inc(I);
        Token.Texto := Copy(Codigo, Inicio, I - Inicio);
        Token.Linea := Linea;
        Lista.Add(Token);
      end
      else if Codigo[I].IsWhiteSpace then Inc(I)
      else
      begin
        Token.Texto := Codigo[I];
        Token.Linea := Linea;
        if (I < Length(Codigo)) and ((Copy(Codigo, I, 2) = ':=') or
          (Copy(Codigo, I, 2) = '=>')) then
        begin
          Token.Texto := Copy(Codigo, I, 2);
          Inc(I);
        end;
        Lista.Add(Token);
        Inc(I);
      end;
    end;
    Result := Lista.ToArray;
  finally
    Lista.Free;
  end;
end;

function NumeroLineas(const Codigo: string): Integer;
var
  C: Char;
begin
  Result := 0;
  if Codigo = '' then Exit;
  Result := 1;
  for C in Codigo do if C = #10 then Inc(Result);
  if Codigo[Length(Codigo)] = #10 then Dec(Result);
end;

function TablaMD(const Valor: string): string;
begin
  Result := StringReplace(Valor, '|', '\|', [rfReplaceAll]);
  Result := StringReplace(Result, #13, ' ', [rfReplaceAll]);
  Result := StringReplace(Result, #10, ' ', [rfReplaceAll]);
end;

procedure GenerarPaqueteAnalisis(const Entrada, Salida: string;
  Variables: TList<TVarSysmac>; POUs: TList<TPOUInfo>; Fuentes: TList<TSeccionFuente>;
  Conexiones: TList<TFBConexion>; DUTs: TDictionary<string, TDUTInfo>;
  const Config: TPLCConfig; const Avisos: TArray<string>; Ficheros: TStringList);
var
  Raiz, Obj, Metrics, Conf, MbrObj: TJSONObject;
  ArrVars, ArrPOUs, ArrFuentes, ArrConex, ArrDUTs, ArrAvisos, ArrDiag,
    ArrCalls, ArrRefs, ArrLocales, ArrMbr: TJSONArray;
  POUIndex: TDictionary<string, Integer>;
  Usos: TDictionary<string, Integer>;
  TieneLadder, TieneST: TDictionary<string, Boolean>;
  Reporte: TStringList;
  Tokens: TArray<TTokenST>;
  POU: TPOUInfo;
  V: TVarSysmac;
  PV: TPOUVar;
  Fuente: TSeccionFuente;
  Conexion: TFBConexion;
  DUT: TDUTInfo;
  Mbr: TDUTMember;
  I, J, Decisiones, Lineas, Idx, UsosVar, NumST, NumLadder: Integer;
  Nombre, Key, Token, Siguiente, Anterior, Relativo, Destino, Carpeta,
    Callee, Resolucion, HashEntrada: string;
  NombresDUT: TArray<string>;

  procedure Diagnostico(const Regla, Nivel, NombrePOU, GUID, Archivo: string;
    Linea: Integer; const Mensaje: string);
  var
    D: TJSONObject;
  begin
    D := TJSONObject.Create;
    D.AddPair('rule', Regla);
    D.AddPair('severity', Nivel);
    D.AddPair('pou', NombrePOU);
    D.AddPair('source_guid', GUID);
    D.AddPair('file', Archivo);
    D.AddPair('line', TJSONNumber.Create(Linea));
    D.AddPair('message', Mensaje);
    D.AddPair('requires_review', TJSONBool.Create(True));
    ArrDiag.AddElement(D);
    // El JSON conserva todos los hallazgos; el informe solo los primeros 100.
    if ArrDiag.Count <= 100 then
      Reporte.Add(Format('| %s | %s | %s | %d | %s |',
        [Regla, TablaMD(NombrePOU), Archivo, Linea, TablaMD(Mensaje)]));
  end;

  procedure Llamada(const Caller, Target, Instance, GUID, Archivo, Evidence: string;
    Linea: Integer);
  var
    C: TJSONObject;
  begin
    C := TJSONObject.Create;
    C.AddPair('caller', Caller);
    C.AddPair('callee', Target);
    C.AddPair('instance', Instance);
    C.AddPair('source_guid', GUID);
    C.AddPair('file', Archivo);
    C.AddPair('line', TJSONNumber.Create(Linea));
    C.AddPair('evidence', Evidence);
    ArrCalls.AddElement(C);
  end;

begin
  Raiz := TJSONObject.Create;
  Reporte := TStringList.Create;
  POUIndex := TDictionary<string, Integer>.Create;
  Usos := TDictionary<string, Integer>.Create;
  TieneLadder := TDictionary<string, Boolean>.Create;
  TieneST := TDictionary<string, Boolean>.Create;
  try
    Carpeta := TPath.Combine(Salida, 'Analisis');
    ForceDirectories(TPath.Combine(Carpeta, 'ST'));
    HashEntrada := THashSHA2.GetHashStringFromFile(Entrada);
    ForceDirectories(TPath.Combine(Carpeta, 'ST' + PathDelim + HashEntrada));
    Raiz.AddPair('schema_version', TJSONNumber.Create(1));
    Raiz.AddPair('extractor_version', '2.3');
    Raiz.AddPair('input_file', ExtractFileName(Entrada));
    Raiz.AddPair('input_sha256', HashEntrada);
    Raiz.AddPair('extraction_has_warnings', TJSONBool.Create(Length(Avisos) > 0));
    Raiz.AddPair('coverage', 'ST e InlineST analizables; Ladder/FBD conserva JSON original y pines FB. Sin validacion semantica ni reconstruccion completa de ejecucion.');
    ArrVars := TJSONArray.Create; Raiz.AddPair('variables', ArrVars);
    ArrPOUs := TJSONArray.Create; Raiz.AddPair('pous', ArrPOUs);
    ArrFuentes := TJSONArray.Create; Raiz.AddPair('source_sections', ArrFuentes);
    ArrConex := TJSONArray.Create; Raiz.AddPair('fb_connections', ArrConex);
    ArrDUTs := TJSONArray.Create; Raiz.AddPair('data_types', ArrDUTs);
    ArrAvisos := TJSONArray.Create; Raiz.AddPair('extraction_warnings', ArrAvisos);
    ArrDiag := TJSONArray.Create; Raiz.AddPair('diagnostics', ArrDiag);
    ArrCalls := TJSONArray.Create; Raiz.AddPair('calls', ArrCalls);
    ArrRefs := TJSONArray.Create; Raiz.AddPair('variable_references', ArrRefs);
    for Nombre in Avisos do ArrAvisos.Add(Nombre);

    Conf := TJSONObject.Create;
    Conf.AddPair('model', Config.Modelo); Conf.AddPair('firmware', Config.Version);
    Conf.AddPair('ip', Config.IP); Conf.AddPair('mask', Config.Mascara);
    Conf.AddPair('gateway', Config.Gateway); Conf.AddPair('task_period', Config.TaskPeriodo);
    Conf.AddPair('task_priority', Config.TaskPrioridad);
    Conf.AddPair('program', Config.ProgramaAsociado);
    Conf.AddPair('compiler_version', Config.CompileVersion);
    Raiz.AddPair('plc', Conf);

    for V in Variables do
    begin
      Obj := TJSONObject.Create;
      Obj.AddPair('name', V.Variable); Obj.AddPair('type', V.Tipo);
      Obj.AddPair('pou', V.POU); Obj.AddPair('scope', V.Scope);
      Obj.AddPair('source_guid', V.GUIDOrigen); Obj.AddPair('source_file', V.ArchivoOrigen);
      Obj.AddPair('address', V.DireccionRaw); Obj.AddPair('comment', V.Comentario);
      Obj.AddPair('initial_value', V.ValorInicial);
      Obj.AddPair('retain', TJSONBool.Create(V.Retentiva));
      Obj.AddPair('read_only', TJSONBool.Create(V.ReadOnly));
      Obj.AddPair('order', TJSONNumber.Create(V.Orden));
      ArrVars.AddElement(Obj);
    end;
    for I := 0 to POUs.Count - 1 do
    begin
      POU := POUs[I];
      POUIndex.AddOrSetValue(UpperCase(POU.Nombre), I);
      Obj := TJSONObject.Create;
      Obj.AddPair('name', POU.Nombre); Obj.AddPair('kind', POU.TipoPOU);
      Obj.AddPair('return_type', POU.TipoRetorno);
      Obj.AddPair('compiled_interface', POU.InterfazCompilada);
      ArrLocales := TJSONArray.Create;
      Obj.AddPair('declarations', ArrLocales);
      for PV in POU.Variables do
      begin
        MbrObj := TJSONObject.Create;
        MbrObj.AddPair('name', PV.Nombre); MbrObj.AddPair('type', PV.Tipo);
        MbrObj.AddPair('scope', PV.Scope); MbrObj.AddPair('comment', PV.Comentario);
        MbrObj.AddPair('retain', TJSONBool.Create(PV.Retentiva));
        MbrObj.AddPair('read_only', TJSONBool.Create(PV.ReadOnly));
        MbrObj.AddPair('initial_value', PV.ValorInicial);
        MbrObj.AddPair('order', TJSONNumber.Create(PV.Orden));
        ArrLocales.AddElement(MbrObj);
      end;
      ArrPOUs.AddElement(Obj);
    end;

    Reporte.Add('# Analisis del proyecto ' + ExtractFileName(Entrada));
    Reporte.Add('');
    Reporte.Add('SHA-256 del proyecto: `' + HashEntrada + '`.');
    Reporte.Add('');
    Reporte.Add('Los hallazgos son candidatos para revision. Este analizador lexico no sustituye al compilador ni al simulador de Sysmac Studio.');
    Reporte.Add('No deduce tiempos de ejecucion, seguridad funcional, llamadas indirectas ni accesos externos de HMI/SCADA.');
    Reporte.Add('El JSON conserva el codigo y la procedencia; los archivos ST contienen cuerpos de seccion, no POUs directamente importables.');
    Reporte.Add('');
    Reporte.Add(Format('Inventario: %d declaraciones, %d POUs, %d tipos, %d pines FB conectados, %d avisos de extraccion.',
      [Variables.Count, POUs.Count, DUTs.Count, Conexiones.Count, Length(Avisos)]));
    if Length(Avisos) > 0 then
    begin
      Reporte.Add('');
      Reporte.Add('## Avisos de extraccion');
      Reporte.Add('');
      for Nombre in Avisos do Reporte.Add('- ' + Nombre);
    end;
    Reporte.Add(''); Reporte.Add('## Candidatos para revision'); Reporte.Add('');
    Reporte.Add('| Regla | POU | Archivo | Linea | Observacion |');
    Reporte.Add('| --- | --- | --- | ---: | --- |');

    NumST := 0; NumLadder := 0;
    for I := 0 to Fuentes.Count - 1 do
    begin
      Fuente := Fuentes[I];
      Obj := TJSONObject.Create;
      Obj.AddPair('pou', Fuente.POU); Obj.AddPair('name', Fuente.Nombre);
      Obj.AddPair('guid', Fuente.GUID); Obj.AddPair('source_file', Fuente.ArchivoOrigen);
      Obj.AddPair('language', Fuente.Lenguaje);
      Obj.AddPair('order', TJSONNumber.Create(Fuente.Orden));
      Obj.AddPair('code', Fuente.Codigo);
      Obj.AddPair('sha256', THashSHA2.GetHashString(Fuente.Codigo));
      ArrFuentes.AddElement(Obj);
      if Fuente.Lenguaje = 'Ladder/FBD' then
      begin
        Inc(NumLadder);
        TieneLadder.AddOrSetValue(UpperCase(Fuente.POU), True);
        Continue;
      end;
      Inc(NumST);
      TieneST.AddOrSetValue(UpperCase(Fuente.POU), True);
      Relativo := Format('ST/%s/%.4d.st', [HashEntrada, I + 1]);
      Destino := TPath.Combine(Carpeta, StringReplace(Relativo, '/', PathDelim, [rfReplaceAll]));
      TFile.WriteAllText(Destino, Fuente.Codigo, TEncoding.UTF8);
      Ficheros.Add(Destino);
      Obj.AddPair('export_file', Relativo);
      Tokens := TokenizarST(Fuente.Codigo);
      Lineas := NumeroLineas(Fuente.Codigo);
      Decisiones := 0;
      for J := 0 to Length(Tokens) - 1 do
      begin
        Token := UpperCase(Tokens[J].Texto);
        Siguiente := ''; Anterior := '';
        if J + 1 < Length(Tokens) then Siguiente := Tokens[J + 1].Texto;
        if J > 0 then Anterior := Tokens[J - 1].Texto;
        if (Token = 'IF') or (Token = 'ELSIF') or (Token = 'CASE') or
          (Token = 'FOR') or (Token = 'WHILE') or (Token = 'REPEAT') then Inc(Decisiones);
        if (Token = 'WHILE') or (Token = 'REPEAT') then
          Diagnostico('CYCLE_LOOP', 'review', Fuente.POU, Fuente.GUID, Relativo,
            Tokens[J].Linea, 'Comprobar limite de iteraciones y presupuesto de ciclo del PLC para ' + Token + '.');
        if (Anterior = '.') or (Token = '') then Continue;
        Key := UpperCase(Fuente.POU) + '|' + Token;
        if not Usos.TryGetValue(Key, UsosVar) then UsosVar := 0;
        Usos.AddOrSetValue(Key, UsosVar + 1);
        // Referencias lexicas a declaraciones locales. No se etiquetan como lecturas/escrituras.
        if POUIndex.TryGetValue(UpperCase(Fuente.POU), Idx) then
          for PV in POUs[Idx].Variables do
            if SameText(PV.Nombre, Tokens[J].Texto) then
            begin
              MbrObj := TJSONObject.Create;
              MbrObj.AddPair('pou', Fuente.POU); MbrObj.AddPair('variable', PV.Nombre);
              MbrObj.AddPair('scope', PV.Scope); MbrObj.AddPair('source_guid', Fuente.GUID);
              MbrObj.AddPair('file', Relativo);
              MbrObj.AddPair('line', TJSONNumber.Create(Tokens[J].Linea));
              ArrRefs.AddElement(MbrObj);
              Break;
            end;
        if Siguiente <> '(' then Continue;
        Callee := ''; Resolucion := ''; Nombre := '';
        if POUIndex.TryGetValue(UpperCase(Fuente.POU), Idx) then
          for PV in POUs[Idx].Variables do
            if SameText(PV.Nombre, Tokens[J].Texto) and
              POUIndex.ContainsKey(UpperCase(PV.Tipo)) then
            begin
              Callee := PV.Tipo; Nombre := PV.Nombre; Resolucion := 'st_fb_instance';
              Break;
            end;
        if (Callee = '') and POUIndex.TryGetValue(Token, Idx) and
          (POUs[Idx].TipoPOU = 'FUNCTION') then
        begin
          Callee := POUs[Idx].Nombre;
          Resolucion := 'st_function_name';
        end;
        if Callee <> '' then
          Llamada(Fuente.POU, Callee, Nombre, Fuente.GUID, Relativo, Resolucion, Tokens[J].Linea);
      end;
      Metrics := TJSONObject.Create;
      Metrics.AddPair('lines', TJSONNumber.Create(Lineas));
      Metrics.AddPair('control_flow_keywords', TJSONNumber.Create(Decisiones));
      Obj.AddPair('metrics', Metrics);
      if Lineas > 300 then
        Diagnostico('LONG_SECTION', 'info', Fuente.POU, Fuente.GUID, Relativo, 1,
          Format('Seccion de %d lineas: revisar cohesion y posibilidad de separar responsabilidades.', [Lineas]));
      if Decisiones > 20 then
        Diagnostico('MANY_DECISIONS', 'info', Fuente.POU, Fuente.GUID, Relativo, 1,
          Format('%d palabras de control de flujo: revisar legibilidad y casos de prueba.', [Decisiones]));
    end;

    for POU in POUs do
    begin
      Key := UpperCase(POU.Nombre);
      // Un POU mixto puede usar las variables desde contactos, bobinas o pines.
      // No inferimos que no se usan cuando la cobertura no es ST completa.
      if TieneST.ContainsKey(Key) and not TieneLadder.ContainsKey(Key) and
        (Length(Avisos) = 0) then
        for PV in POU.Variables do
          if (PV.Scope = 'VAR') and not PV.Retentiva and not PV.ReadOnly then
          begin
            if not Usos.TryGetValue(Key + '|' + UpperCase(PV.Nombre), UsosVar) then UsosVar := 0;
            if UsosVar = 0 then
              Diagnostico('LOCAL_WITHOUT_ST_REFERENCE', 'info', POU.Nombre, '', '', 0,
                'Sin referencia lexica ST a ' + PV.Nombre + ': comprobar monitorizacion y accesos externos antes de eliminar.');
          end;
      if (POU.TipoPOU = 'FUNCTION') and (POU.TipoRetorno = '') then
        Diagnostico('UNKNOWN_RETURN_TYPE', 'review', POU.Nombre, '', '', 0,
          'No se ha recuperado el tipo de retorno. Consultar la declaracion original en Sysmac Studio.');
    end;
    if ArrDiag.Count = 0 then Reporte.Add('| - | - | - | - | Sin candidatos de estas reglas; no certifica ausencia de errores. |');
    if ArrDiag.Count > 100 then
    begin
      Reporte.Add('');
      Reporte.Add(Format('Se muestran 100 de %d hallazgos. El JSON contiene todos.', [ArrDiag.Count]));
    end;

    for Conexion in Conexiones do
    begin
      Obj := TJSONObject.Create;
      Obj.AddPair('block', Conexion.NombreFB); Obj.AddPair('instance', Conexion.Instancia);
      Obj.AddPair('section', Conexion.SeccionOrigen); Obj.AddPair('pin', Conexion.PinNombre);
      Obj.AddPair('direction', Conexion.Direccion); Obj.AddPair('type', Conexion.TipoPin);
      Obj.AddPair('expression', Conexion.VarConectada);
      ArrConex.AddElement(Obj);
    end;
    // Orden explicito para poder comparar JSON entre extracciones identicas.
    NombresDUT := DUTs.Keys.ToArray;
    TArray.Sort<string>(NombresDUT);
    for Nombre in NombresDUT do
    begin
      DUT := DUTs[Nombre];
      Obj := TJSONObject.Create;
      Obj.AddPair('name', DUT.Nombre); Obj.AddPair('offset_type', DUT.OffsetType);
      ArrMbr := TJSONArray.Create; Obj.AddPair('members', ArrMbr);
      for Mbr in DUT.Miembros do
      begin
        MbrObj := TJSONObject.Create;
        MbrObj.AddPair('name', Mbr.Nombre); MbrObj.AddPair('type', Mbr.Tipo);
        MbrObj.AddPair('offset_channel', Mbr.OffsetChannel);
        MbrObj.AddPair('offset_bit', Mbr.OffsetBit);
        MbrObj.AddPair('comment', Mbr.Comentario);
        ArrMbr.AddElement(MbrObj);
      end;
      ArrDUTs.AddElement(Obj);
    end;

    Reporte.Add(''); Reporte.Add('## Secciones y cobertura'); Reporte.Add('');
    Reporte.Add(Format('%d cuerpos ST/InlineST y %d secciones Ladder/FBD. En Ladder/FBD se conserva el JSON original dentro de source_sections.', [NumST, NumLadder]));
    Reporte.Add('');
    Reporte.Add('| POU | Seccion | Lenguaje | Archivo |');
    Reporte.Add('| --- | --- | --- | --- |');
    for I := 0 to Fuentes.Count - 1 do
    begin
      Fuente := Fuentes[I];
      Relativo := 'JSON original';
      if Fuente.Lenguaje <> 'Ladder/FBD' then
        Relativo := Format('[ST %.4d](ST/%s/%.4d.st)', [I + 1, HashEntrada, I + 1]);
      Reporte.Add(Format('| %s | %s | %s | %s |',
        [TablaMD(Fuente.POU), TablaMD(Fuente.Nombre), Fuente.Lenguaje, Relativo]));
    end;
    Reporte.Add(''); Reporte.Add('## Dependencias identificadas en ST'); Reporte.Add('');
    Reporte.Add('calls contiene llamadas a funciones del proyecto e instancias FB locales identificadas por nombre/tipo. Las llamadas de biblioteca y las indirectas no se resuelven.');
    Reporte.Add('fb_connections contiene las dependencias y expresiones de pines Ladder/FBD, con su seccion de origen.');
    Reporte.Add('');
    Reporte.Add('Flujo de refactorizacion: revisar procedencia y cobertura, proponer cambios por POU, aplicarlos en una copia de Sysmac Studio, compilar, simular y comparar antes de transferir.');

    Destino := TPath.Combine(Carpeta, 'Proyecto.json');
    TFile.WriteAllText(Destino, Raiz.Format(2), TEncoding.UTF8);
    Ficheros.Add(Destino);
    Destino := TPath.Combine(Carpeta, 'Informe_Analisis.md');
    Reporte.SaveToFile(Destino, TEncoding.UTF8);
    Ficheros.Add(Destino);
  finally
    TieneST.Free;
    TieneLadder.Free;
    Usos.Free;
    POUIndex.Free;
    Reporte.Free;
    Raiz.Free;
  end;
end;

end.
