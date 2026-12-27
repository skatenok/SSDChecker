unit SSD.Update;

{ Auto-update support: checks GitHub Releases for skatenok/SSDChecker,
  falls back to public GitHub mirror endpoints, downloads the setup
  executable and launches it. }

interface

uses
  System.SysUtils, System.Classes, System.JSON, System.Net.HttpClient,
  System.Net.URLClient, Winapi.Windows, Winapi.ShellAPI, SSD.I18n;

const
  APP_VERSION = '1.2.0';
  GITHUB_OWNER = 'skatenok';
  GITHUB_REPO = 'SSDChecker';
  GITHUB_USER_URL = 'https://github.com/skatenok';
  APP_RELEASES_URL = 'https://github.com/skatenok/SSDChecker/releases';

type
  TUpdateInfo = record
    Available: Boolean;
    Version: string;
    TagName: string;
    ReleaseName: string;
    ReleaseUrl: string;
    Notes: string;
    AssetName: string;
    AssetUrl: string;
    AssetSize: Int64;
    Error: string;
  end;

function IsNewerVersion(const ACandidate, ACurrent: string): Boolean;
function FindLatestRelease(const AUserAgent: string; out AInfo: TUpdateInfo): Boolean;
function DownloadUpdate(const AInfo: TUpdateInfo; const AUserAgent, ADestFile: string;
  out AError: string): Boolean;
function LaunchInstaller(const AInstallerPath: string; out AError: string): Boolean;
procedure OpenUrl(const AUrl: string);

implementation

const
  ApiMirrors: array[0..2] of string = (
    'https://api.github.com',
    'https://gh-proxy.com/https://api.github.com',
    'https://gh-proxy.org/https://api.github.com'
  );
  DownloadMirrors: array[0..2] of string = (
    '',
    'https://gh-proxy.com/',
    'https://gh-proxy.org/'
  );
  DownloadAttemptsPerMirror = 2;
  DownloadConnectTimeoutMs = 5000;
  DownloadResponseTimeoutMs = 30000;

function StripVersionPrefix(const S: string): string;
begin
  Result := Trim(S);
  if (Length(Result) > 1) and (Result[1] in ['v', 'V']) and (Result[2] in ['0'..'9']) then
    Delete(Result, 1, 1);
end;

function NextVersionPart(const S: string; var Pos: Integer; out Value: Integer): Boolean;
var
  Start: Integer;
begin
  Result := False;
  Value := 0;
  while (Pos <= Length(S)) and not (S[Pos] in ['0'..'9']) do
    Inc(Pos);
  if Pos > Length(S) then
    Exit;
  Start := Pos;
  while (Pos <= Length(S)) and (S[Pos] in ['0'..'9']) do
    Inc(Pos);
  Value := StrToIntDef(Copy(S, Start, Pos - Start), 0);
  Result := True;
end;

function IsNewerVersion(const ACandidate, ACurrent: string): Boolean;
var
  C, N: string;
  PC, PN, I, VC, VN: Integer;
begin
  Result := False;
  C := StripVersionPrefix(ACandidate);
  N := StripVersionPrefix(ACurrent);
  PC := 1;
  PN := 1;
  for I := 1 to 4 do
  begin
    if not NextVersionPart(C, PC, VC) then
      VC := 0;
    if not NextVersionPart(N, PN, VN) then
      VN := 0;
    if VC > VN then
      Exit(True);
    if VC < VN then
      Exit(False);
  end;
end;

function JsonStr(AObj: TJSONObject; const AName, ADefault: string): string;
var
  V: TJSONValue;
begin
  Result := ADefault;
  if AObj = nil then
    Exit;
  V := AObj.GetValue(AName);
  if V is TJSONString then
    Result := TJSONString(V).Value;
end;

function JsonInt64(AObj: TJSONObject; const AName: string): Int64;
var
  V: TJSONValue;
begin
  Result := 0;
  if AObj = nil then
    Exit;
  V := AObj.GetValue(AName);
  if V is TJSONNumber then
    Result := TJSONNumber(V).AsInt64;
end;

function HttpGetText(const AUrl, AUserAgent: string; ATimeoutMs: Integer;
  out AStatusCode: Integer; out AContent, AError: string): Boolean;
var
  Client: THttpClient;
  Resp: IHTTPResponse;
  Headers: TNetHeaders;
begin
  Result := False;
  AStatusCode := 0;
  AContent := '';
  AError := '';
  Client := THttpClient.Create;
  try
    Client.ConnectionTimeout := ATimeoutMs;
    Client.ResponseTimeout := ATimeoutMs;
    Client.UserAgent := AUserAgent;
    Client.HandleRedirects := True;
    SetLength(Headers, 2);
    Headers[0] := TNetHeader.Create('Accept', 'application/vnd.github+json');
    Headers[1] := TNetHeader.Create('X-GitHub-Api-Version', '2022-11-28');
    try
      Resp := Client.Get(AUrl, nil, Headers);
      AStatusCode := Resp.StatusCode;
      if AStatusCode = 200 then
      begin
        AContent := Resp.ContentAsString(TEncoding.UTF8);
        Result := True;
      end
      else
        AError := Format('HTTP %d', [AStatusCode]);
      Resp := nil;
    except
      on E: Exception do
        AError := E.Message;
    end;
  finally
    Client.Free;
  end;
end;

function ParseReleaseJson(const AContent: string; out AInfo: TUpdateInfo;
  out AError: string): Boolean;
var
  RootVal: TJSONValue;
  RootObj, AssetObj, BestObj: TJSONObject;
  Assets: TJSONArray;
  V: TJSONValue;
  I, Score, BestScore: Integer;
  Name, DUrl: string;
  LName: string;
begin
  Result := False;
  AError := '';
  RootVal := TJSONObject.ParseJSONValue(AContent);
  if RootVal = nil then
  begin
    AError := Localize('Некорректный JSON от сервера обновлений', 'Invalid JSON from the update server');
    Exit;
  end;
  try
    if not (RootVal is TJSONObject) then
    begin
      AError := Localize('Неожиданный формат ответа сервера обновлений',
        'Unexpected response format from the update server');
      Exit;
    end;
    RootObj := TJSONObject(RootVal);
    AInfo.TagName := JsonStr(RootObj, 'tag_name', '');
    if AInfo.TagName = '' then
    begin
      AError := Localize('В ответе нет номера версии релиза',
        'The response does not contain a release version number');
      Exit;
    end;
    AInfo.Version := StripVersionPrefix(AInfo.TagName);
    AInfo.ReleaseName := JsonStr(RootObj, 'name', '');
    AInfo.ReleaseUrl := JsonStr(RootObj, 'html_url', APP_RELEASES_URL);
    AInfo.Notes := JsonStr(RootObj, 'body', '');
    AInfo.AssetName := '';
    AInfo.AssetUrl := '';
    AInfo.AssetSize := 0;

    BestObj := nil;
    BestScore := 0;
    V := RootObj.GetValue('assets');
    if V is TJSONArray then
      Assets := TJSONArray(V)
    else
      Assets := nil;
    if Assets <> nil then
      for I := 0 to Assets.Count - 1 do
      begin
        if not (Assets[I] is TJSONObject) then
          Continue;
        AssetObj := TJSONObject(Assets[I]);
        Name := JsonStr(AssetObj, 'name', '');
        DUrl := JsonStr(AssetObj, 'browser_download_url', '');
        if (Name = '') or (DUrl = '') then
          Continue;
        LName := LowerCase(Name);
        Score := 0;
        if LName.EndsWith('.exe') then
        begin
          if Pos('ssdchecker-setup', LName) = 1 then
            Score := 3
          else if Pos('setup', LName) > 0 then
            Score := 2
          else if Pos('ssdchecker', LName) = 1 then
            Score := 1;
        end;
        if Score > BestScore then
        begin
          BestScore := Score;
          BestObj := AssetObj;
          if Score = 3 then
            Break;
        end;
      end;
    if BestObj <> nil then
    begin
      AInfo.AssetName := JsonStr(BestObj, 'name', '');
      AInfo.AssetUrl := JsonStr(BestObj, 'browser_download_url', '');
      AInfo.AssetSize := JsonInt64(BestObj, 'size');
    end;
    AInfo.Available := True;
    AInfo.Error := '';
    Result := True;
  finally
    RootVal.Free;
  end;
end;

function FindLatestRelease(const AUserAgent: string; out AInfo: TUpdateInfo): Boolean;
var
  I, StatusCode: Integer;
  Url, Content, Err, LastError: string;
begin
  AInfo := Default(TUpdateInfo);
  Result := False;
  LastError := Localize('Сервер обновлений недоступен', 'The update server is unreachable');
  for I := 0 to High(ApiMirrors) do
  begin
    Url := ApiMirrors[I] + '/repos/' + GITHUB_OWNER + '/' + GITHUB_REPO + '/releases/latest';
    if HttpGetText(Url, AUserAgent, 3500, StatusCode, Content, Err) then
    begin
      if ParseReleaseJson(Content, AInfo, Err) then
      begin
        Result := True;
        AInfo.Error := '';
        Exit;
      end;
      LastError := Err;
    end
    else
    begin
      LastError := Err;
      // A real 404 from GitHub means the repository or release does not exist;
      // mirrors would return the same result.
      if StatusCode = 404 then
        Break;
    end;
  end;
  AInfo.Available := False;
  AInfo.Error := LastError;
end;

function IsValidPeFile(const AFileName: string; AExpectedSize: Int64): Boolean;
var
  FS: TFileStream;
  Sig: Word;
begin
  Result := False;
  if not FileExists(AFileName) then
    Exit;
  FS := TFileStream.Create(AFileName, fmOpenRead or fmShareDenyNone);
  try
    if FS.Size < 4096 then
      Exit;
    if (AExpectedSize > 0) and (FS.Size <> AExpectedSize) then
      Exit;
    if FS.Read(Sig, SizeOf(Sig)) <> SizeOf(Sig) then
      Exit;
    Result := Sig = $5A4D; // 'MZ'
  finally
    FS.Free;
  end;
end;

function DownloadUpdate(const AInfo: TUpdateInfo; const AUserAgent, ADestFile: string;
  out AError: string): Boolean;
var
  I, Attempt: Integer;
  Url, Tmp, LastError, AttemptError: string;
  Client: THttpClient;
  Resp: IHTTPResponse;
  FS: TFileStream;
  StatusCode: Integer;
begin
  Result := False;
  AError := '';
  LastError := '';
  if AInfo.AssetUrl = '' then
  begin
    AError := Localize('В релизе нет установочного файла для автоматического обновления',
      'The release has no installer file for automatic update');
    Exit;
  end;
  ForceDirectories(ExtractFileDir(ADestFile));
  Tmp := ADestFile + '.part';
  for I := 0 to High(DownloadMirrors) do
  begin
    Url := DownloadMirrors[I] + AInfo.AssetUrl;
    for Attempt := 1 to DownloadAttemptsPerMirror do
    begin
      if FileExists(Tmp) then
        DeleteFile(PChar(Tmp));
      if FileExists(ADestFile) then
        DeleteFile(PChar(ADestFile));
      AttemptError := '';
      Client := THttpClient.Create;
      try
        Client.ConnectionTimeout := DownloadConnectTimeoutMs;
        Client.ResponseTimeout := DownloadResponseTimeoutMs;
        Client.UserAgent := AUserAgent;
        Client.HandleRedirects := True;
        try
          FS := TFileStream.Create(Tmp, fmCreate);
          try
            Resp := Client.Get(Url, FS);
            StatusCode := Resp.StatusCode;
            Resp := nil;
          finally
            // Close the file before validation: IsValidPeFile opens it for
            // reading, and fmCreate keeps it exclusively locked.
            FS.Free;
          end;

          if StatusCode <> 200 then
            AttemptError := Format('HTTP %d', [StatusCode])
          else if not IsValidPeFile(Tmp, AInfo.AssetSize) then
            AttemptError := Localize('Загруженный файл повреждён или не является установщиком',
              'The downloaded file is corrupted or is not an installer')
          else if MoveFileEx(PChar(Tmp), PChar(ADestFile), MOVEFILE_REPLACE_EXISTING) then
          begin
            Result := True;
            Exit;
          end
          else
            AttemptError := Localize('Не удалось сохранить установщик: ',
              'Failed to save the installer: ') + SysErrorText(GetLastError);
        except
          on E: Exception do
            AttemptError := E.Message;
        end;
      finally
        Client.Free;
      end;
      if AttemptError <> '' then
        LastError := AttemptError;
    end;
  end;
  if FileExists(Tmp) then
    DeleteFile(PChar(Tmp));
  AError := LastError;
  if AError = '' then
    AError := Localize('Не удалось загрузить обновление ни с одного зеркала',
      'Failed to download the update from any mirror');
end;

function LaunchInstaller(const AInstallerPath: string; out AError: string): Boolean;
var
  SE: TShellExecuteInfo;
  Params: string;
begin
  Result := False;
  AError := '';
  FillChar(SE, SizeOf(SE), 0);
  SE.cbSize := SizeOf(SE);
  SE.fMask := SEE_MASK_NOCLOSEPROCESS or SEE_MASK_FLAG_NO_UI;
  SE.lpVerb := 'runas';
  SE.lpFile := 'cmd.exe';
  Params := '/c ping -n 3 127.0.0.1 >nul & "' + AInstallerPath +
    '" /SILENT /SUPPRESSMSGBOXES /NORESTART';
  SE.lpParameters := PChar(Params);
  SE.nShow := SW_HIDE;
  if not ShellExecuteEx(@SE) then
  begin
    AError := SysErrorText(GetLastError);
    Exit;
  end;
  if SE.hProcess <> 0 then
    CloseHandle(SE.hProcess);
  Result := True;
end;

procedure OpenUrl(const AUrl: string);
begin
  ShellExecute(0, 'open', PChar(AUrl), nil, nil, SW_SHOWNORMAL);
end;

end.
