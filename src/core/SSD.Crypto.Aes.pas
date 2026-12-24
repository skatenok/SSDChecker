unit SSD.Crypto.Aes;

{ Minimal AES-128 implementation (FIPS-197) with CBC encryption.
  Used for the SandForce vendor diagnostic unlock challenge-response. }

interface

uses
  System.SysUtils;

type
  TAesBlock = array[0..15] of Byte;

function Aes128EncryptBlock(const AKey, AInput: TBytes): TBytes;
function Aes128CbcEncrypt(const AKey, AIv, AData: TBytes): TBytes;
function Aes256CbcEncrypt(const AKey, AIv, AData: TBytes): TBytes;

implementation

const
  SBox: array[0..255] of Byte = (
    $63, $7C, $77, $7B, $F2, $6B, $6F, $C5, $30, $01, $67, $2B, $FE, $D7, $AB, $76,
    $CA, $82, $C9, $7D, $FA, $59, $47, $F0, $AD, $D4, $A2, $AF, $9C, $A4, $72, $C0,
    $B7, $FD, $93, $26, $36, $3F, $F7, $CC, $34, $A5, $E5, $F1, $71, $D8, $31, $15,
    $04, $C7, $23, $C3, $18, $96, $05, $9A, $07, $12, $80, $E2, $EB, $27, $B2, $75,
    $09, $83, $2C, $1A, $1B, $6E, $5A, $A0, $52, $3B, $D6, $B3, $29, $E3, $2F, $84,
    $53, $D1, $00, $ED, $20, $FC, $B1, $5B, $6A, $CB, $BE, $39, $4A, $4C, $58, $CF,
    $D0, $EF, $AA, $FB, $43, $4D, $33, $85, $45, $F9, $02, $7F, $50, $3C, $9F, $A8,
    $51, $A3, $40, $8F, $92, $9D, $38, $F5, $BC, $B6, $DA, $21, $10, $FF, $F3, $D2,
    $CD, $0C, $13, $EC, $5F, $97, $44, $17, $C4, $A7, $7E, $3D, $64, $5D, $19, $73,
    $60, $81, $4F, $DC, $22, $2A, $90, $88, $46, $EE, $B8, $14, $DE, $5E, $0B, $DB,
    $E0, $32, $3A, $0A, $49, $06, $24, $5C, $C2, $D3, $AC, $62, $91, $95, $E4, $79,
    $E7, $C8, $37, $6D, $8D, $D5, $4E, $A9, $6C, $56, $F4, $EA, $65, $7A, $AE, $08,
    $BA, $78, $25, $2E, $1C, $A6, $B4, $C6, $E8, $DD, $74, $1F, $4B, $BD, $8B, $8A,
    $70, $3E, $B5, $66, $48, $03, $F6, $0E, $61, $35, $57, $B9, $86, $C1, $1D, $9E,
    $E1, $F8, $98, $11, $69, $D9, $8E, $94, $9B, $1E, $87, $E9, $CE, $55, $28, $DF,
    $8C, $A1, $89, $0D, $BF, $E6, $42, $68, $41, $99, $2D, $0F, $B0, $54, $BB, $16);

  Rcon: array[1..10] of Byte = ($01, $02, $04, $08, $10, $20, $40, $80, $1B, $36);

type
  TAesRoundKeys = array[0..10] of TAesBlock;

function XTime(A: Byte): Byte; inline;
begin
  if (A and $80) <> 0 then
    Result := Byte((A shl 1) xor $1B)
  else
    Result := Byte(A shl 1);
end;

function SubWord(AWord: Cardinal): Cardinal; inline;
begin
  Result := (Cardinal(SBox[(AWord shr 24) and $FF]) shl 24) or
            (Cardinal(SBox[(AWord shr 16) and $FF]) shl 16) or
            (Cardinal(SBox[(AWord shr 8) and $FF]) shl 8) or
            Cardinal(SBox[AWord and $FF]);
end;

function RotWord(AWord: Cardinal): Cardinal; inline;
begin
  Result := (AWord shl 8) or (AWord shr 24);
end;

procedure ExpandKey(const AKey: TBytes; out ARoundKeys: TAesRoundKeys);
var
  W: array[0..43] of Cardinal;
  I, C: Integer;
  Temp: Cardinal;
begin
  if Length(AKey) <> 16 then
    raise EArgumentException.Create('AES-128 key must be 16 bytes');
  for I := 0 to 3 do
    W[I] := (Cardinal(AKey[I * 4]) shl 24) or (Cardinal(AKey[I * 4 + 1]) shl 16) or
            (Cardinal(AKey[I * 4 + 2]) shl 8) or Cardinal(AKey[I * 4 + 3]);
  for I := 4 to 43 do
  begin
    Temp := W[I - 1];
    if (I mod 4) = 0 then
      Temp := SubWord(RotWord(Temp)) xor (Cardinal(Rcon[I div 4]) shl 24);
    W[I] := W[I - 4] xor Temp;
  end;
  for I := 0 to 10 do
    for C := 0 to 3 do
    begin
      ARoundKeys[I][C * 4] := Byte(W[I * 4 + C] shr 24);
      ARoundKeys[I][C * 4 + 1] := Byte(W[I * 4 + C] shr 16);
      ARoundKeys[I][C * 4 + 2] := Byte(W[I * 4 + C] shr 8);
      ARoundKeys[I][C * 4 + 3] := Byte(W[I * 4 + C]);
    end;
end;

procedure AddRoundKey(var S: TAesBlock; const ARoundKey: TAesBlock); inline;
var
  I: Integer;
begin
  for I := 0 to 15 do
    S[I] := S[I] xor ARoundKey[I];
end;

procedure SubBytes(var S: TAesBlock); inline;
var
  I: Integer;
begin
  for I := 0 to 15 do
    S[I] := SBox[S[I]];
end;

procedure ShiftRows(var S: TAesBlock);
var
  T: TAesBlock;
begin
  T := S;
  S[0] := T[0];
  S[4] := T[4];
  S[8] := T[8];
  S[12] := T[12];

  S[1] := T[5];
  S[5] := T[9];
  S[9] := T[13];
  S[13] := T[1];

  S[2] := T[10];
  S[6] := T[14];
  S[10] := T[2];
  S[14] := T[6];

  S[3] := T[15];
  S[7] := T[3];
  S[11] := T[7];
  S[15] := T[11];
end;

procedure MixColumns(var S: TAesBlock);
var
  C, I: Integer;
  A: array[0..3] of Byte;
  T: Byte;
begin
  for C := 0 to 3 do
  begin
    for I := 0 to 3 do
      A[I] := S[I + C * 4];
    T := A[0] xor A[1] xor A[2] xor A[3];
    S[C * 4] := A[0] xor T xor XTime(A[0] xor A[1]);
    S[C * 4 + 1] := A[1] xor T xor XTime(A[1] xor A[2]);
    S[C * 4 + 2] := A[2] xor T xor XTime(A[2] xor A[3]);
    S[C * 4 + 3] := A[3] xor T xor XTime(A[3] xor A[0]);
  end;
end;

procedure EncryptBlockWithKeys(const ARoundKeys: TAesRoundKeys; var S: TAesBlock);
var
  Round: Integer;
begin
  AddRoundKey(S, ARoundKeys[0]);
  for Round := 1 to 9 do
  begin
    SubBytes(S);
    ShiftRows(S);
    MixColumns(S);
    AddRoundKey(S, ARoundKeys[Round]);
  end;
  SubBytes(S);
  ShiftRows(S);
  AddRoundKey(S, ARoundKeys[10]);
end;

function BytesToBlock(const AData: TBytes; AOffset: Integer): TAesBlock;
var
  I: Integer;
begin
  for I := 0 to 15 do
    if AOffset + I <= High(AData) then
      Result[I] := AData[AOffset + I]
    else
      Result[I] := 0;
end;

function Aes128EncryptBlock(const AKey, AInput: TBytes): TBytes;
var
  RoundKeys: TAesRoundKeys;
  Block: TAesBlock;
  I: Integer;
begin
  if Length(AInput) <> 16 then
    raise EArgumentException.Create('AES-128 block must be 16 bytes');
  ExpandKey(AKey, RoundKeys);
  for I := 0 to 15 do
    Block[I] := AInput[I];
  EncryptBlockWithKeys(RoundKeys, Block);
  SetLength(Result, 16);
  for I := 0 to 15 do
    Result[I] := Block[I];
end;

function Aes128CbcEncrypt(const AKey, AIv, AData: TBytes): TBytes;
var
  RoundKeys: TAesRoundKeys;
  Prev, Block: TAesBlock;
  Offset, I: Integer;
begin
  if (Length(AKey) <> 16) or (Length(AIv) <> 16) then
    raise EArgumentException.Create('AES-128 CBC requires 16-byte key and IV');
  if (Length(AData) mod 16) <> 0 then
    raise EArgumentException.Create('AES-128 CBC data length must be a multiple of 16');
  ExpandKey(AKey, RoundKeys);
  SetLength(Result, Length(AData));
  Prev := BytesToBlock(AIv, 0);
  Offset := 0;
  while Offset < Length(AData) do
  begin
    Block := BytesToBlock(AData, Offset);
    for I := 0 to 15 do
      Block[I] := Block[I] xor Prev[I];
    EncryptBlockWithKeys(RoundKeys, Block);
    for I := 0 to 15 do
      Result[Offset + I] := Block[I];
    Prev := Block;
    Inc(Offset, 16);
  end;
end;


type
  TAes256RoundKeys = array[0..14] of TAesBlock;

procedure ExpandKey256(const AKey: TBytes; out ARoundKeys: TAes256RoundKeys);
var
  W: array[0..59] of Cardinal;
  I, C: Integer;
  Temp: Cardinal;
begin
  if Length(AKey) <> 32 then
    raise EArgumentException.Create('AES-256 key must be 32 bytes');
  for I := 0 to 7 do
    W[I] := (Cardinal(AKey[I * 4]) shl 24) or (Cardinal(AKey[I * 4 + 1]) shl 16) or
            (Cardinal(AKey[I * 4 + 2]) shl 8) or Cardinal(AKey[I * 4 + 3]);
  for I := 8 to 59 do
  begin
    Temp := W[I - 1];
    if (I mod 8) = 0 then
      Temp := SubWord(RotWord(Temp)) xor (Cardinal(Rcon[I div 8]) shl 24)
    else if (I mod 8) = 4 then
      Temp := SubWord(Temp);
    W[I] := W[I - 8] xor Temp;
  end;
  for I := 0 to 14 do
    for C := 0 to 3 do
    begin
      ARoundKeys[I][C * 4] := Byte(W[I * 4 + C] shr 24);
      ARoundKeys[I][C * 4 + 1] := Byte(W[I * 4 + C] shr 16);
      ARoundKeys[I][C * 4 + 2] := Byte(W[I * 4 + C] shr 8);
      ARoundKeys[I][C * 4 + 3] := Byte(W[I * 4 + C]);
    end;
end;

procedure EncryptBlockWithKeys256(const ARoundKeys: TAes256RoundKeys; var S: TAesBlock);
var
  Round: Integer;
begin
  AddRoundKey(S, ARoundKeys[0]);
  for Round := 1 to 13 do
  begin
    SubBytes(S);
    ShiftRows(S);
    MixColumns(S);
    AddRoundKey(S, ARoundKeys[Round]);
  end;
  SubBytes(S);
  ShiftRows(S);
  AddRoundKey(S, ARoundKeys[14]);
end;

function Aes256CbcEncrypt(const AKey, AIv, AData: TBytes): TBytes;
var
  RoundKeys: TAes256RoundKeys;
  Prev, Block: TAesBlock;
  Offset, I: Integer;
begin
  if (Length(AKey) <> 32) or (Length(AIv) <> 16) then
    raise EArgumentException.Create('AES-256 CBC requires 32-byte key and 16-byte IV');
  if (Length(AData) mod 16) <> 0 then
    raise EArgumentException.Create('AES-256 CBC data length must be a multiple of 16');
  ExpandKey256(AKey, RoundKeys);
  SetLength(Result, Length(AData));
  Prev := BytesToBlock(AIv, 0);
  Offset := 0;
  while Offset < Length(AData) do
  begin
    Block := BytesToBlock(AData, Offset);
    for I := 0 to 15 do
      Block[I] := Block[I] xor Prev[I];
    EncryptBlockWithKeys256(RoundKeys, Block);
    for I := 0 to 15 do
      Result[Offset + I] := Block[I];
    Prev := Block;
    Inc(Offset, 16);
  end;
end;
end.
