unit SSD.PhisonS17;

{ Вспомогательные функции протокола Phison PS3117 (S17): формирование
  дескрипторов, контрольные суммы, разбор статуса VUC и вычисление ответа
  на challenge при разблокировке. Протокол восстановлен по поведению
  публичной утилиты VLO flash-id и сверен с её процедурой ModuleSecurity;
  бинарные файлы VLO в поставку не входят. }

interface

uses
  System.SysUtils,
  SSD.Crypto.Aes,
  SSD.BigInt,
  SSD.S17Keys;

const
  S17_DESC_SIZE = 64;
  S17_DESC_NODATA = $D0;
  S17_DESC_WRITE = $D1;
  S17_DESC_READ = $D2;

  S17_OP_SYSINFO = $80;
  S17_OP_FLASHINFO = $90;
  S17_OP_INFOBLOCK = $B1;
  S17_OP_UNLOCK_START = $C4;
  S17_OP_UNLOCK_CHALLENGE = $C5;
  S17_OP_UNLOCK_RESPONSE = $C6;

  S17_KEY_ID_MIN = 1;
  S17_KEY_ID_MAX = 11;
  S17_KEY_ID_VALID_MAX = 14;

function S17Crc16(const AData: TBytes; AOffset, ALen: Integer): Word;
function S17Crc32(const AData: TBytes; AOffset, ALen: Integer): Cardinal;
function S17BuildVucDescriptor(AOpcode, AKind: Byte; AByteLen, AExtra34,
  AExtra38: Cardinal): TBytes;
function S17ParseVucStatus(const AStatus: TBytes; out ACode, ASubCode: Byte): Boolean;
function S17IsAcceptedStatus(ACode, ASubCode: Byte): Boolean;
function S17BuildUnlockResponse(const AChallenge: TBytes; AKeyId: Integer;
  out AResponse, ASessionKey: TBytes): Boolean;
function S17TransformVucDescriptor(const ADescriptor, ASessionKey: TBytes): TBytes;

implementation

function S17Crc16(const AData: TBytes; AOffset, ALen: Integer): Word;
var
  I, J: Integer;
  Crc: Word;
  B: Byte;
begin
  Crc := 0;
  if (AOffset < 0) or (ALen <= 0) then
    Exit(0);
  if AOffset + ALen > Length(AData) then
    ALen := Length(AData) - AOffset;
  for I := 0 to ALen - 1 do
  begin
    B := AData[AOffset + I];
    Crc := Crc xor (Word(B) shl 8);
    for J := 1 to 8 do
    begin
      if (Crc and $8000) <> 0 then
        Crc := Word((Cardinal(Crc) shl 1) xor $1021)
      else
        Crc := Word(Cardinal(Crc) shl 1);
    end;
  end;
  Result := Crc;
end;

function S17Crc32(const AData: TBytes; AOffset, ALen: Integer): Cardinal;
var
  I, J: Integer;
  Crc, D, X: Cardinal;
begin
  Crc := 0;
  if (AOffset < 0) or (ALen <= 0) then
    Exit(0);
  if AOffset + ALen > Length(AData) then
    ALen := Length(AData) - AOffset;
  I := 0;
  while I + 4 <= ALen do
  begin
    D := Cardinal(AData[AOffset + I]) or
         (Cardinal(AData[AOffset + I + 1]) shl 8) or
         (Cardinal(AData[AOffset + I + 2]) shl 16) or
         (Cardinal(AData[AOffset + I + 3]) shl 24);
    for J := 0 to 31 do
    begin
      X := (Crc shr 31) xor D;
      Crc := Crc shl 1;
      D := D shr 1;
      if (X and 1) <> 0 then
        Crc := Crc xor $04C11DB7;
    end;
    Inc(I, 4);
  end;
  Result := Crc;
end;

procedure WriteLe32(var AData: TBytes; AOffset: Integer; AValue: Cardinal);
begin
  AData[AOffset] := Byte(AValue and $FF);
  AData[AOffset + 1] := Byte((AValue shr 8) and $FF);
  AData[AOffset + 2] := Byte((AValue shr 16) and $FF);
  AData[AOffset + 3] := Byte((AValue shr 24) and $FF);
end;

function S17BuildVucDescriptor(AOpcode, AKind: Byte; AByteLen, AExtra34,
  AExtra38: Cardinal): TBytes;
var
  Crc: Word;
begin
  SetLength(Result, S17_DESC_SIZE);
  FillChar(Result[0], S17_DESC_SIZE, 0);
  Result[0] := AKind;
  WriteLe32(Result, $28, AByteLen div 4);
  WriteLe32(Result, $30, AOpcode);
  WriteLe32(Result, $34, AExtra34);
  WriteLe32(Result, $38, AExtra38);
  Crc := S17Crc16(Result, 0, S17_DESC_SIZE);
  // Хранится в big-endian по смещениям +0x3e/+0x3f; младшее слово +0x3c равно нулю.
  Result[$3E] := Byte(Crc shr 8);
  Result[$3F] := Byte(Crc and $FF);
end;

function S17ParseVucStatus(const AStatus: TBytes; out ACode, ASubCode: Byte): Boolean;
begin
  ACode := 0;
  ASubCode := 0;
  Result := Length(AStatus) >= 16;
  if not Result then
    Exit;
  ACode := Byte(((AStatus[15] and 1) shl 7) or (AStatus[14] shr 1));
  ASubCode := Byte((AStatus[15] shr 1) and 7);
end;

function S17IsAcceptedStatus(ACode, ASubCode: Byte): Boolean;
begin
  Result := ((ACode = $0B) and (ASubCode = 1)) or
            ((ACode = $10) and (ASubCode = 1)) or
            ((ACode = $11) and (ASubCode = 1)) or
            ((ACode = $FE) and (ASubCode = 0)) or
            ((ACode = 0) and (ASubCode = 0));
end;

function S17BuildUnlockResponse(const AChallenge: TBytes; AKeyId: Integer;
  out AResponse, ASessionKey: TBytes): Boolean;
var
  Modulus, Exponent, Base, Dle, First, Enc, Tmp, Iv, Combined: TBytes;
  Key: TBytes;
  I, J: Integer;
  Crc, ExpectedCrc: Cardinal;
begin
  Result := False;
  SetLength(AResponse, 0);
  SetLength(ASessionKey, 0);
  if Length(AChallenge) < 1024 then
    Exit;
  if not S17GetKeyBlocks(AKeyId, Modulus, Exponent) then
    Exit;
  if (Length(Modulus) <> 512) or (Length(Exponent) <> 512) then
    Exit;

  Base := Copy(AChallenge, 0, 512);
  Dle := BigModPowLe(Base, Exponent, Modulus);
  if Length(Dle) <> 512 then
    Exit;

  // CRC challenge считается по результату RSA + challenge[512..1019] + 4 нулевых байта.
  SetLength(Combined, 1024);
  Move(Dle[0], Combined[0], 512);
  Move(AChallenge[512], Combined[512], 508);
  FillChar(Combined[1020], 4, 0);
  ExpectedCrc := Cardinal(AChallenge[1020]) or
                 (Cardinal(AChallenge[1021]) shl 8) or
                 (Cardinal(AChallenge[1022]) shl 16) or
                 (Cardinal(AChallenge[1023]) shl 24);
  if S17Crc32(Combined, 0, 1024) <> ExpectedCrc then
    Exit;

  // Ключ AES-256 = XOR(8 x 32 байта модуля) XOR XOR(8 x 32 байта Dle)
  SetLength(Key, 32);
  FillChar(Key[0], 32, 0);
  for I := 0 to 7 do
    for J := 0 to 31 do
      Key[J] := Byte(Key[J] xor Modulus[I * 32 + J]);
  for I := 0 to 7 do
    for J := 0 to 31 do
      Key[J] := Byte(Key[J] xor Dle[I * 32 + J]);

  Iv := S17ConstantsIv;
  if Length(Iv) <> 16 then
    Exit;
  First := Copy(Dle, 0, 256);
  Enc := Aes256CbcEncrypt(Key, Iv, First);
  if Length(Enc) <> 256 then
    Exit;

  SetLength(AResponse, 512);
  Move(Enc[0], AResponse[0], 256);
  Move(Dle[256], AResponse[256], 252);

  Tmp := Copy(Dle, 0, 512);
  FillChar(Tmp[508], 4, 0);
  Crc := S17Crc32(Tmp, 0, 512);
  AResponse[508] := Byte(Crc and $FF);
  AResponse[509] := Byte((Crc shr 8) and $FF);
  AResponse[510] := Byte((Crc shr 16) and $FF);
  AResponse[511] := Byte((Crc shr 24) and $FF);
  ASessionKey := Copy(Key, 0, 32);
  Result := True;
end;

function S17TransformVucDescriptor(const ADescriptor, ASessionKey: TBytes): TBytes;
var
  Op: Byte;
  Crc: Word;
  Iv, Plain, Cipher: TBytes;
begin
  Result := Copy(ADescriptor, 0, Length(ADescriptor));
  if Length(Result) <> S17_DESC_SIZE then
    Exit;
  Op := Result[$30];
  // Эти опкоды VLO никогда не шифрует даже при активном session key.
  if (Op = $00) or (Op = $80) or (Op = $C4) or (Op = $C5) or
    (Op = $C6) or (Op = $E0) or (Op = $FF) then
    Exit;
  if Length(ASessionKey) <> 32 then
    Exit;
  Result[0] := Byte((Result[0] and $0F) or $E0);
  Result[$3C] := 0;
  Result[$3D] := 0;
  Result[$3E] := 0;
  Result[$3F] := 0;
  Crc := S17Crc16(Result, 0, S17_DESC_SIZE);
  Result[$3E] := Byte(Crc shr 8);
  Result[$3F] := Byte(Crc and $FF);
  Plain := Copy(Result, $30, 16);
  Iv := S17ConstantsIv;
  if Length(Iv) <> 16 then
    raise EArgumentException.Create('S17 IV must be 16 bytes');
  Cipher := Aes256CbcEncrypt(ASessionKey, Iv, Plain);
  Move(Cipher[0], Result[$30], 16);
end;

end.
