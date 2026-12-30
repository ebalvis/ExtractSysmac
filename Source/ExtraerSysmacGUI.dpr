program ExtraerSysmacGUI;

uses
  Vcl.Forms,
  uMainForm in 'uMainForm.pas' {frmMain},
  uSysmacExtractor in 'uSysmacExtractor.pas',
  uSysmacAnalysis in 'uSysmacAnalysis.pas';

{$R *.res}

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.Title := 'ExtraerSysmac v2.3';
  Application.CreateForm(TfrmMain, frmMain);
  Application.Run;
end.
