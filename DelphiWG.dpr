program DelphiWG;

uses
  Vcl.Forms,
  uMain in 'uMain.pas' {Form1},
  PowershellRunner in 'PowershellRunner.pas',
  Vcl.Themes,
  Vcl.Styles;

{$R *.res}

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  TStyleManager.TrySetStyle('Glossy');
  Application.CreateForm(TForm1, Form1);
  Application.Run;
end.
