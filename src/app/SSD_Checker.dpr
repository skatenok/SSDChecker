program SSD_Checker;

uses
  System.SysUtils,
  System.Classes,
  Winapi.Windows,
  Vcl.Forms,
  Vcl.Themes,
  Vcl.Styles,
  SSD.Update,
  SSD.MainForm;

type
  TAppEvents = class
    procedure AppException(Sender: TObject; E: Exception);
  end;

procedure WriteCrashLog(const AText: string);
var
  SL: TStringList;
begin
  try
    SL := TStringList.Create;
    try
      SL.Add(FormatDateTime('yyyy-mm-dd hh:nn:ss', Now) + ' ' + AText);
      SL.SaveToFile(ExtractFilePath(ParamStr(0)) + 'ssdchecker_error.log', TEncoding.UTF8);
    finally
      SL.Free;
    end;
  except
  end;
end;

procedure TAppEvents.AppException(Sender: TObject; E: Exception);
begin
  WriteCrashLog(E.ClassName + ': ' + E.Message + sLineBreak + E.StackTrace);
  Application.ShowException(E);
end;

var
  Events: TAppEvents;
begin
  // Keep a named mutex so the Inno Setup installer can detect a running instance.
  CreateMutex(nil, False, 'SSDCheckerAppMutex');
  EnableHighDpi;
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.Title := 'SSD Checker ' + APP_VERSION;
  Events := TAppEvents.Create;
  Application.OnException := Events.AppException;

  try
    Application.CreateForm(TMainForm, MainForm);
    Application.Run;
  except
    on E: Exception do
    begin
      WriteCrashLog('TOP: ' + E.ClassName + ': ' + E.Message + sLineBreak + E.StackTrace);
      Application.ShowException(E);
    end;
  end;
end.
