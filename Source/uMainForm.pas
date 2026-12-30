unit uMainForm;

interface

uses
  Winapi.Windows, Winapi.Messages, Winapi.ShellAPI, System.SysUtils, System.Classes, System.Diagnostics, System.UITypes, Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls,
  Vcl.ComCtrls, Vcl.ExtCtrls, Vcl.FileCtrl,System.IOUtils, uSysmacExtractor;

type
  TfrmMain = class(TForm)
    pnlTop: TPanel;
    lblArchivo: TLabel;
    lblCarpeta: TLabel;
    edtArchivo: TEdit;
    btnExaminar: TButton;
    edtCarpeta: TEdit;
    btnCarpeta: TButton;
    btnExtraer: TButton;
    btnAbrirCarpeta: TButton;
    ProgressBar: TProgressBar;
    pnlOpciones: TPanel;
    gbOpciones: TGroupBox;
    chkVariablesCSV: TCheckBox;
    chkCodigoFuente: TCheckBox;
    chkEstructurasDatos: TCheckBox;
    chkMapaIO: TCheckBox;
    chkEstructuraPOUs: TCheckBox;
    chkConexionesFB: TCheckBox;
    chkConfigPLC: TCheckBox;
    chkSelTodos: TCheckBox;
    memoLog: TMemo;
    StatusBar: TStatusBar;
    dlgAbrir: TOpenDialog;
    chkCreaCarpeta: TCheckBox;
    chkAnalisis: TCheckBox;
    procedure chkCreaCarpetaClick(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure btnExaminarClick(Sender: TObject);
    procedure btnCarpetaClick(Sender: TObject);
    procedure btnExtraerClick(Sender: TObject);
    procedure btnAbrirCarpetaClick(Sender: TObject);
    procedure chkSelTodosClick(Sender: TObject);
  private
    FExtrayendo: Boolean;
    FCarpetaSalida: string;
    FResultado: TResultadoExtraccion;
    procedure Log(const Msg: string);
    procedure SetProgreso(Valor: Integer);
    procedure HabilitarControles(Hab: Boolean);
    function ObtenerOpciones: TOpcionesExtraccion;
    procedure EjecutarExtraccion;
    procedure MostrarResumen;
    procedure AceptarDragDrop(var Msg: TWMDropFiles); message WM_DROPFILES;
    procedure CargarArchivo(const Ruta: string);
  public
  end;

var
  frmMain: TfrmMain;

implementation

{$R *.dfm}

{ TfrmMain }

procedure TfrmMain.FormCreate(Sender: TObject);
begin
  FExtrayendo := False;
  FCarpetaSalida := '';
  DragAcceptFiles(Handle, True);
  memoLog.Lines.Add('ExtraerSysmac v2.3 - Extractor y analisis de proyectos Sysmac Studio');
  memoLog.Lines.Add('Resolucion OEM determinista + Interfaces compiladas (.cxif2)');
  memoLog.Lines.Add(StringOfChar('-', 65));
  memoLog.Lines.Add('');
  memoLog.Lines.Add('Seleccione un archivo .smc2 o arrastre sobre esta ventana.');
  memoLog.Lines.Add('');
end;

procedure TfrmMain.FormDestroy(Sender: TObject);
begin
  DragAcceptFiles(Handle, False);
  if Assigned(FResultado.FicherosGenerados) then
    FreeAndNil(FResultado.FicherosGenerados);
end;

// ---------------------------------------------------------------------------
// DRAG & DROP
// ---------------------------------------------------------------------------

procedure TfrmMain.AceptarDragDrop(var Msg: TWMDropFiles);
var
  Longitud: UINT;
  Ruta: string;
begin
  try
    if FExtrayendo then Exit;
    Longitud := DragQueryFile(Msg.Drop, 0, nil, 0);
    if Longitud > 0 then
    begin
      SetLength(Ruta, Longitud);
      DragQueryFile(Msg.Drop, 0, PChar(Ruta), Longitud + 1);
      if SameText(ExtractFileExt(Ruta), '.smc2') then
        CargarArchivo(Ruta)
      else
        MessageDlg('Solo se aceptan archivos .smc2', mtWarning, [mbOK], 0);
    end;
  finally
    DragFinish(Msg.Drop);
  end;
end;

procedure TfrmMain.CargarArchivo(const Ruta: string);
begin
  edtArchivo.Text := Ruta;
  FCarpetaSalida := ExtractFilePath(Ruta);
  if chkCreaCarpeta.Checked then
    FCarpetaSalida := TPath.Combine(FCarpetaSalida, ChangeFileExt(ExtractFileName(Ruta), ''));
  edtCarpeta.Text := FCarpetaSalida;
  StatusBar.Panels[0].Text := 'Archivo cargado';
  StatusBar.Panels[1].Text := ExtractFileName(Ruta);
  Log('Archivo seleccionado: ' + Ruta);
end;

procedure TfrmMain.chkCreaCarpetaClick(Sender: TObject);
begin
  if (not FExtrayendo) and (edtArchivo.Text <> '') then
    CargarArchivo(edtArchivo.Text);
end;

procedure TfrmMain.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := not FExtrayendo;
end;

// ---------------------------------------------------------------------------
// BOTONES
// ---------------------------------------------------------------------------

procedure TfrmMain.btnExaminarClick(Sender: TObject);
begin
  if dlgAbrir.Execute then
    CargarArchivo(dlgAbrir.FileName);
end;

procedure TfrmMain.btnCarpetaClick(Sender: TObject);
var
  Dir: string;
begin
  Dir := FCarpetaSalida;
  if SelectDirectory('Carpeta de salida', '', Dir, [sdNewFolder, sdShowEdit, sdNewUI, sdValidateDir]) then
  begin
    FCarpetaSalida := IncludeTrailingPathDelimiter(Dir);
    edtCarpeta.Text := FCarpetaSalida;
    Log('Carpeta de salida: ' + FCarpetaSalida);
  end;
end;

procedure TfrmMain.btnAbrirCarpetaClick(Sender: TObject);
begin
  if FCarpetaSalida <> '' then
    ShellExecute(0, 'explore', PChar(FCarpetaSalida), nil, nil, SW_SHOWNORMAL);
end;

procedure TfrmMain.chkSelTodosClick(Sender: TObject);
var
  Estado: Boolean;
begin
  Estado := chkSelTodos.Checked;
  chkVariablesCSV.Checked := Estado;
  chkCodigoFuente.Checked := Estado;
  chkEstructurasDatos.Checked := Estado;
  chkMapaIO.Checked := Estado;
  chkEstructuraPOUs.Checked := Estado;
  chkConexionesFB.Checked := Estado;
  chkConfigPLC.Checked := Estado;
  chkAnalisis.Checked := Estado;
end;

// ---------------------------------------------------------------------------
// LOG Y PROGRESO
// ---------------------------------------------------------------------------

procedure TfrmMain.Log(const Msg: string);
begin
  memoLog.Lines.Add(Msg);
  // Auto-scroll
  SendMessage(memoLog.Handle, EM_LINESCROLL, 0, memoLog.Lines.Count);
end;

procedure TfrmMain.SetProgreso(Valor: Integer);
begin
  ProgressBar.Position := Valor;
  Application.ProcessMessages;
end;

procedure TfrmMain.HabilitarControles(Hab: Boolean);
begin
  btnExaminar.Enabled := Hab;
  btnCarpeta.Enabled := Hab;
  btnExtraer.Enabled := Hab;
  gbOpciones.Enabled := Hab;
  edtArchivo.Enabled := Hab;
  edtCarpeta.Enabled := Hab;
  chkCreaCarpeta.Enabled := Hab;
  btnAbrirCarpeta.Enabled := Hab and System.SysUtils.DirectoryExists(FCarpetaSalida);
  if Hab then
    btnExtraer.Caption := 'Extraer proyecto'
  else
    btnExtraer.Caption := 'Extrayendo...';
end;

function TfrmMain.ObtenerOpciones: TOpcionesExtraccion;
begin
  Result.GenVariablesCSV := chkVariablesCSV.Checked;
  Result.GenCodigoFuente := chkCodigoFuente.Checked;
  Result.GenEstructurasDatos := chkEstructurasDatos.Checked;
  Result.GenMapaIO_TXT := chkMapaIO.Checked;
  Result.GenMapaIO_CSV := chkMapaIO.Checked;
  Result.GenEstructuraPOUs := chkEstructuraPOUs.Checked;
  Result.GenConexionesFB := chkConexionesFB.Checked;
  Result.GenConfigPLC := chkConfigPLC.Checked;
  Result.GenAnalisis := chkAnalisis.Checked;
end;

// ---------------------------------------------------------------------------
// EXTRACCION
// ---------------------------------------------------------------------------

procedure TfrmMain.btnExtraerClick(Sender: TObject);
begin
  if FExtrayendo then
    Exit;
  if edtArchivo.Text = '' then
  begin
    MessageDlg('Seleccione un archivo .smc2 primero.', mtWarning, [mbOK], 0);
    Exit;
  end;
  if not FileExists(edtArchivo.Text) then
  begin
    MessageDlg('El archivo no existe: ' + edtArchivo.Text, mtError, [mbOK], 0);
    Exit;
  end;
  FCarpetaSalida := Trim(edtCarpeta.Text);
  if FCarpetaSalida = '' then
    FCarpetaSalida := ExtractFilePath(edtArchivo.Text);
  FCarpetaSalida := ExpandFileName(FCarpetaSalida);
  edtCarpeta.Text := FCarpetaSalida;

  EjecutarExtraccion;
end;

procedure TfrmMain.EjecutarExtraccion;
var
  Cronometro: TStopwatch;
  Opciones: TOpcionesExtraccion;
begin
  FExtrayendo := True;
  try
  HabilitarControles(False);
  memoLog.Lines.Add('');
  memoLog.Lines.Add(StringOfChar('=', 65));
  StatusBar.Panels[0].Text := 'Extrayendo...';
  Application.ProcessMessages;

  // Liberar resultado previo
  if Assigned(FResultado.FicherosGenerados) then
    FreeAndNil(FResultado.FicherosGenerados);

  Opciones := ObtenerOpciones;
  Cronometro := TStopwatch.StartNew;

  try
    ExtraerDatosSysmac(edtArchivo.Text, FCarpetaSalida, Opciones, FResultado,
      procedure(const Msg: string)
      begin
        Log(Msg);
      end,
      procedure(Porcentaje: Integer)
      begin
        SetProgreso(Porcentaje);
      end);

    Cronometro.Stop;

    if FResultado.Exito then
    begin
      Log('');
      Log(Format('Tiempo total: %.2f segundos', [Cronometro.Elapsed.TotalSeconds]));
      Log(Format('Ficheros generados: %d', [FResultado.FicherosGenerados.Count]));
      MostrarResumen;
      btnAbrirCarpeta.Enabled := True;
      if FResultado.Parcial then
        StatusBar.Panels[0].Text := Format('Completada con %d avisos', [Length(FResultado.Avisos)])
      else
        StatusBar.Panels[0].Text := 'Extraccion completada';
      Log(Format('Avisos de extraccion: %d (ver paquete de analisis)', [Length(FResultado.Avisos)]));
      MessageDlg(Format('Extraccion completada en %.1f s' + sLineBreak + sLineBreak + 'Variables: %d' + sLineBreak + 'POUs: %d' + sLineBreak + 'DUTs: %d' + sLineBreak +
        'Puntos E/S: %d' + sLineBreak + 'Ficheros generados: %d', [Cronometro.Elapsed.TotalSeconds, FResultado.NumVariables, FResultado.NumPOUs, FResultado.NumDUTs, FResultado.NumIO,
        FResultado.FicherosGenerados.Count]), mtInformation, [mbOK], 0);
    end
    else
    begin
      Log('');
      Log('ERROR: ' + FResultado.MensajeError);
      StatusBar.Panels[0].Text := 'Error';
      MessageDlg('Error: ' + FResultado.MensajeError, mtError, [mbOK], 0);
    end;

  except
    on E: Exception do
    begin
      Log('');
      Log('ERROR FATAL: ' + E.Message);
      StatusBar.Panels[0].Text := 'Error fatal';
      MessageDlg('Error fatal: ' + E.Message, mtError, [mbOK], 0);
    end;
  end;

  finally
    FExtrayendo := False;
    HabilitarControles(True);
  end;
end;

procedure TfrmMain.MostrarResumen;
begin
  StatusBar.Panels[1].Text := Format('Vars:%d  POUs:%d  DUTs:%d  E/S:%d', [FResultado.NumVariables, FResultado.NumPOUs, FResultado.NumDUTs, FResultado.NumIO]);
  if FResultado.Config.Modelo <> '' then
    StatusBar.Panels[2].Text := 'PLC: ' + FResultado.Config.Modelo
  else
    StatusBar.Panels[2].Text := '';
end;

end.

