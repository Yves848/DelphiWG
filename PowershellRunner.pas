unit PowershellRunner;

interface

uses
  Winapi.Windows,
  System.SysUtils,
  System.Classes,
  System.JSON;

type
  EPowerShellRunner = class(Exception);

  TPowerShellResult = record
    ExitCode: Cardinal;
    StdOut: string;
    StdErr: string;
    function Success: Boolean;
  end;

  TPowerShellRunner = class
  private
    class function ReadPipeToString(hPipe: THandle; AEncoding: TEncoding): string; static;
    class function EscapeForCommandLine(const S: string): string; static;
    class function BuildPwshCommandLine(const APwshPath, APSCode: string): string; static;
  public
    class function Run(
      const APSCode: string;
      const APwshPath: string = 'pwsh.exe';
      const AEncoding: TEncoding = nil
    ): TPowerShellResult; static;

    class function RunJsonValue(
      const APSCode: string;
      const APwshPath: string = 'pwsh.exe';
      const AEncoding: TEncoding = nil
    ): TJSONValue; static;

    class function RunJsonObject(
      const APSCode: string;
      const APwshPath: string = 'pwsh.exe';
      const AEncoding: TEncoding = nil
    ): TJSONObject; static;

    class function RunJsonArray(
      const APSCode: string;
      const APwshPath: string = 'pwsh.exe';
      const AEncoding: TEncoding = nil
    ): TJSONArray; static;

    class function WrapAsJsonArray(const APSCode: string): string; static;
    class function WrapAsJsonObjectEnvelope(const APSCode: string): string; static;
  end;

implementation

{ TPowerShellResult }

function TPowerShellResult.Success: Boolean;
begin
  Result := ExitCode = 0;
end;

{ TPowerShellRunner }

class function TPowerShellRunner.ReadPipeToString(hPipe: THandle; AEncoding: TEncoding): string;
var
  Buffer: array[0..4095] of Byte;
  BytesRead: DWORD;
  MS: TMemoryStream;
  Bytes: TBytes;
begin
  if AEncoding = nil then
    AEncoding := TEncoding.UTF8;

  MS := TMemoryStream.Create;
  try
    repeat
      BytesRead := 0;
      if not ReadFile(hPipe, Buffer, SizeOf(Buffer), BytesRead, nil) then
        Break;
      if BytesRead = 0 then
        Break;
      MS.WriteBuffer(Buffer, BytesRead);
    until False;

    SetLength(Bytes, MS.Size);
    if MS.Size > 0 then
    begin
      MS.Position := 0;
      MS.ReadBuffer(Bytes[0], Length(Bytes));
      Result := AEncoding.GetString(Bytes);
    end
    else
      Result := '';
  finally
    MS.Free;
  end;
end;

class function TPowerShellRunner.EscapeForCommandLine(const S: string): string;
begin
  Result := StringReplace(S, '"', '\"', [rfReplaceAll]);
end;

class function TPowerShellRunner.BuildPwshCommandLine(const APwshPath,
  APSCode: string): string;
begin
  Result :=
    '"' + APwshPath + '"' +
    ' -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "' +
    EscapeForCommandLine(APSCode) + '"';
end;

class function TPowerShellRunner.Run(
  const APSCode: string;
  const APwshPath: string;
  const AEncoding: TEncoding
): TPowerShellResult;
var
  SA: TSecurityAttributes;
  StdOutRead, StdOutWrite: THandle;
  StdErrRead, StdErrWrite: THandle;
  SI: TStartupInfo;
  PI: TProcessInformation;
  CmdLine: string;
  ExitCode: DWORD;
  Enc: TEncoding;
begin
  Result.ExitCode := Cardinal(-1);
  Result.StdOut := '';
  Result.StdErr := '';

  if AEncoding = nil then
    Enc := TEncoding.UTF8
  else
    Enc := AEncoding;

  ZeroMemory(@SA, SizeOf(SA));
  SA.nLength := SizeOf(SA);
  SA.bInheritHandle := True;
  SA.lpSecurityDescriptor := nil;

  StdOutRead := 0;
  StdOutWrite := 0;
  StdErrRead := 0;
  StdErrWrite := 0;

  if not CreatePipe(StdOutRead, StdOutWrite, @SA, 0) then
    RaiseLastOSError;
  try
    if not SetHandleInformation(StdOutRead, HANDLE_FLAG_INHERIT, 0) then
      RaiseLastOSError;

    if not CreatePipe(StdErrRead, StdErrWrite, @SA, 0) then
      RaiseLastOSError;
    try
      if not SetHandleInformation(StdErrRead, HANDLE_FLAG_INHERIT, 0) then
        RaiseLastOSError;

      ZeroMemory(@SI, SizeOf(SI));
      SI.cb := SizeOf(SI);
      SI.dwFlags := STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW;
      SI.wShowWindow := SW_HIDE;
      SI.hStdOutput := StdOutWrite;
      SI.hStdError := StdErrWrite;
      SI.hStdInput := GetStdHandle(STD_INPUT_HANDLE);

      ZeroMemory(@PI, SizeOf(PI));

      CmdLine := BuildPwshCommandLine(APwshPath, APSCode);

      if not CreateProcess(
        nil,
        PChar(CmdLine),
        nil,
        nil,
        True,
        CREATE_NO_WINDOW,
        nil,
        nil,
        SI,
        PI
      ) then
        RaiseLastOSError;

      try
        CloseHandle(StdOutWrite);
        StdOutWrite := 0;

        CloseHandle(StdErrWrite);
        StdErrWrite := 0;

        WaitForSingleObject(PI.hProcess, INFINITE);

        Result.StdOut := ReadPipeToString(StdOutRead, Enc);
        Result.StdErr := ReadPipeToString(StdErrRead, Enc);

        if not GetExitCodeProcess(PI.hProcess, ExitCode) then
          RaiseLastOSError;

        Result.ExitCode := ExitCode;
      finally
        CloseHandle(PI.hThread);
        CloseHandle(PI.hProcess);
      end;
    finally
      if StdErrWrite <> 0 then
        CloseHandle(StdErrWrite);
      if StdErrRead <> 0 then
        CloseHandle(StdErrRead);
    end;
  finally
    if StdOutWrite <> 0 then
      CloseHandle(StdOutWrite);
    if StdOutRead <> 0 then
      CloseHandle(StdOutRead);
  end;
end;

class function TPowerShellRunner.RunJsonValue(
  const APSCode: string;
  const APwshPath: string;
  const AEncoding: TEncoding
): TJSONValue;
var
  R: TPowerShellResult;
begin
  R := Run(APSCode, APwshPath, AEncoding);

  if R.ExitCode <> 0 then
    raise EPowerShellRunner.CreateFmt(
      'pwsh a échoué. ExitCode=%d'#13#10'stderr:'#13#10'%s'#13#10'stdout:'#13#10'%s',
      [R.ExitCode, R.StdErr, R.StdOut]
    );

  Result := TJSONObject.ParseJSONValue(R.StdOut);

  if not Assigned(Result) then
    raise EPowerShellRunner.CreateFmt(
      'La sortie n''est pas un JSON valide:'#13#10'%s',
      [R.StdOut]
    );
end;

class function TPowerShellRunner.RunJsonObject(
  const APSCode: string;
  const APwshPath: string;
  const AEncoding: TEncoding
): TJSONObject;
var
  V: TJSONValue;
begin
  V := RunJsonValue(APSCode, APwshPath, AEncoding);
  if not (V is TJSONObject) then
  begin
    V.Free;
    raise EPowerShellRunner.Create('La sortie JSON n''est pas un objet.');
  end;
  Result := TJSONObject(V);
end;

class function TPowerShellRunner.RunJsonArray(
  const APSCode: string;
  const APwshPath: string;
  const AEncoding: TEncoding
): TJSONArray;
var
  V: TJSONValue;
begin
  V := RunJsonValue(APSCode, APwshPath, AEncoding);
  if not (V is TJSONArray) then
  begin
    V.Free;
    raise EPowerShellRunner.Create('La sortie JSON n''est pas un tableau.');
  end;
  Result := TJSONArray(V);
end;

class function TPowerShellRunner.WrapAsJsonArray(const APSCode: string): string;
begin
  Result :=
    '$ErrorActionPreference = ''Stop''; ' +
    '$data = & { ' + APSCode + ' }; ' +
    '@($data) | ConvertTo-Json -Depth 10 -Compress';
end;

class function TPowerShellRunner.WrapAsJsonObjectEnvelope(const APSCode: string): string;
begin
  Result :=
    '$ErrorActionPreference = ''Stop''; ' +
    'try { ' +
    '  $data = & { ' + APSCode + ' }; ' +
    '  [pscustomobject]@{ Success = $true; Data = @($data); Error = $null } | ConvertTo-Json -Depth 10 -Compress ' +
    '} catch { ' +
    '  [pscustomobject]@{ Success = $false; Data = @(); Error = $_.Exception.Message } | ConvertTo-Json -Depth 10 -Compress ' +
    '}';
end;

end.
