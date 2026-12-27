unit SSD.I18n;

{ Глобальная локализация интерфейса SSD Checker.
  По умолчанию используется русский язык; переключатель в главном окне
  меняет CurrentUiLanguage, после чего MainForm перестраивает подписи. }

interface

uses
  System.SysUtils;

type
  TUiLanguage = (ulRussian, ulEnglish);

var
  CurrentUiLanguage: TUiLanguage = ulRussian;

function Localize(const ARussian, AEnglish: string): string;
function IsEnglishUi: Boolean;
function SysErrorText(AErrorCode: Cardinal): string;
procedure InitLanguageFromSystem;
procedure SaveLanguageChoice(ALanguage: TUiLanguage);

implementation

uses
  Winapi.Windows, System.Win.Registry;

const
  REG_PATH = 'Software\SSDChecker';
  REG_LANG_VALUE = 'Language';

function Localize(const ARussian, AEnglish: string): string;
begin
  if CurrentUiLanguage = ulEnglish then
    Result := AEnglish
  else
    Result := ARussian;
end;

function IsEnglishUi: Boolean;
begin
  Result := CurrentUiLanguage = ulEnglish;
end;

function SysErrorText(AErrorCode: Cardinal): string;
var
  Buf: array[0..1023] of WideChar;
  N: DWORD;
  S: string;
begin
  if not IsEnglishUi then
    Exit(SysErrorMessage(AErrorCode));

  // В английском интерфейсе запрашиваем системный текст ошибки на английском,
  // даже если Windows установлена с другим языком интерфейса.
  N := FormatMessageW(FORMAT_MESSAGE_FROM_SYSTEM or FORMAT_MESSAGE_IGNORE_INSERTS,
    nil, AErrorCode, MAKELANGID(LANG_ENGLISH, SUBLANG_ENGLISH_US),
    @Buf[0], Length(Buf), nil);
  if N = 0 then
    Exit(SysErrorMessage(AErrorCode));
  SetString(S, PChar(@Buf[0]), N);
  Result := Trim(S);
end;

procedure InitLanguageFromSystem;
var
  PrimaryLang: Word;
  R: TRegistry;
  Saved: string;
begin
  // По умолчанию берём язык системы: русский для русской Windows,
  // английский для всех остальных (в программе пока только RU/EN).
  PrimaryLang := GetUserDefaultUILanguage and $03FF;
  if PrimaryLang = $19 then
    CurrentUiLanguage := ulRussian
  else
    CurrentUiLanguage := ulEnglish;

  R := TRegistry.Create(KEY_READ);
  try
    try
      R.RootKey := HKEY_CURRENT_USER;
      if R.OpenKey(REG_PATH, False) and R.ValueExists(REG_LANG_VALUE) then
      begin
        Saved := LowerCase(Trim(R.ReadString(REG_LANG_VALUE)));
        if Saved = 'ru' then
          CurrentUiLanguage := ulRussian
        else if Saved = 'en' then
          CurrentUiLanguage := ulEnglish;
      end;
    except
      // Ошибки чтения реестра не должны мешать запуску программы.
    end;
  finally
    R.Free;
  end;
end;

procedure SaveLanguageChoice(ALanguage: TUiLanguage);
var
  R: TRegistry;
  Value: string;
begin
  if ALanguage = ulEnglish then
    Value := 'en'
  else
    Value := 'ru';
  R := TRegistry.Create(KEY_WRITE);
  try
    try
      R.RootKey := HKEY_CURRENT_USER;
      if R.OpenKey(REG_PATH, True) then
        R.WriteString(REG_LANG_VALUE, Value);
    except
      // Ошибки записи реестра не критичны для работы интерфейса.
    end;
  finally
    R.Free;
  end;
end;

end.
