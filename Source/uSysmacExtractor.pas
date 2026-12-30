unit uSysmacExtractor;

interface

uses
  SysUtils, StrUtils, Classes, System.Zip, System.RegularExpressions, System.Generics.Collections, System.Generics.Defaults, System.JSON;

type
  TLogCallback = reference to procedure(const Msg: string);

  TProgressCallback = reference to procedure(Porcentaje: Integer);

  TVarSysmac = record
    Variable, Tipo, DireccionRaw, Puerto, RW, Comentario, Grupo, Scope: string;
    POU, GUIDOrigen, ArchivoOrigen: string;
    Retentiva, ReadOnly: Boolean;
    ValorInicial: string;
    Orden: Integer;
  end;

  TPOUVar = record
    Nombre, Tipo, Scope, Comentario: string;
    Retentiva, ReadOnly: Boolean;
    ValorInicial: string;
    Orden: Integer;
  end;

  TPOUInfo = record
    Nombre, TipoPOU: string;
    TipoRetorno: string;
    Variables: TArray<TPOUVar>;
    Codigo: string;
    Secciones: TArray<string>;
    InterfazCompilada: string;
  end;

  TFBConexion = record
    NombreFB, Instancia, SeccionOrigen: string;
    PinNombre, Direccion, TipoPin, VarConectada: string;
  end;

  TPLCConfig = record
    Modelo, Version, IP, Mascara, Gateway: string;
    TaskPeriodo, TaskPrioridad, CycleOverrun, Timeout: string;
    Autor, FechaCreacion, FechaModificacion, Idioma, ProgramaAsociado: string;
    CompileVersion: string;
  end;

  TIOCategoria = (catDI, catDO, catAI, catAO, catMem);

  TIOPoint = record
    Variable, Tipo: string;
    POU, Scope, GUIDOrigen: string;
    Categoria: TIOCategoria;
    Bus, Ubicacion, Slot, CanalBit, DireccionFull, Comentario: string;
    OrdenFisico: Integer;
  end;

  TDUTMember = record
    Nombre, Tipo, OffsetChannel, OffsetBit, Comentario: string;
  end;

  TDUTInfo = record
    Nombre, OffsetType: string;
    Miembros: TArray<TDUTMember>;
  end;

  TOEMEntry = record
    POUNombre, POUTipo, Rol, SeccionNombre: string;
    Orden: Integer;
  end;

  TSeccionFuente = record
    POU, Nombre, GUID, ArchivoOrigen, Lenguaje, Codigo: string;
    Orden: Integer;
    IndiceInline: Integer;
  end;

  TOpcionesExtraccion = record
    GenVariablesCSV: Boolean;
    GenCodigoFuente: Boolean;
    GenEstructurasDatos: Boolean;
    GenMapaIO_TXT: Boolean;
    GenMapaIO_CSV: Boolean;
    GenEstructuraPOUs: Boolean;
    GenConexionesFB: Boolean;
    GenConfigPLC: Boolean;
    GenAnalisis: Boolean;
  end;

  TResultadoExtraccion = record
    NumVariables, NumDUTs, NumIO, NumPOUs, NumConexiones, NumInterfaces: Integer;
    FicherosGenerados: TStringList;
    Config: TPLCConfig;
    Exito: Boolean;
    MensajeError: string;
    Avisos: TArray<string>;
    Parcial: Boolean;
  end;

function OpcionesTodas: TOpcionesExtraccion;

procedure ExtraerDatosSysmac(const ArchivoSmc2, CarpetaSalida: string; Opciones: TOpcionesExtraccion; var Resultado: TResultadoExtraccion; LogCB: TLogCallback; ProgCB:
  TProgressCallback);

implementation

uses uSysmacAnalysis;

// ===========================================================================
// FUNCIONES AUXILIARES
// ===========================================================================

function StartsWithStr(const S, Prefix: string): Boolean;
begin
  Result := Copy(S, 1, Length(Prefix)) = Prefix;
end;

function EndsWithText(const S, SubStr: string): Boolean;
var
  LenS, LenSub: Integer;
begin
  LenS := Length(S);
  LenSub := Length(SubStr);
  if LenSub > LenS then
    Exit(False);
  Result := SameText(Copy(S, LenS - LenSub + 1, LenSub), SubStr);
end;

function LastCharPos(Ch: Char; const S: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := Length(S) downto 1 do
    if S[I] = Ch then
      Exit(I);
end;

function DecodificarXML(const S: string): string;
var
  M: TMatch;
  Posicion: Integer;
  Texto: TStringBuilder;

    function DecodificarEntidad(const M: TMatch): string;
    var
      Entidad: string;
      Valor: Integer;
    begin
      Entidad := M.Groups[1].Value;
      if Entidad = 'amp' then Exit('&');
      if Entidad = 'gt' then Exit('>');
      if Entidad = 'lt' then Exit('<');
      if Entidad = 'quot' then Exit('"');
      if Entidad = 'apos' then Exit('''');
      if (Length(Entidad) > 2) and CharInSet(Entidad[2], ['x', 'X']) then
        Entidad := '$' + Copy(Entidad, 3, MaxInt)
      else Entidad := Copy(Entidad, 2, MaxInt);
      if not TryStrToInt(Entidad, Valor) or (Valor < 0) or (Valor > $10FFFF) or
        ((Valor >= $D800) and (Valor <= $DFFF)) then Exit(M.Value);
      if Valor <= $FFFF then Result := Char(Valor)
      else
      begin
        Dec(Valor, $10000);
        Result := Char($D800 + (Valor shr 10)) + Char($DC00 + (Valor and $3FF));
      end;
    end;
begin
  // Una sola pasada: &amp;quot; representa el texto literal &quot;.
  Texto := TStringBuilder.Create;
  try
    Posicion := 1;
    M := TRegEx.Match(S, '&(amp|gt|lt|quot|apos|#[xX][0-9A-Fa-f]+|#[0-9]+);');
    while M.Success do
    begin
      Texto.Append(Copy(S, Posicion, M.Index - Posicion));
      Texto.Append(DecodificarEntidad(M));
      Posicion := M.Index + M.Length;
      M := M.NextMatch;
    end;
    Texto.Append(Copy(S, Posicion, MaxInt));
    Result := Texto.ToString;
  finally
    Texto.Free;
  end;
end;

function DictGetDef(Dict: TDictionary<string, string>; const Key, DefVal: string): string;
begin
  if not Dict.TryGetValue(Key, Result) then
    Result := DefVal;
end;

function EscaparCSV(const S: string): string;
begin
  if ContainsText(S, ';') or ContainsText(S, '"') or ContainsText(S, #13) or ContainsText(S, #10) then
    Result := '"' + StringReplace(S, '"', '""', [rfReplaceAll]) + '"'
  else
    Result := S;
end;

function LimpiarDireccion(const TextoAT: string): string;
var
  P: Integer;
begin
  Result := '';
  if TextoAT = '' then
    Exit;
  if ContainsText(TextoAT, 'IOBus://') or ContainsText(TextoAT, 'BuiltInIO://') then
  begin
    P := LastCharPos('/', TextoAT);
    if P > 0 then
      Result := Copy(TextoAT, P + 1, MaxInt)
    else
      Result := TextoAT;
    Exit;
  end;
  Result := TextoAT;
end;

function InferirRW(const Direccion, Comentario: string): string;
var
  Texto: string;
begin
  Texto := LowerCase(Direccion + ' ' + Comentario);
  if ContainsText(Texto, 'input') or ContainsText(Texto, 'entrada') or ContainsText(Texto, '%i') then
    Exit('R');
  if ContainsText(Texto, 'output') or ContainsText(Texto, 'salida') or ContainsText(Texto, '%q') then
    Exit('W');
  Result := 'R/W';
end;

function ExtraerNumero(const S: string): Integer;
var
  I: Integer;
  Num: string;
begin
  Result := 9999;
  Num := '';
  for I := 1 to Length(S) do
    if CharInSet(S[I], ['0'..'9']) then
      Num := Num + S[I];
  if Num <> '' then
    Result := StrToIntDef(Num, 9999);
end;

function NombreCategoria(Cat: TIOCategoria): string;
begin
  case Cat of
    catDI:
      Result := 'DI  (Entrada Digital)';
    catDO:
      Result := 'DO  (Salida Digital)';
    catAI:
      Result := 'AI  (Entrada Analogica)';
    catAO:
      Result := 'AO  (Salida Analogica)';
    catMem:
      Result := 'MEM (Variable CJ Mapeada)';
  else
    Result := '???';
  end;
end;

function NombreCategoriaCorto(Cat: TIOCategoria): string;
begin
  case Cat of
    catDI:
      Result := 'DI';
    catDO:
      Result := 'DO';
    catAI:
      Result := 'AI';
    catAO:
      Result := 'AO';
    catMem:
      Result := 'MEM';
  else
    Result := '??';
  end;
end;

function ExtraerAtributoXML(const Tag, Attr: string): string;
var
  M: TMatch;
begin
  Result := '';
  M := TRegEx.Match(Tag, Attr + '="([^"]*)"', [roIgnoreCase]);
  if M.Success then
    Result := M.Groups[1].Value;
end;

function ExtraerGUIDDeFichero(const NombreArchivo: string): string;
begin
  Result := LowerCase(ChangeFileExt(ExtractFileName(NombreArchivo), ''));
  if Pos('/', Result) > 0 then
    Result := Copy(Result, LastCharPos('/', Result) + 1, MaxInt);
end;

// ===========================================================================
// OPCIONES POR DEFECTO
// ===========================================================================

function OpcionesTodas: TOpcionesExtraccion;
begin
  Result.GenVariablesCSV := True;
  Result.GenCodigoFuente := True;
  Result.GenEstructurasDatos := True;
  Result.GenMapaIO_TXT := True;
  Result.GenMapaIO_CSV := True;
  Result.GenEstructuraPOUs := True;
  Result.GenConexionesFB := True;
  Result.GenConfigPLC := True;
  Result.GenAnalisis := True;
end;

// ===========================================================================
// PARSEO OEM
// ===========================================================================

procedure ParsearOEM(const Contenido: string; OEMMap: TDictionary<string, TOEMEntry>);
var
  M: TMatch;
  Tag, Attrs, Tipo, SubTipo, Nombre, ID: string;
  Entry, Contexto: TOEMEntry;
  Pilha: TList<TOEMEntry>;
  Orden: Integer;
begin
  Pilha := TList<TOEMEntry>.Create;
  try
  Contexto := Default(TOEMEntry);
  Orden := 0;
  M := TRegEx.Match(Contenido, '</?Entity\b[^>]*>', [roSingleLine]);
  while M.Success do
  begin
    Tag := M.Value;
    if StartsWithStr(Tag, '</') then
    begin
      if Pilha.Count > 0 then
      begin
        Contexto := Pilha.Last;
        Pilha.Delete(Pilha.Count - 1);
      end;
      M := M.NextMatch;
      Continue;
    end;
    Pilha.Add(Contexto);
    Attrs := Tag;
    Tipo := ExtraerAtributoXML(Attrs, 'type');
    SubTipo := ExtraerAtributoXML(Attrs, 'subtype');
    Nombre := DecodificarXML(ExtraerAtributoXML(Attrs, 'name'));
    ID := ExtraerAtributoXML(Attrs, 'id');
    Entry := Default(TOEMEntry);
    Entry.Orden := Orden;
    Inc(Orden);
    if (Tipo = 'FunctionBlock') or (Tipo = 'Function') or (Tipo = 'Program') then
    begin
      Contexto.POUNombre := Nombre;
      if Tipo = 'FunctionBlock' then Contexto.POUTipo := 'FUNCTION_BLOCK'
      else if Tipo = 'Function' then Contexto.POUTipo := 'FUNCTION'
      else Contexto.POUTipo := 'PROGRAM';
      Entry.POUNombre := Contexto.POUNombre;
      Entry.POUTipo := Contexto.POUTipo;
      Entry.Rol := 'POU';
    end
    else if (Tipo = 'Variables') then
    begin
      if ContainsText(SubTipo, 'Global') then
      begin
        Entry.POUNombre := Nombre;
        if Entry.POUNombre = '' then Entry.POUNombre := 'Variables_Globales';
        Entry.POUTipo := 'GLOBAL';
        Entry.Rol := 'VARS';
      end
      else if Contexto.POUNombre <> '' then
      begin
        Entry.POUNombre := Contexto.POUNombre;
        Entry.POUTipo := Contexto.POUTipo;
        Entry.Rol := 'VARS';
      end;
    end
    else if (Tipo = 'PouBody') or (Tipo = 'PouBodySourceHolder') or (Tipo = 'Inline') then
    begin
      if Contexto.POUNombre <> '' then
      begin
        Entry.POUNombre := Contexto.POUNombre;
        Entry.POUTipo := Contexto.POUTipo;
        if Tipo = 'PouBody' then Entry.Rol := 'CODE'
        else if Tipo = 'Inline' then Entry.Rol := 'INLINE'
        else Entry.Rol := 'SOURCE';
        Entry.SeccionNombre := Nombre;
      end;
    end
    else if (Tipo = 'DataType') then
    begin
      Entry.POUNombre := Nombre;
      Entry.POUTipo := 'DATATYPE';
      Entry.Rol := 'DATA';
    end
    else if (Tipo = 'NexTask') then
    begin
      Entry.POUNombre := Nombre;
      Entry.POUTipo := 'TASK';
      Entry.Rol := 'CONFIG';
    end;
    if (ID <> '') and (Entry.Rol <> '') then
      OEMMap.AddOrSetValue(LowerCase(ID), Entry);
    if EndsWithText(Tag, '/>') then
    begin
      Contexto := Pilha.Last;
      Pilha.Delete(Pilha.Count - 1);
    end;
    M := M.NextMatch;
  end;
  finally
    Pilha.Free;
  end;
end;

// ===========================================================================
// PARSEO LINEA ++D=
// ===========================================================================

function ParsearLineaDatos(const Linea: string; out VarRec: TVarSysmac): Boolean;
var
  Partes: TStringList;
  I, PosIgual: Integer;
  Parte, K, V, GVal: string;
  Datos: TDictionary<string, string>;
begin
  Result := False;
  VarRec := Default(TVarSysmac);
  Datos := TDictionary<string, string>.Create;
  Partes := TStringList.Create;
  try
    Partes.StrictDelimiter := True;
    Partes.Delimiter := #9;
    Partes.QuoteChar := #0;
    Partes.DelimitedText := Linea;
    for I := 0 to Partes.Count - 1 do
    begin
      Parte := Partes[I];
      PosIgual := Pos('=', Parte);
      if PosIgual > 1 then
      begin
        K := Copy(Parte, 1, PosIgual - 1);
        V := Copy(Parte, PosIgual + 1, MaxInt);
        while (Length(K) > 0) and (K[1] = '+') do
          Delete(K, 1, 1);
        Datos.AddOrSetValue(K, V);
      end;
    end;
    if not Datos.ContainsKey('N') then
      Exit;
    VarRec.Variable := DictGetDef(Datos, 'N', '');
    VarRec.Tipo := DictGetDef(Datos, 'D', 'BOOL');
    VarRec.DireccionRaw := DictGetDef(Datos, 'AT', '');
    VarRec.Comentario := DecodificarXML(DictGetDef(Datos, 'Com', ''));
    VarRec.ValorInicial := DictGetDef(Datos, 'IV', '');
    VarRec.Retentiva := DictGetDef(Datos, 'R', '') = '1';
    VarRec.ReadOnly := DictGetDef(Datos, 'RO', '') = '1';
    VarRec.Orden := StrToIntDef(DictGetDef(Datos, 'Ord', '-1'), -1);
    GVal := UpperCase(DictGetDef(Datos, 'G', ''));
    VarRec.Scope := GVal;
    if ContainsText(GVal, 'GLOBAL') then
      VarRec.Grupo := 'Global'
    else
      VarRec.Grupo := 'Local';
    VarRec.Puerto := LimpiarDireccion(VarRec.DireccionRaw);
    VarRec.RW := InferirRW(VarRec.DireccionRaw, VarRec.Comentario);
    Result := True;
  finally
    Partes.Free;
    Datos.Free;
  end;
end;

// ===========================================================================
// PARSEO SLWD
// ===========================================================================

procedure ParsearSLWD(const Contenido: string; var POUVars: TArray<TPOUVar>);
var
  Lineas: TStringList;
  I: Integer;
  Linea, ScopeActual: string;
  PV: TPOUVar;
  VR: TVarSysmac;
  Lista: TList<TPOUVar>;
begin
  Lista := TList<TPOUVar>.Create;
  Lineas := TStringList.Create;
  try
    Lineas.Text := Contenido;
    ScopeActual := 'VAR';
    for I := 0 to Lineas.Count - 1 do
    begin
      Linea := Trim(Lineas[I]);
      if StartsWithStr(Linea, '+GN=') and not StartsWithStr(Linea, '++') then
      begin
        if ContainsText(Linea, 'VAR_INPUT') then
          ScopeActual := 'VAR_INPUT'
        else if ContainsText(Linea, 'VAR_OUTPUT') then
          ScopeActual := 'VAR_OUTPUT'
        else if ContainsText(Linea, 'VAR_EXTERNAL') then
          ScopeActual := 'VAR_EXTERNAL'
        else if ContainsText(Linea, 'VAR_IN_OUT') then
          ScopeActual := 'VAR_IN_OUT'
        else if ContainsText(Linea, 'VAR_GLOBAL') then
          ScopeActual := 'VAR_GLOBAL'
        else if ContainsText(Linea, 'RETURN') then
          ScopeActual := 'RETURN'
        else
          ScopeActual := 'VAR';
        Continue;
      end;
      if StartsWithStr(Linea, '++D=') then
        if ParsearLineaDatos(Linea, VR) then
        begin
          PV.Nombre := VR.Variable;
          PV.Tipo := VR.Tipo;
          PV.Scope := ScopeActual;
          if (VR.Scope <> '') and (ScopeActual <> 'RETURN') then PV.Scope := VR.Scope;
          PV.Comentario := VR.Comentario;
          PV.Retentiva := VR.Retentiva;
          PV.ReadOnly := VR.ReadOnly;
          PV.ValorInicial := VR.ValorInicial;
          PV.Orden := VR.Orden;
          Lista.Add(PV);
        end;
    end;
    POUVars := Lista.ToArray;
  finally
    Lista.Free;
    Lineas.Free;
  end;
end;

// ===========================================================================
// EXTRAER CODIGO ST
// ===========================================================================

function ExtraerCodigoSTTexto(const AContenido: string): string;
var
  M: TMatch;
  SL: TStringList;
  Texto: string;
begin
  Result := '';
  SL := TStringList.Create;
  try
    M := TRegEx.Match(AContenido, '<(?:\w+:)?Text\b[^>]*>(.*?)</(?:\w+:)?Text>', [roSingleLine, roIgnoreCase]);
    while M.Success do
    begin
      if M.Groups.Count > 1 then
      begin
        Texto := M.Groups[1].Value;
        if StartsWithStr(Texto, '<![CDATA[') and EndsWithText(Texto, ']]>') then
          Texto := Copy(Texto, 10, Length(Texto) - 12)
        else Texto := DecodificarXML(Texto);
        Texto := StringReplace(Texto, #13#10, #10, [rfReplaceAll]);
        Texto := StringReplace(Texto, #13, #10, [rfReplaceAll]);
        SL.Add(Texto);
      end;
      M := M.NextMatch;
    end;
    Result := SL.Text;
  finally
    SL.Free;
  end;
end;

// ===========================================================================
// EXTRAER LADDER JSON
// ===========================================================================

// Devuelve el valor string de un campo de un objeto JSON, '' si no existe.
function JSONStr(Obj: TJSONObject; const Nombre: string): string;
var
  V: TJSONValue;
begin
  Result := '';
  if Obj = nil then Exit;
  V := Obj.GetValue(Nombre);
  if V <> nil then
    Result := V.Value;
end;

// Separa un texto que contiene uno o varios objetos JSON de nivel superior
// concatenados (los .xml de codigo del NX5xx llevan varios), respetando las
// llaves que aparezcan dentro de cadenas.
procedure SepararObjetosJSON(const S: string; Lista: TStringList);
var
  I, Nivel, Inicio: Integer;
  EnString, Escape: Boolean;
  C: Char;
begin
  Nivel := 0;
  Inicio := 0;
  EnString := False;
  Escape := False;
  for I := 1 to Length(S) do
  begin
    C := S[I];
    if EnString then
    begin
      if Escape then
        Escape := False
      else if C = '\' then
        Escape := True
      else if C = '"' then
        EnString := False;
    end
    else
    begin
      case C of
        '"': EnString := True;
        '{':
          begin
            if Nivel = 0 then
              Inicio := I;
            Inc(Nivel);
          end;
        '}':
          begin
            if Nivel > 0 then
            begin
              Dec(Nivel);
              if (Nivel = 0) and (Inicio > 0) then
              begin
                Lista.Add(Copy(S, Inicio, I - Inicio + 1));
                Inicio := 0;
              end;
            end;
          end;
      end;
    end;
  end;
  if (Nivel <> 0) or EnString then
    raise EConvertError.Create('Objeto JSON incompleto en seccion Ladder/FBD');
end;

// Recorre un array de pines (In/Out) de un FB y agrega cada PRM conectado.
procedure AgregarPinesFB(Arr: TJSONArray; const Dir, FBName, FBVar, Seccion: string; Conexiones: TList<TFBConexion>);
var
  I: Integer;
  PinObj: TJSONObject;
  Conex: TFBConexion;
  VarCon: string;
begin
  if Arr = nil then Exit;
  for I := 0 to Arr.Count - 1 do
  begin
    if not (Arr.Items[I] is TJSONObject) then Continue;
    PinObj := TJSONObject(Arr.Items[I]);
    if not SameText(JSONStr(PinObj, '__type'), 'PRM') then Continue;
    VarCon := JSONStr(PinObj, 'Var');
    if VarCon = '' then Continue;  // pin sin conectar
    Conex.NombreFB := FBName;
    Conex.Instancia := FBVar;
    Conex.SeccionOrigen := Seccion;
    Conex.Direccion := Dir;
    Conex.PinNombre := JSONStr(PinObj, 'Arg');
    Conex.TipoPin := JSONStr(PinObj, 'Type');
    Conex.VarConectada := VarCon;
    Conexiones.Add(Conex);
  end;
end;

procedure ExtraerLadderJSON(const AContenido: string; BloquesExtra: TStringList; Conexiones: TList<TFBConexion>; const SeccionNombre: string);
var
  Objetos: TStringList;
  K: Integer;
  JV: TJSONValue;

  procedure Visitar(Valor: TJSONValue);
  var
    Obj: TJSONObject;
    Par: TJSONPair;
    Item: TJSONValue;
    Texto, FBName, FBVar: string;
  begin
    if Valor is TJSONObject then
    begin
      Obj := TJSONObject(Valor);
      if SameText(JSONStr(Obj, '__type'), 'IST') then
      begin
        Texto := JSONStr(Obj, 'TXT');
        if Trim(Texto) <> '' then
          BloquesExtra.Add(Format('(* --- Seccion: %s (InlineST) --- *)' + sLineBreak + '%s', [SeccionNombre, Texto]));
      end;
      if SameText(JSONStr(Obj, '__type'), 'FB') then
      begin
        FBName := JSONStr(Obj, 'Name');
        FBVar := JSONStr(Obj, 'Var');
        if Obj.GetValue('In') is TJSONArray then
          AgregarPinesFB(TJSONArray(Obj.GetValue('In')), 'IN', FBName, FBVar, SeccionNombre, Conexiones);
        if Obj.GetValue('Out') is TJSONArray then
          AgregarPinesFB(TJSONArray(Obj.GetValue('Out')), 'OUT', FBName, FBVar, SeccionNombre, Conexiones);
      end;
      for Par in Obj do Visitar(Par.JsonValue);
    end
    else if Valor is TJSONArray then
      for Item in TJSONArray(Valor) do Visitar(Item);
  end;
begin

  // 2) Conexiones de FB (Ladder/FBD): parseo JSON real. En el formato NX5xx cada
  //    call list (CLs) contiene items FB con Name/Var y arrays In/Out de pines PRM.
  Objetos := TStringList.Create;
  try
    SepararObjetosJSON(AContenido, Objetos);
    if Objetos.Count = 0 then
      raise EConvertError.Create('No se encontraron objetos JSON completos');
    for K := 0 to Objetos.Count - 1 do
    begin
      JV := TJSONObject.ParseJSONValue(Objetos[K]);
      if JV = nil then raise EConvertError.Create('Seccion Ladder/FBD con JSON invalido');
      try
        Visitar(JV);
      finally
        JV.Free;
      end;
    end;
  finally
    Objetos.Free;
  end;
end;

// ===========================================================================
// EXTRAER DUTs
// ===========================================================================

procedure ExtraerDUTs(const AContenido: string; DUTs: TDictionary<string, TDUTInfo>);
var
  M, MMbr: TMatch;
  Attrs, MbrAttrs, Nombre, MbrNombre, MbrBase: string;
  DUT: TDUTInfo;
  Mbr: TDUTMember;
  MbrList: TList<TDUTMember>;
begin
  M := TRegEx.Match(AContenido, '<DataType\b([^>]*BaseType="STRUCT"[^>]*)>(.*?)</DataType>', [roSingleLine, roIgnoreCase]);
  while M.Success do
  begin
    if M.Groups.Count > 2 then
    begin
      Attrs := M.Groups[1].Value;
      Nombre := ExtraerAtributoXML(Attrs, 'Name');
      if (Nombre <> '') and not DUTs.ContainsKey(Nombre) then
      begin
        DUT.Nombre := Nombre;
        DUT.OffsetType := ExtraerAtributoXML(Attrs, 'OffsetType');
        MbrList := TList<TDUTMember>.Create;
        try
          MMbr := TRegEx.Match(M.Groups[2].Value, '<(?:DataType|Member)\b([^>]*?)\s*/?\s*>', [roSingleLine, roIgnoreCase]);
          while MMbr.Success do
          begin
            MbrAttrs := MMbr.Groups[1].Value;
            MbrNombre := ExtraerAtributoXML(MbrAttrs, 'Name');
            MbrBase := ExtraerAtributoXML(MbrAttrs, 'BaseType');
            if (MbrNombre <> '') and (MbrBase <> '') and (MbrBase <> 'STRUCT') then
            begin
              Mbr.Nombre := MbrNombre;
              Mbr.Tipo := MbrBase;
              Mbr.OffsetChannel := ExtraerAtributoXML(MbrAttrs, 'OffsetChannel');
              Mbr.OffsetBit := ExtraerAtributoXML(MbrAttrs, 'OffsetBit');
              Mbr.Comentario := DecodificarXML(ExtraerAtributoXML(MbrAttrs, 'Comment'));
              MbrList.Add(Mbr);
            end;
            MMbr := MMbr.NextMatch;
          end;
          DUT.Miembros := MbrList.ToArray;
        finally
          MbrList.Free;
        end;
        if Length(DUT.Miembros) > 0 then
          DUTs.Add(Nombre, DUT);
      end;
    end;
    M := M.NextMatch;
  end;
end;

// ===========================================================================
// EXTRAER CONFIGURACION PLC
// ===========================================================================

procedure ExtraerConfigPLC(const Contenido, NombreArchivo: string; var Config: TPLCConfig);
var
  M: TMatch;
begin
  if ContainsText(Contenido, 'SetUnit ') then
  begin
    M := TRegEx.Match(Contenido, 'SetUnit\s+([^"]+)"', [roIgnoreCase]);
    if M.Success then
    begin
      Config.Modelo := Trim(M.Groups[1].Value);
      if ContainsText(Config.Modelo, ' Ver.') then
      begin
        Config.Version := Copy(Config.Modelo, Pos('Ver.', Config.Modelo) + 5, MaxInt);
        Config.Modelo := Trim(Copy(Config.Modelo, 1, Pos(' Ver.', Config.Modelo) - 1));
      end;
    end;
  end;
  if ContainsText(Contenido, 'NexCpuEipTcpIp') then
  begin
    // El NX5xx tiene doble puerto: ...IPAddressSettingPort1IPAddress / Port2...
    // Los modelos antiguos (NJ, NX1P) usan ...IPAddressSettingIPAddress (sin puerto).
    // Se ignora ...IPAddressInternalSetting... (red interna del backplane).
    M := TRegEx.Match(Contenido,
      'IPAddressSetting(?:Port(\d+))?IPAddress>\s*<CurrentValue>([^<]*)</CurrentValue>',
      [roSingleLine, roIgnoreCase]);
    while M.Success do
    begin
      if Trim(M.Groups[2].Value) <> '' then
      begin
        if Config.IP <> '' then
          Config.IP := Config.IP + ' / ';
        if M.Groups[1].Value <> '' then
          Config.IP := Config.IP + M.Groups[2].Value + ' (Port' + M.Groups[1].Value + ')'
        else
          Config.IP := Config.IP + M.Groups[2].Value;
      end;
      M := M.NextMatch;
    end;
    M := TRegEx.Match(Contenido, 'SubnetMask.*?<CurrentValue>([^<]+)</CurrentValue>', [roSingleLine, roIgnoreCase]);
    if M.Success then
      Config.Mascara := M.Groups[1].Value;
    M := TRegEx.Match(Contenido, 'DefaultGateway.*?<CurrentValue>([^<]+)</CurrentValue>', [roSingleLine, roIgnoreCase]);
    if M.Success and (M.Groups[1].Value <> '') then
      Config.Gateway := M.Groups[1].Value;
  end;
  if ContainsText(Contenido, 'TaskExecutionCondition') then
  begin
    M := TRegEx.Match(Contenido, 'TaskExecutionCondition="(\d+)"', []);
    if M.Success then
      Config.TaskPeriodo := M.Groups[1].Value + ' us';
    M := TRegEx.Match(Contenido, 'ExecutionPriority="(\d+)"', []);
    if M.Success then
      Config.TaskPrioridad := M.Groups[1].Value;
    M := TRegEx.Match(Contenido, 'CycleTimeOverDetection="(\w+)"', []);
    if M.Success then
      Config.CycleOverrun := M.Groups[1].Value;
    M := TRegEx.Match(Contenido, 'TimeOutValue="(\d+)"', []);
    if M.Success then
      Config.Timeout := M.Groups[1].Value + ' ms';
    M := TRegEx.Match(Contenido, 'ProgramName="([^"]*)"', []);
    if M.Success then
      Config.ProgramaAsociado := M.Groups[1].Value;
  end;
  if ContainsText(Contenido, '<SolutionModel>') then
  begin
    M := TRegEx.Match(Contenido, '<Author>([^<]+)</Author>', []);
    if M.Success then
      Config.Autor := M.Groups[1].Value;
    M := TRegEx.Match(Contenido, '<DateCreated>([^<]+)</DateCreated>', []);
    if M.Success then
      Config.FechaCreacion := Copy(M.Groups[1].Value, 1, 19);
    M := TRegEx.Match(Contenido, '<DateModified>([^<]+)</DateModified>', []);
    if M.Success then
      Config.FechaModificacion := Copy(M.Groups[1].Value, 1, 19);
    M := TRegEx.Match(Contenido, '<PL>([^<]+)</PL>', []);
    if M.Success then
      Config.Idioma := M.Groups[1].Value;
  end;
  if ContainsText(Contenido, '<CompileVersion>') then
  begin
    M := TRegEx.Match(Contenido, '<CompileVersion>([^<]+)</CompileVersion>', []);
    if M.Success and (M.Groups[1].Value <> '0.0,0.0') then
      Config.CompileVersion := M.Groups[1].Value;
  end;
end;

// ===========================================================================
// EXTRAER INTERFACES COMPILADAS
// ===========================================================================

procedure ExtraerInterfacesCompiladas(Zip: TZipFile; const NombreZip: string; Interfaces: TDictionary<string, string>; LogCB: TLogCallback);
var
  InnerBytes: TBytes;
  InnerStream: TBytesStream;
  InnerZip: TZipFile;
  InnerNombres: TArray<string>;
  I: Integer;
  FichBytes: TBytes;
  Texto, NombrePOU: string;
  M: TMatch;
begin
  try
    Zip.Read(NombreZip, InnerBytes);
    InnerStream := TBytesStream.Create(InnerBytes);
    try
      InnerZip := TZipFile.Create;
      try
        InnerZip.Open(InnerStream, zmRead);
        InnerNombres := InnerZip.FileNames;
        for I := 0 to Length(InnerNombres) - 1 do
        begin
          if not EndsWithText(InnerNombres[I], '.cxif2') then
            Continue;
          InnerZip.Read(InnerNombres[I], FichBytes);
          Texto := TEncoding.UTF8.GetString(FichBytes);
          M := TRegEx.Match(Texto, '(FUNCTION_BLOCK|FUNCTION)\s+\{[^}]*\}\s+(\w+)', []);
          if M.Success then
          begin
            NombrePOU := M.Groups[2].Value;
            Interfaces.AddOrSetValue(NombrePOU, Trim(Texto));
          end;
        end;
        InnerZip.Close;
      finally
        InnerZip.Free;
      end;
    finally
      InnerStream.Free;
    end;
    if Assigned(LogCB) then
      LogCB(Format('  Interfaces compiladas (.cxif2): %d', [Interfaces.Count]));
  except
    on E: Exception do
      if Assigned(LogCB) then
        LogCB('  AVISO: No se pudo leer ZIP anidado: ' + E.Message);
  end;
end;

// ===========================================================================
// CLASIFICAR I/O
// ===========================================================================

function ClasificarIO(const V: TVarSysmac; out IO: TIOPoint): Boolean;
var
  Dir, Parte: string;
  P, P2: Integer;
begin
  Result := False;
  IO := Default(TIOPoint);
  Dir := V.DireccionRaw;
  if Dir = '' then
    Exit;
  IO.Variable := V.Variable;
  IO.Tipo := V.Tipo;
  IO.POU := V.POU;
  IO.Scope := V.Scope;
  IO.GUIDOrigen := V.GUIDOrigen;
  IO.DireccionFull := Dir;
  IO.Comentario := V.Comentario;
  if ContainsText(Dir, 'BuiltInIO://') then
  begin
    IO.Bus := 'BuiltInIO';
    P := Pos('://', Dir);
    Parte := Copy(Dir, P + 3, MaxInt);
    P2 := LastCharPos('/', Parte);
    if P2 > 0 then
    begin
      IO.Ubicacion := Copy(Parte, 1, P2 - 1);
      IO.CanalBit := Copy(Parte, P2 + 1, MaxInt);
    end
    else
    begin
      IO.Ubicacion := '';
      IO.CanalBit := Parte;
    end;
    P := Pos('#', IO.Ubicacion);
    if P > 0 then
      IO.Slot := Copy(IO.Ubicacion, P, MaxInt)
    else
      IO.Slot := '#0';
    if ContainsText(IO.CanalBit, 'Input') then
      IO.Categoria := catDI
    else
      IO.Categoria := catDO;
    IO.OrdenFisico := ExtraerNumero(IO.CanalBit);
    Result := True;
    Exit;
  end;
  if ContainsText(Dir, 'IOBus://') then
  begin
    IO.Bus := 'IOBus';
    P := Pos('://', Dir);
    Parte := Copy(Dir, P + 3, MaxInt);
    P2 := Pos('/', Parte);
    if P2 > 0 then
    begin
      IO.Ubicacion := Copy(Parte, 1, P2 - 1);
      IO.CanalBit := Copy(Parte, P2 + 1, MaxInt);
    end
    else
    begin
      IO.Ubicacion := Parte;
      IO.CanalBit := '';
    end;
    P := Pos('#', IO.Ubicacion);
    if P > 0 then
      IO.Slot := Copy(IO.Ubicacion, P, MaxInt)
    else
      IO.Slot := '';
    if ContainsText(IO.CanalBit, 'Output') then
    begin
      if ContainsText(IO.CanalBit, 'Analog') then
        IO.Categoria := catAO
      else
        IO.Categoria := catDO;
    end
    else
    begin
      if ContainsText(IO.CanalBit, 'Analog') then
        IO.Categoria := catAI
      else
        IO.Categoria := catDI;
    end;
    IO.OrdenFisico := ExtraerNumero(IO.CanalBit);
    Result := True;
    Exit;
  end;
  if StartsWithStr(Dir, '%') then
  begin
    IO.Bus := 'CJ';
    IO.Ubicacion := '';
    IO.Slot := '';
    IO.CanalBit := Dir;
    IO.Categoria := catMem;
    IO.OrdenFisico := ExtraerNumero(Dir);
    Result := True;
  end;
end;

// ===========================================================================
// GENERAR DECLARACIONES IEC 61131-3
// ===========================================================================

function GenerarDeclaraciones(const Vars: TArray<TPOUVar>): string;
var
  SL: TStringList;
  ScopeActual: string;
  I: Integer;
  PV: TPOUVar;
  Linea, ScopeHeader: string;
begin
  SL := TStringList.Create;
  try
    ScopeActual := '';
    for I := 0 to Length(Vars) - 1 do
    begin
      PV := Vars[I];
      if PV.Scope = 'RETURN' then Continue;
      if PV.ReadOnly and SameText(PV.Nombre, 'EN') then
        Continue;
      ScopeHeader := PV.Scope;
      if PV.Retentiva then ScopeHeader := ScopeHeader + ' RETAIN';
      if ScopeHeader <> ScopeActual then
      begin
        if ScopeActual <> '' then
          SL.Add('END_VAR');
        ScopeActual := ScopeHeader;
        SL.Add(ScopeHeader);
      end;
      Linea := Format('    %-28s : %s', [PV.Nombre, PV.Tipo]);
      if PV.ValorInicial <> '' then
        Linea := Linea + ' := ' + PV.ValorInicial;
      Linea := Linea + ';';
      if PV.Comentario <> '' then
        Linea := Linea + '  (* ' + PV.Comentario + ' *)';
      SL.Add(Linea);
    end;
    if ScopeActual <> '' then
      SL.Add('END_VAR');
    Result := SL.Text;
  finally
    SL.Free;
  end;
end;

// ===========================================================================
// GENERADORES DE FICHEROS DE SALIDA
// ===========================================================================

procedure GenerarCSV(const NombreArchivo: string; Variables: TList<TVarSysmac>; LogCB: TLogCallback);
var
  SL: TStringList;
  I: Integer;
  V: TVarSysmac;
begin
  SL := TStringList.Create;
  try
    SL.WriteBOM := True;
    SL.Add('Variable;Tipo;Puerto;RW;Comentario;DireccionHW;Scope;Retentiva;ValorInicial;POU;GUIDOrigen');
    for I := 0 to Variables.Count - 1 do
    begin
      V := Variables[I];
      SL.Add(Format('%s;%s;%s;%s;%s;%s;%s;%s;%s;%s;%s', [EscaparCSV(V.Variable), EscaparCSV(V.Tipo), EscaparCSV(V.Puerto), V.RW, EscaparCSV(V.Comentario), EscaparCSV(V.DireccionRaw), V.Scope,
        IfThen(V.Retentiva, 'SI', ''), EscaparCSV(V.ValorInicial), EscaparCSV(V.POU), EscaparCSV(V.GUIDOrigen)]));
    end;
    SL.SaveToFile(NombreArchivo, TEncoding.UTF8);
    if Assigned(LogCB) then
      LogCB(Format('  -> %s (%d variables)', [ExtractFileName(NombreArchivo), Variables.Count]));
  finally
    SL.Free;
  end;
end;

procedure GenerarCodigoFuente(const NombreArchivo: string; Variables: TList<TVarSysmac>; POUs: TList<TPOUInfo>; BloquesExtra: TStringList; LogCB: TLogCallback);
var
  SL: TStringList;
  I: Integer;
  V: TVarSysmac;
  POU: TPOUInfo;
  Flags, Decl: string;
begin
  SL := TStringList.Create;
  try
    SL.Add('================================================================');
    SL.Add('  EXTRACCION COMPLETA DE PROYECTO SYSMAC STUDIO');
    SL.Add('  Generado: ' + DateTimeToStr(Now));
    SL.Add('================================================================');
    SL.Add('');
    SL.Add('================================================================');
    SL.Add('  DECLARACIONES DE VARIABLES POR POU Y AMBITO');
    SL.Add('================================================================');
    SL.Add(Format('  %-28s %-28s %-30s %-8s %-30s %-10s %s', ['POU', 'VARIABLE', 'TIPO', 'R/W', 'DIRECCION', 'SCOPE', 'COMENTARIO']));
    SL.Add(StringOfChar('-', 150));
    for I := 0 to Variables.Count - 1 do
    begin
      V := Variables[I];
      Flags := '';
      if V.Retentiva then
        Flags := Flags + ' [RET]';
      if V.ValorInicial <> '' then
        Flags := Flags + ' IV=' + V.ValorInicial;
      SL.Add(Format('  %-28s %-28s %-30s %-8s %-30s %-10s %s%s', [V.POU, V.Variable, V.Tipo, V.RW, V.Puerto, V.Scope, V.Comentario, Flags]));
    end;
    SL.Add('');
    SL.Add('================================================================');
    SL.Add('  CODIGO FUENTE POR POU (con declaraciones IEC 61131-3)');
    SL.Add('================================================================');
    for I := 0 to POUs.Count - 1 do
    begin
      POU := POUs[I];
      if (POU.Codigo = '') and (POU.TipoPOU = 'GLOBAL') then
        Continue;
      SL.Add('');
      SL.Add(StringOfChar('=', 70));
      if POU.TipoPOU = 'FUNCTION' then
      begin
        if POU.TipoRetorno <> '' then
          SL.Add('FUNCTION ' + POU.Nombre + ' : ' + POU.TipoRetorno)
        else
          SL.Add('FUNCTION ' + POU.Nombre + ' (* Tipo de retorno no disponible *)');
      end
      else if POU.TipoPOU = 'FUNCTION_BLOCK' then
        SL.Add('FUNCTION_BLOCK ' + POU.Nombre)
      else if POU.TipoPOU = 'PROGRAM' then
        SL.Add('PROGRAM ' + POU.Nombre)
      else
        SL.Add('(* ' + POU.TipoPOU + ': ' + POU.Nombre + ' *)');
      SL.Add(StringOfChar('=', 70));
      Decl := GenerarDeclaraciones(POU.Variables);
      if Decl <> '' then
        SL.Add(Decl);
      if POU.Codigo <> '' then
      begin
        SL.Add('(* --- Codigo --- *)');
        SL.Add(POU.Codigo);
      end
      else
        SL.Add('(* Codigo en Ladder/FBD - ver Conexiones_FB.txt *)');
      if POU.TipoPOU = 'FUNCTION' then
        SL.Add('END_FUNCTION')
      else if POU.TipoPOU = 'FUNCTION_BLOCK' then
        SL.Add('END_FUNCTION_BLOCK')
      else if POU.TipoPOU = 'PROGRAM' then
        SL.Add('END_PROGRAM');
    end;
    if BloquesExtra.Count > 0 then
    begin
      SL.Add('');
      SL.Add('================================================================');
      SL.Add('  SECCIONES PROGRAMA (Ladder / InlineST)');
      SL.Add('================================================================');
      for I := 0 to BloquesExtra.Count - 1 do
      begin
        SL.Add('');
        SL.Add(BloquesExtra[I]);
      end;
    end;
    SL.SaveToFile(NombreArchivo, TEncoding.UTF8);
    if Assigned(LogCB) then
      LogCB(Format('  -> %s (%d POUs)', [ExtractFileName(NombreArchivo), POUs.Count]));
  finally
    SL.Free;
  end;
end;

procedure GenerarDUTs(const NombreArchivo: string; DUTs: TDictionary<string, TDUTInfo>; LogCB: TLogCallback);
var
  SL, Claves: TStringList;
  I, J: Integer;
  DUT: TDUTInfo;
  Key: string;
begin
  SL := TStringList.Create;
  Claves := TStringList.Create;
  try
    SL.Add('================================================================');
    SL.Add('  ESTRUCTURAS DE DATOS (DUTs / STRUCTs)');
    SL.Add('  Generado: ' + DateTimeToStr(Now));
    SL.Add('================================================================');
    SL.Add('');
    for Key in DUTs.Keys.ToArray do
      Claves.Add(Key);
    Claves.Sort;
    for I := 0 to Claves.Count - 1 do
    begin
      DUT := DUTs[Claves[I]];
      SL.Add('TYPE ' + DUT.Nombre + ' :');
      SL.Add('STRUCT');
      for J := 0 to Length(DUT.Miembros) - 1 do
        SL.Add(Format('    %-30s : %-12s  (* Offset: Ch=%s Bit=%s  %s *)', [DUT.Miembros[J].Nombre, DUT.Miembros[J].Tipo + ';', DUT.Miembros[J].OffsetChannel, DUT.Miembros[J].OffsetBit,
          DUT.Miembros[J].Comentario]));
      SL.Add('END_STRUCT');
      SL.Add('END_TYPE');
      SL.Add('');
    end;
    SL.SaveToFile(NombreArchivo, TEncoding.UTF8);
    if Assigned(LogCB) then
      LogCB(Format('  -> %s (%d estructuras)', [ExtractFileName(NombreArchivo), DUTs.Count]));
  finally
    Claves.Free;
    SL.Free;
  end;
end;

procedure GenerarMapaIO_TXT(const NombreArchivo: string; IOPoints: TList<TIOPoint>; LogCB: TLogCallback);
var
  SL: TStringList;
  I: Integer;
  IO: TIOPoint;
  CatActual: TIOCategoria;
  PrimerGrupo: Boolean;
  ContDI, ContDO, ContAI, ContAO, ContMem: Integer;
begin
  SL := TStringList.Create;
  try
    SL.Add('================================================================');
    SL.Add('  MAPA DE ENTRADAS / SALIDAS HARDWARE');
    SL.Add('  Generado: ' + DateTimeToStr(Now));
    SL.Add('================================================================');
    SL.Add('');
    ContDI := 0;
    ContDO := 0;
    ContAI := 0;
    ContAO := 0;
    ContMem := 0;
    for I := 0 to IOPoints.Count - 1 do
      case IOPoints[I].Categoria of
        catDI:
          Inc(ContDI);
        catDO:
          Inc(ContDO);
        catAI:
          Inc(ContAI);
        catAO:
          Inc(ContAO);
        catMem:
          Inc(ContMem);
      end;
    SL.Add(Format('  Resumen:  %d DI | %d DO | %d AI | %d AO | %d MEM', [ContDI, ContDO, ContAI, ContAO, ContMem]));
    SL.Add('  Recuentos de declaraciones con direccion; distintas declaraciones pueden referirse al mismo punto fisico.');
    SL.Add('');
    IOPoints.Sort(TComparer<TIOPoint>.Construct(
      function(const A, B: TIOPoint): Integer
      begin
        Result := Ord(A.Categoria) - Ord(B.Categoria);
        if Result = 0 then
          Result := CompareText(A.Ubicacion, B.Ubicacion);
        if Result = 0 then
          Result := A.OrdenFisico - B.OrdenFisico;
        if Result = 0 then Result := CompareText(A.POU, B.POU);
        if Result = 0 then Result := CompareText(A.Variable, B.Variable);
      end));
    CatActual := TIOCategoria(255);
    PrimerGrupo := True;
    for I := 0 to IOPoints.Count - 1 do
    begin
      IO := IOPoints[I];
      if IO.Categoria <> CatActual then
      begin
        if not PrimerGrupo then
          SL.Add('');
        PrimerGrupo := False;
        CatActual := IO.Categoria;
        SL.Add(StringOfChar('-', 120));
        SL.Add('  ' + NombreCategoria(CatActual));
        SL.Add(StringOfChar('-', 120));
        SL.Add(Format('  %-4s %-28s %-10s %-35s %s', ['#', 'VARIABLE', 'TIPO', 'DIRECCION HW', 'COMENTARIO']));
        SL.Add(StringOfChar('-', 120));
      end;
      SL.Add(Format('  %-4d %-28s %-10s %-35s %s [%s / %s]', [IO.OrdenFisico, IO.Variable, IO.Tipo, IO.CanalBit, IO.Comentario, IO.POU, IO.Scope]));
    end;
    SL.Add('');
    SL.SaveToFile(NombreArchivo, TEncoding.UTF8);
    if Assigned(LogCB) then
      LogCB(Format('  -> %s (%d puntos)', [ExtractFileName(NombreArchivo), IOPoints.Count]));
  finally
    SL.Free;
  end;
end;

procedure GenerarMapaIO_CSV(const NombreArchivo: string; IOPoints: TList<TIOPoint>; LogCB: TLogCallback);
var
  SL: TStringList;
  I: Integer;
  IO: TIOPoint;
begin
  SL := TStringList.Create;
  try
    SL.WriteBOM := True;
    SL.Add('Categoria;Variable;Tipo;Bus;Ubicacion;Slot;Canal_Bit;Direccion_Completa;Comentario;POU;Scope;GUIDOrigen');
    for I := 0 to IOPoints.Count - 1 do
    begin
      IO := IOPoints[I];
      SL.Add(Format('%s;%s;%s;%s;%s;%s;%s;%s;%s;%s;%s;%s', [NombreCategoriaCorto(IO.Categoria), EscaparCSV(IO.Variable), EscaparCSV(IO.Tipo), EscaparCSV(IO.Bus), EscaparCSV(IO.Ubicacion),
        EscaparCSV(IO.Slot), EscaparCSV(IO.CanalBit), EscaparCSV(IO.DireccionFull), EscaparCSV(IO.Comentario), EscaparCSV(IO.POU), EscaparCSV(IO.Scope), EscaparCSV(IO.GUIDOrigen)]));
    end;
    SL.SaveToFile(NombreArchivo, TEncoding.UTF8);
    if Assigned(LogCB) then
      LogCB(Format('  -> %s (%d puntos)', [ExtractFileName(NombreArchivo), IOPoints.Count]));
  finally
    SL.Free;
  end;
end;

procedure GenerarEstructuraPOUs(const NombreArchivo: string; POUs: TList<TPOUInfo>; LogCB: TLogCallback);
var
  SL: TStringList;
  I, J: Integer;
  POU: TPOUInfo;
  PV: TPOUVar;
  ScopeActual, Flags: string;
  ContIN, ContOUT, ContVAR, ContEXT, ContRET: Integer;
begin
  SL := TStringList.Create;
  try
    SL.Add('================================================================');
    SL.Add('  ESTRUCTURA DE POUs');
    SL.Add('  Generado: ' + DateTimeToStr(Now));
    SL.Add('================================================================');
    SL.Add('');
    SL.Add(Format('  Total POUs: %d', [POUs.Count]));
    SL.Add('');
    for I := 0 to POUs.Count - 1 do
    begin
      POU := POUs[I];
      ContIN := 0;
      ContOUT := 0;
      ContVAR := 0;
      ContEXT := 0;
      ContRET := 0;
      for J := 0 to Length(POU.Variables) - 1 do
      begin
        if POU.Variables[J].ReadOnly and SameText(POU.Variables[J].Nombre, 'EN') then
          Continue;
        if POU.Variables[J].Scope = 'VAR_INPUT' then
          Inc(ContIN)
        else if POU.Variables[J].Scope = 'VAR_OUTPUT' then
          Inc(ContOUT)
        else if POU.Variables[J].Scope = 'VAR_EXTERNAL' then
          Inc(ContEXT)
        else if POU.Variables[J].Scope = 'RETURN' then
          Inc(ContRET)
        else
          Inc(ContVAR);
      end;
      SL.Add(StringOfChar('=', 70));
      SL.Add(Format('  %s  [%s]', [POU.Nombre, POU.TipoPOU]));
      SL.Add(StringOfChar('-', 70));
      Flags := '';
      if ContIN > 0 then
        Flags := Flags + Format('VAR_INPUT:%d  ', [ContIN]);
      if ContOUT > 0 then
        Flags := Flags + Format('VAR_OUTPUT:%d  ', [ContOUT]);
      if ContVAR > 0 then
        Flags := Flags + Format('VAR:%d  ', [ContVAR]);
      if ContEXT > 0 then
        Flags := Flags + Format('VAR_EXTERNAL:%d  ', [ContEXT]);
      if ContRET > 0 then
        Flags := Flags + Format('RETURN:%d  ', [ContRET]);
      if Flags <> '' then
        SL.Add('  Variables: ' + Trim(Flags))
      else
        SL.Add('  Variables: (ninguna)');
      if POU.Codigo <> '' then
        SL.Add(Format('  Codigo ST: %d lineas', [Length(POU.Codigo.Split([#10]))]))
      else if Length(POU.Secciones) > 0 then
        SL.Add('  Secciones Ladder: ' + string.Join(', ', POU.Secciones))
      else
        SL.Add('  Codigo: (Ladder/FBD)');
      if POU.InterfazCompilada <> '' then
        SL.Add('  Interfaz compilada: SI (.cxif2)');
      SL.Add(StringOfChar('-', 70));
      ScopeActual := '';
      for J := 0 to Length(POU.Variables) - 1 do
      begin
        PV := POU.Variables[J];
        if PV.ReadOnly and SameText(PV.Nombre, 'EN') then
          Continue;
        if PV.Scope <> ScopeActual then
        begin
          ScopeActual := PV.Scope;
          SL.Add('');
          SL.Add('  ' + ScopeActual);
          SL.Add('  ' + StringOfChar('-', 100));
          SL.Add(Format('  %-28s %-28s %-12s %s', ['NOMBRE', 'TIPO', 'FLAGS', 'COMENTARIO']));
          SL.Add('  ' + StringOfChar('-', 100));
        end;
        Flags := '';
        if PV.Retentiva then
          Flags := 'RET ';
        if PV.ValorInicial <> '' then
          Flags := Flags + 'IV=' + PV.ValorInicial + ' ';
        SL.Add(Format('  %-28s %-28s %-12s %s', [PV.Nombre, PV.Tipo, Trim(Flags), PV.Comentario]));
      end;
      SL.Add('');
    end;
    SL.SaveToFile(NombreArchivo, TEncoding.UTF8);
    if Assigned(LogCB) then
      LogCB(Format('  -> %s (%d POUs)', [ExtractFileName(NombreArchivo), POUs.Count]));
  finally
    SL.Free;
  end;
end;

procedure GenerarConexionesFB(const NombreArchivo: string; Conexiones: TList<TFBConexion>; LogCB: TLogCallback);
var
  SL: TStringList;
  I: Integer;
  C: TFBConexion;
  FBActual: string;
begin
  SL := TStringList.Create;
  try
    SL.Add('================================================================');
    SL.Add('  CONEXIONES DE BLOQUES FUNCIONALES (LADDER/FBD)');
    SL.Add('  Generado: ' + DateTimeToStr(Now));
    SL.Add('================================================================');
    SL.Add('');
    FBActual := '';
    for I := 0 to Conexiones.Count - 1 do
    begin
      C := Conexiones[I];
      if C.NombreFB + C.Instancia <> FBActual then
      begin
        FBActual := C.NombreFB + C.Instancia;
        SL.Add('----------------------------------------------------------------');
        SL.Add(Format('  FB: %s  (instancia: %s)', [C.NombreFB, C.Instancia]));
        SL.Add(Format('  Seccion: %s', [C.SeccionOrigen]));
        SL.Add('----------------------------------------------------------------');
        SL.Add(Format('  %-5s %-30s %-30s %s', ['DIR', 'PIN', 'TIPO', 'VARIABLE']));
        SL.Add(StringOfChar('-', 100));
      end;
      if C.VarConectada <> '' then
        SL.Add(Format('  %-5s %-30s %-30s <- %s', [C.Direccion, C.PinNombre, C.TipoPin, C.VarConectada]))
      else
        SL.Add(Format('  %-5s %-30s %-30s    (sin conectar)', [C.Direccion, C.PinNombre, C.TipoPin]));
    end;
    SL.Add('');
    SL.SaveToFile(NombreArchivo, TEncoding.UTF8);
    if Assigned(LogCB) then
      LogCB(Format('  -> %s (%d conexiones)', [ExtractFileName(NombreArchivo), Conexiones.Count]));
  finally
    SL.Free;
  end;
end;

procedure GenerarConfigPLC(const NombreArchivo: string; const Config: TPLCConfig; LogCB: TLogCallback);
var
  SL: TStringList;
begin
  SL := TStringList.Create;
  try
    SL.Add('================================================================');
    SL.Add('  CONFIGURACION DEL PLC');
    SL.Add('  Generado: ' + DateTimeToStr(Now));
    SL.Add('================================================================');
    SL.Add('');
    SL.Add('  HARDWARE');
    SL.Add('  --------');
    SL.Add('  Modelo CPU:        ' + Config.Modelo);
    SL.Add('  Firmware:          ' + Config.Version);
    if Config.CompileVersion <> '' then
      SL.Add('  Version compilador: ' + Config.CompileVersion);
    SL.Add('');
    SL.Add('  RED');
    SL.Add('  ---');
    SL.Add('  Direccion IP:      ' + Config.IP);
    SL.Add('  Mascara subred:    ' + Config.Mascara);
    SL.Add('  Gateway:           ' + IfThen(Config.Gateway <> '', Config.Gateway, '(no configurado)'));
    SL.Add('');
    SL.Add('  TAREA PRINCIPAL');
    SL.Add('  ---------------');
    SL.Add('  Periodo:           ' + Config.TaskPeriodo);
    SL.Add('  Prioridad:         ' + Config.TaskPrioridad);
    SL.Add('  Sobretiempo:       ' + Config.CycleOverrun);
    SL.Add('  Timeout:           ' + Config.Timeout);
    SL.Add('  Programa:          ' + Config.ProgramaAsociado);
    SL.Add('');
    SL.Add('  PROYECTO');
    SL.Add('  --------');
    SL.Add('  Autor:             ' + Config.Autor);
    SL.Add('  Fecha creacion:    ' + Config.FechaCreacion);
    SL.Add('  Ultima modific.:   ' + Config.FechaModificacion);
    SL.Add('  Idioma:            ' + Config.Idioma);
    SL.Add('');
    SL.SaveToFile(NombreArchivo, TEncoding.UTF8);
    if Assigned(LogCB) then
      LogCB(Format('  -> %s', [ExtractFileName(NombreArchivo)]));
  finally
    SL.Free;
  end;
end;

// ===========================================================================
// ELIMINAR DUPLICADOS
// ===========================================================================

function PuntuarVariable(const V: TVarSysmac): Integer;
begin
  Result := 0;
  if V.Comentario <> '' then
    Inc(Result, 4);
  if V.DireccionRaw <> '' then
    Inc(Result, 2);
  if V.Tipo <> 'BOOL' then
    Inc(Result, 1);
  if V.ValorInicial <> '' then
    Inc(Result, 1);
  if V.Retentiva then
    Inc(Result, 1);
end;

procedure EliminarDuplicados(Variables: TList<TVarSysmac>; LogCB: TLogCallback);
var
  Vistos: TDictionary<string, Integer>;
  I, IdxExist: Integer;
  Clave: string;
  Unicas: TList<TVarSysmac>;
  Principal, Secundaria: TVarSysmac;
begin
  Vistos := TDictionary<string, Integer>.Create;
  Unicas := TList<TVarSysmac>.Create;
  try
    for I := 0 to Variables.Count - 1 do
    begin
      Clave := UpperCase(Variables[I].GUIDOrigen + '|' + Variables[I].POU + '|' + Variables[I].Scope + '|' + Variables[I].Variable);
      if Vistos.TryGetValue(Clave, IdxExist) then
      begin
        Principal := Unicas[IdxExist];
        Secundaria := Variables[I];
        if Assigned(LogCB) and
          ((not SameText(Principal.Tipo, Secundaria.Tipo)) or
           ((Principal.DireccionRaw <> '') and (Secundaria.DireccionRaw <> '') and
            (Principal.DireccionRaw <> Secundaria.DireccionRaw)) or
           ((Principal.ValorInicial <> '') and (Secundaria.ValorInicial <> '') and
            (Principal.ValorInicial <> Secundaria.ValorInicial)) or
           (Principal.Retentiva <> Secundaria.Retentiva) or
           (Principal.ReadOnly <> Secundaria.ReadOnly)) then
          LogCB('  AVISO: Declaraciones duplicadas incompatibles: ' + Principal.POU + '.' + Principal.Variable + ' [' + Principal.Scope + ']');
        if PuntuarVariable(Variables[I]) > PuntuarVariable(Unicas[IdxExist]) then
        begin
          Principal := Variables[I];
          Secundaria := Unicas[IdxExist];
        end;
        if Principal.Comentario = '' then Principal.Comentario := Secundaria.Comentario;
        if Principal.DireccionRaw = '' then
        begin
          Principal.DireccionRaw := Secundaria.DireccionRaw;
          Principal.Puerto := Secundaria.Puerto;
          Principal.RW := Secundaria.RW;
        end;
        if Principal.ValorInicial = '' then Principal.ValorInicial := Secundaria.ValorInicial;
        if Principal.Orden < 0 then Principal.Orden := Secundaria.Orden;
        Unicas[IdxExist] := Principal;
      end
      else
      begin
        Vistos.Add(Clave, Unicas.Count);
        Unicas.Add(Variables[I]);
      end;
    end;
    Variables.Clear;
    Variables.AddRange(Unicas);
  finally
    Unicas.Free;
    Vistos.Free;
  end;
end;

// ===========================================================================
// PROCEDIMIENTO PRINCIPAL
// ===========================================================================

procedure ExtraerDatosSysmac(const ArchivoSmc2, CarpetaSalida: string; Opciones: TOpcionesExtraccion; var Resultado: TResultadoExtraccion; LogCB: TLogCallback; ProgCB:
  TProgressCallback);
var
  Zip: TZipFile;
  Variables: TList<TVarSysmac>;
  IOPoints: TList<TIOPoint>;
  DUTs: TDictionary<string, TDUTInfo>;
  BloquesExtra: TStringList;
  POUs: TList<TPOUInfo>;
  Conexiones: TList<TFBConexion>;
  Config: TPLCConfig;
  OEMMap: TDictionary<string, TOEMEntry>;
  Interfaces: TDictionary<string, string>;
  VarsMap: TDictionary<string, TArray<TPOUVar>>;
  POUMap: TDictionary<string, TPOUInfo>;
  SeccionesMap: TDictionary<string, TStringList>;
  Fuentes: TList<TSeccionFuente>;
  Avisos: TList<string>;
  Nombres: TArray<string>;
  I, J, K, PrimerInline: Integer;
  NombreArchivo, GUID: string;
  Bytes: TBytes;
  Contenido, LineaLimpia: string;
  LineasContenido: TStringList;
  VarRec: TVarSysmac;
  IOTemp: TIOPoint;
  Salida, ArchivoNormalizado: string;
  POUVars: TArray<TPOUVar>;
  CodigoST, SeccionNombre, NombrePOU: string;
  EsSLWD, EsJSON, EsST, EsXMLConfig: Boolean;
  OEMEntry: TOEMEntry;
  POUInfo: TPOUInfo;
  Key: string;
  ListaSecciones: TStringList;
  FicheroSalida: string;
  Fuente: TSeccionFuente;
  Log: TLogCallback;

  procedure Prog(P: Integer);
  begin
    if Assigned(ProgCB) then
      ProgCB(P);
  end;

begin
  Resultado := Default(TResultadoExtraccion);
  Resultado.FicherosGenerados := TStringList.Create;
  Config := Default(TPLCConfig);
  ArchivoNormalizado := ExpandFileName(StringReplace(ArchivoSmc2, '/', PathDelim, [rfReplaceAll]));

  Salida := IncludeTrailingPathDelimiter(ExpandFileName(
    StringReplace(CarpetaSalida, '/', PathDelim, [rfReplaceAll])));
  Avisos := TList<string>.Create;
  Fuentes := TList<TSeccionFuente>.Create;
  Variables := TList<TVarSysmac>.Create;
  IOPoints := TList<TIOPoint>.Create;
  DUTs := TDictionary<string, TDUTInfo>.Create;
  BloquesExtra := TStringList.Create;
  POUs := TList<TPOUInfo>.Create;
  Conexiones := TList<TFBConexion>.Create;
  OEMMap := TDictionary<string, TOEMEntry>.Create;
  Interfaces := TDictionary<string, string>.Create;
  VarsMap := TDictionary<string, TArray<TPOUVar>>.Create;
  POUMap := TDictionary<string, TPOUInfo>.Create;
  SeccionesMap := TDictionary<string, TStringList>.Create;
  Zip := TZipFile.Create;
  LineasContenido := TStringList.Create;
  try
    try
    Log := procedure(const Msg: string)
      begin
        if StartsWithStr(Trim(Msg), 'AVISO:') then Avisos.Add(Trim(Msg));
        if Assigned(LogCB) then LogCB(Msg);
      end;
    if not ForceDirectories(Salida) then
      raise EInOutError.Create('No se puede crear la carpeta de salida: ' + Salida);
    Log('Iniciando extraccion de: ' + ExtractFileName(ArchivoNormalizado));
    Prog(0);
    try
      Zip.Open(ArchivoNormalizado, zmRead);
    except
      on E: Exception do
      begin
        Resultado.MensajeError := 'Archivo danado o no es ZIP: ' + E.Message;
        Exit;
      end;
    end;

    Nombres := Zip.FileNames;

    // ====== FASE 0: OEM + Metadatos ======
    Log('');
    Log('Fase 0: Leyendo metadatos del proyecto...');
    Prog(5);
    for I := 0 to Length(Nombres) - 1 do
    begin
      NombreArchivo := Nombres[I];
      if EndsWithText(NombreArchivo, '.oem') then
      begin
        Zip.Read(NombreArchivo, Bytes);
        Contenido := TEncoding.UTF8.GetString(Bytes);
        ParsearOEM(Contenido, OEMMap);
        Log(Format('  OEM: %d entidades mapeadas', [OEMMap.Count]));
        ExtraerConfigPLC(Contenido, NombreArchivo, Config);
      end;
      if EndsWithText(NombreArchivo, '.manifest') then
      begin
        Zip.Read(NombreArchivo, Bytes);
        ExtraerConfigPLC(TEncoding.UTF8.GetString(Bytes), NombreArchivo, Config);
      end;
      if EndsWithText(NombreArchivo, '.NexBuildResults') then
      begin
        Zip.Read(NombreArchivo, Bytes);
        ExtraerConfigPLC(TEncoding.UTF8.GetString(Bytes), NombreArchivo, Config);
      end;
      if EndsWithText(NombreArchivo, '.zip') then
        ExtraerInterfacesCompiladas(Zip, NombreArchivo, Interfaces, Log);
    end;

    // Mostrar mapeo OEM
    for Key in OEMMap.Keys.ToArray do
    begin
      OEMEntry := OEMMap[Key];
      if (OEMEntry.Rol = 'VARS') or (OEMEntry.Rol = 'CODE') then
        Log(Format('  %s %-8s -> %s [%s]', [Copy(Key, 1, 8), OEMEntry.Rol, OEMEntry.POUNombre, OEMEntry.POUTipo]));
    end;

    // ====== FASE 1: Extraer datos ======
    Log('');
    Log('Fase 1: Extrayendo datos...');
    Prog(15);
    for I := 0 to Length(Nombres) - 1 do
    begin
      NombreArchivo := Nombres[I];
      if not EndsWithText(NombreArchivo, '.xml') then
        Continue;
      if Length(Nombres) > 0 then
        Prog(15 + (I * 40) div Length(Nombres));

      try
        Zip.Read(NombreArchivo, Bytes);
        Contenido := TEncoding.UTF8.GetString(Bytes);
        if (Contenido <> '') and (Contenido[1] = #$FEFF) then Delete(Contenido, 1, 1);
        GUID := ExtraerGUIDDeFichero(NombreArchivo);
        OEMEntry := Default(TOEMEntry);
        OEMMap.TryGetValue(GUID, OEMEntry);
        Fuente := Default(TSeccionFuente);
        Fuente.GUID := GUID;
        Fuente.ArchivoOrigen := NombreArchivo;
        Fuente.POU := OEMEntry.POUNombre;
        if Fuente.POU = '' then Fuente.POU := 'POU_' + Copy(GUID, 1, 8);
        Fuente.Nombre := OEMEntry.SeccionNombre;
        Fuente.Orden := OEMEntry.Orden;
        EsSLWD := ContainsText(Copy(Contenido, 1, 30), '[SLWD');
        EsJSON := StartsWithStr(Trim(Contenido), '{') and
          (ContainsText(Contenido, '"CLs"') or (OEMEntry.Rol = 'CODE'));
        EsST := ContainsText(Contenido, '<StructuredTextModel');
        EsXMLConfig := ContainsText(Contenido, 'NexCpuEipTcpIp') or ContainsText(Contenido, 'TaskExecutionCondition') or ContainsText(Contenido, '<SolutionModel>');

        if EsSLWD then
        begin
          ParsearSLWD(Contenido, POUVars);
          K := 0;
          LineasContenido.Text := Contenido;
          for J := 0 to LineasContenido.Count - 1 do
          begin
            LineaLimpia := Trim(LineasContenido[J]);
            if StartsWithStr(LineaLimpia, '++D=') then
              if ParsearLineaDatos(LineaLimpia, VarRec) then
              begin
                VarRec.POU := Fuente.POU;
                VarRec.GUIDOrigen := GUID;
                VarRec.ArchivoOrigen := NombreArchivo;
                if K < Length(POUVars) then VarRec.Scope := POUVars[K].Scope;
                Inc(K);
                Variables.Add(VarRec);
              end;
          end;
          if Length(POUVars) > 0 then
            VarsMap.AddOrSetValue(GUID, POUVars);
        end;

        if EsST then
        begin
          CodigoST := ExtraerCodigoSTTexto(Contenido);
          if Trim(CodigoST) <> '' then
          begin
            Fuente.Lenguaje := 'ST';
            Fuente.Codigo := CodigoST;
            Fuentes.Add(Fuente);
          end;
        end;

        if EsJSON then
        begin
          SeccionNombre := GUID;
          if OEMMap.TryGetValue(GUID, OEMEntry) then
          begin
            if OEMEntry.SeccionNombre <> '' then
              SeccionNombre := OEMEntry.POUNombre + '/' + OEMEntry.SeccionNombre
            else
              SeccionNombre := OEMEntry.POUNombre;
          end;
          Fuente.Lenguaje := 'Ladder/FBD';
          Fuente.Codigo := Contenido;
          Fuentes.Add(Fuente);
          PrimerInline := BloquesExtra.Count;
          ExtraerLadderJSON(Contenido, BloquesExtra, Conexiones, SeccionNombre);
          for K := PrimerInline to BloquesExtra.Count - 1 do
          begin
            Fuente.Lenguaje := 'InlineST';
            Fuente.IndiceInline := K - PrimerInline + 1;
            Fuente.GUID := GUID + '#inline:' + IntToStr(K - PrimerInline + 1);
            Fuente.Codigo := Copy(BloquesExtra[K], Pos(sLineBreak, BloquesExtra[K]) + Length(sLineBreak), MaxInt);
            Fuentes.Add(Fuente);
          end;
        end;

        if ContainsText(Contenido, 'BaseType="STRUCT"') then
          ExtraerDUTs(Contenido, DUTs);
        if EsXMLConfig then
          ExtraerConfigPLC(Contenido, NombreArchivo, Config);
      except
        on E: Exception do
          Log(Format('  AVISO: Error leyendo %s: %s', [NombreArchivo, E.Message]));
      end;
    end;
    Zip.Close;

    // ====== FASE 2: Construir POUs ======
    Log('');
    Log('Fase 2: Construyendo POUs...');
    Prog(60);

    for Key in OEMMap.Keys.ToArray do
    begin
      OEMEntry := OEMMap[Key];
      if (OEMEntry.Rol = 'POU') and not POUMap.ContainsKey(OEMEntry.POUNombre) then
      begin
        POUInfo := Default(TPOUInfo);
        POUInfo.Nombre := OEMEntry.POUNombre;
        POUInfo.TipoPOU := OEMEntry.POUTipo;
        POUMap.Add(POUInfo.Nombre, POUInfo);
      end
      else if OEMEntry.Rol = 'POU' then
        Log('  AVISO: Nombre de POU repetido en OEM: ' + OEMEntry.POUNombre + '. Revisar proyectos con varios controladores o espacios de nombres.');
    end;

    for I := 0 to Length(Nombres) - 1 do
    begin
      if not EndsWithText(Nombres[I], '.xml') then Continue;
      Key := ExtraerGUIDDeFichero(Nombres[I]);
      if not VarsMap.TryGetValue(Key, POUVars) then Continue;
      if OEMMap.TryGetValue(Key, OEMEntry) then
      begin
        NombrePOU := OEMEntry.POUNombre;
        if not POUMap.ContainsKey(NombrePOU) then
        begin
          POUInfo := Default(TPOUInfo);
          POUInfo.Nombre := NombrePOU;
          POUInfo.TipoPOU := OEMEntry.POUTipo;
          POUMap.Add(NombrePOU, POUInfo);
        end;
        POUInfo := POUMap[NombrePOU];
        POUInfo.Variables := POUInfo.Variables + POUVars;
        for J := 0 to Length(POUVars) - 1 do
          if POUVars[J].Scope = 'RETURN' then POUInfo.TipoRetorno := POUVars[J].Tipo;
        POUMap[NombrePOU] := POUInfo;
      end
      else
      begin
        NombrePOU := 'POU_' + Copy(Key, 1, 8);
        POUInfo := Default(TPOUInfo);
        POUInfo.Nombre := NombrePOU;
        POUInfo.TipoPOU := 'UNKNOWN';
        POUInfo.Variables := POUVars;
        POUMap.AddOrSetValue(NombrePOU, POUInfo);
        Log('  AVISO: Variables sin correspondencia OEM: ' + Key);
      end;
      Log(Format('  VARS %s -> %s (%d vars)', [Copy(Key, 1, 8), NombrePOU, Length(POUVars)]));
    end;

    Fuentes.Sort(TComparer<TSeccionFuente>.Construct(
      function(const A, B: TSeccionFuente): Integer
      begin
        Result := A.Orden - B.Orden;
        if Result = 0 then Result := CompareText(A.ArchivoOrigen, B.ArchivoOrigen);
        if Result = 0 then Result := A.IndiceInline - B.IndiceInline;
      end));
    for I := 0 to Fuentes.Count - 1 do
    begin
      Fuente := Fuentes[I];
      if Fuente.Lenguaje <> 'ST' then Continue;
      Key := Fuente.GUID;
      CodigoST := Fuente.Codigo;
      if not OEMMap.TryGetValue(Key, OEMEntry) then
      begin
        OEMEntry := Default(TOEMEntry);
        OEMEntry.POUNombre := Fuente.POU;
        OEMEntry.POUTipo := 'UNKNOWN';
        Log('  AVISO: Codigo ST sin correspondencia OEM: ' + Key);
      end;
      NombrePOU := OEMEntry.POUNombre;
        if POUMap.ContainsKey(NombrePOU) then
        begin
          POUInfo := POUMap[NombrePOU];
          if POUInfo.Codigo <> '' then
            POUInfo.Codigo := POUInfo.Codigo + sLineBreak + sLineBreak +
              '(* Seccion: ' + Fuente.Nombre + ' | GUID: ' + Key + ' *)' + sLineBreak + CodigoST
          else
            POUInfo.Codigo := '(* Seccion: ' + Fuente.Nombre + ' | GUID: ' + Key + ' *)' + sLineBreak + CodigoST;
          POUMap[NombrePOU] := POUInfo;
        end
        else
        begin
          POUInfo := Default(TPOUInfo);
          POUInfo.Nombre := NombrePOU;
          POUInfo.TipoPOU := OEMEntry.POUTipo;
          POUInfo.Codigo := '(* Seccion: ' + Fuente.Nombre + ' | GUID: ' + Key + ' *)' + sLineBreak + CodigoST;
          POUMap.Add(NombrePOU, POUInfo);
        end;
      Log(Format('  CODE %s -> %s (%d chars)', [Copy(Key, 1, 8), NombrePOU, Length(CodigoST)]));
    end;

    for Key in OEMMap.Keys.ToArray do
    begin
      OEMEntry := OEMMap[Key];
      if (OEMEntry.Rol = 'CODE') and (OEMEntry.SeccionNombre <> '') and (OEMEntry.SeccionNombre <> 'Cuerpo del programa') then
      begin
        if not SeccionesMap.ContainsKey(OEMEntry.POUNombre) then
          SeccionesMap.Add(OEMEntry.POUNombre, TStringList.Create);
        ListaSecciones := SeccionesMap[OEMEntry.POUNombre];
        if ListaSecciones.IndexOf(OEMEntry.SeccionNombre) < 0 then
          ListaSecciones.Add(OEMEntry.SeccionNombre);
      end;
    end;

    for Key in POUMap.Keys.ToArray do
    begin
      POUInfo := POUMap[Key];
      if Interfaces.ContainsKey(Key) then
        POUInfo.InterfazCompilada := Interfaces[Key];
      if SeccionesMap.ContainsKey(Key) then
      begin
        ListaSecciones := SeccionesMap[Key];
        SetLength(POUInfo.Secciones, ListaSecciones.Count);
        for J := 0 to ListaSecciones.Count - 1 do
          POUInfo.Secciones[J] := ListaSecciones[J];
      end;
      POUMap[Key] := POUInfo;
    end;

    for Key in POUMap.Keys.ToArray do
      POUs.Add(POUMap[Key]);

    // ====== POST-PROCESADO ======
    Prog(75);
    EliminarDuplicados(Variables, Log);
    for I := 0 to Variables.Count - 1 do
      if ClasificarIO(Variables[I], IOTemp) then
        IOPoints.Add(IOTemp);

    Variables.Sort(TComparer<TVarSysmac>.Construct(
      function(const A, B: TVarSysmac): Integer
      begin
        Result := CompareText(A.POU, B.POU);
        if Result = 0 then Result := CompareText(A.Scope, B.Scope);
        if Result = 0 then Result := CompareText(A.Variable, B.Variable);
        if Result = 0 then Result := CompareText(A.GUIDOrigen, B.GUIDOrigen);
      end));
    POUs.Sort(TComparer<TPOUInfo>.Construct(
      function(const A, B: TPOUInfo): Integer
      begin
        Result := CompareText(A.TipoPOU, B.TipoPOU);
        if Result = 0 then
          Result := CompareText(A.Nombre, B.Nombre);
      end));

    // ====== GENERAR FICHEROS ======
    Log('');
    Log('Generando ficheros de salida...');
    Prog(80);

    if (Variables.Count = 0) and (Fuentes.Count = 0) and (DUTs.Count = 0) and
      (OEMMap.Count = 0) and (Config.Modelo = '') then
      raise EConvertError.Create('El ZIP no contiene datos Sysmac reconocibles');

    if Opciones.GenVariablesCSV then
    begin
      FicheroSalida := Salida + 'Variables_Sysmac.csv';
      GenerarCSV(FicheroSalida, Variables, LogCB);
      Resultado.FicherosGenerados.Add(FicheroSalida);
    end;
    if Opciones.GenCodigoFuente then
    begin
      FicheroSalida := Salida + 'Codigo_Fuente_Completo.txt';
      GenerarCodigoFuente(FicheroSalida, Variables, POUs, BloquesExtra, LogCB);
      Resultado.FicherosGenerados.Add(FicheroSalida);
    end;
    if Opciones.GenEstructurasDatos then
    begin
      FicheroSalida := Salida + 'Estructuras_Datos.txt';
      GenerarDUTs(FicheroSalida, DUTs, LogCB);
      Resultado.FicherosGenerados.Add(FicheroSalida);
    end;
    if Opciones.GenMapaIO_TXT then
    begin
      FicheroSalida := Salida + 'Mapa_IO_Hardware.txt';
      GenerarMapaIO_TXT(FicheroSalida, IOPoints, LogCB);
      Resultado.FicherosGenerados.Add(FicheroSalida);
    end;
    if Opciones.GenMapaIO_CSV then
    begin
      FicheroSalida := Salida + 'Mapa_IO_Hardware.csv';
      GenerarMapaIO_CSV(FicheroSalida, IOPoints, LogCB);
      Resultado.FicherosGenerados.Add(FicheroSalida);
    end;
    if Opciones.GenEstructuraPOUs then
    begin
      FicheroSalida := Salida + 'Estructura_POUs.txt';
      GenerarEstructuraPOUs(FicheroSalida, POUs, LogCB);
      Resultado.FicherosGenerados.Add(FicheroSalida);
    end;
    if Opciones.GenConexionesFB then
    begin
      FicheroSalida := Salida + 'Conexiones_FB.txt';
      GenerarConexionesFB(FicheroSalida, Conexiones, LogCB);
      Resultado.FicherosGenerados.Add(FicheroSalida);
    end;
    if Opciones.GenConfigPLC then
    begin
      FicheroSalida := Salida + 'Configuracion_PLC.txt';
      GenerarConfigPLC(FicheroSalida, Config, LogCB);
      Resultado.FicherosGenerados.Add(FicheroSalida);
    end;

    if Opciones.GenAnalisis then
      GenerarPaqueteAnalisis(ArchivoNormalizado, Salida, Variables, POUs, Fuentes, Conexiones,
        DUTs, Config, Avisos.ToArray, Resultado.FicherosGenerados);
    Prog(100);
    Resultado.NumVariables := Variables.Count;
    Resultado.NumDUTs := DUTs.Count;
    Resultado.NumIO := IOPoints.Count;
    Resultado.NumPOUs := POUs.Count;
    Resultado.NumConexiones := Conexiones.Count;
    Resultado.NumInterfaces := Interfaces.Count;
    Resultado.Config := Config;
    Resultado.Exito := True;

    Log('');
    Log(Format('Extraccion completada: %d vars | %d DUTs | %d E/S | %d POUs | %d conex | %d interfaces', [Variables.Count, DUTs.Count, IOPoints.Count, POUs.Count, Conexiones.Count,
      Interfaces.Count]));
    except
      on E: Exception do
      begin
        Resultado.Exito := False;
        Resultado.MensajeError := E.ClassName + ': ' + E.Message;
      end;
    end;
  finally
    Resultado.Avisos := Avisos.ToArray;
    Resultado.Parcial := Avisos.Count > 0;
    Avisos.Free;
    Fuentes.Free;
    for Key in SeccionesMap.Keys.ToArray do
      SeccionesMap[Key].Free;
    SeccionesMap.Free;
    POUMap.Free;
    VarsMap.Free;
    LineasContenido.Free;
    Interfaces.Free;
    OEMMap.Free;
    Zip.Free;
    Conexiones.Free;
    POUs.Free;
    DUTs.Free;
    BloquesExtra.Free;
    IOPoints.Free;
    Variables.Free;
  end;
end;

end.

