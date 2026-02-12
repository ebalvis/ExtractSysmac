program ExtraerSysmacGUI;

uses
  Vcl.Forms,
  uMainForm in 'uMainForm.pas' {frmMain},
  uSysmacExtractor in 'uSysmacExtractor.pas';

{$R *.res}

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.Title := 'ExtraerSysmac v2.1';
  Application.CreateForm(TfrmMain, frmMain);
  Application.Run;
end.
