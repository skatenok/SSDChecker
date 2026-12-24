unit SSD.BigInt;

{ Минимальная поддержка беззнаковых целых фиксированного размера 4096 бит
  с возведением в степень по модулю через редукцию Монтгомери.
  Используется для challenge-response при разблокировке Phison S17. }

interface

uses
  System.SysUtils;

{ Вычисляет ABase^AExponent mod AModulus.
  ABase — 512-байтовое значение в little-endian (часть challenge).
  AExponent и AModulus — 512-байтовые значения в big-endian (блоки таблицы ключей).
  Результат — 512-байтовый остаток в little-endian. }
function BigModPowLe(const ABase: TBytes; const AExponent, AModulus: TBytes): TBytes;

implementation

{$Q-}
{$R-}

const
  Limbs = 128; // 128 * 32 = 4096 бит

type
  TLimbs = array[0..Limbs - 1] of Cardinal;
  TProduct = array[0..Limbs * 2] of Cardinal;

function CmpLimbs(const A, B: TLimbs): Integer;
var
  I: Integer;
begin
  for I := Limbs - 1 downto 0 do
  begin
    if A[I] <> B[I] then
    begin
      if A[I] > B[I] then
        Result := 1
      else
        Result := -1;
      Exit;
    end;
  end;
  Result := 0;
end;

procedure SubLimbs(var A: TLimbs; const B: TLimbs);
var
  I: Integer;
  Borrow: Int64;
  T: Int64;
begin
  Borrow := 0;
  for I := 0 to Limbs - 1 do
  begin
    T := Int64(A[I]) - Int64(B[I]) - Borrow;
    if T < 0 then
    begin
      A[I] := Cardinal(T + $100000000);
      Borrow := 1;
    end
    else
    begin
      A[I] := Cardinal(T);
      Borrow := 0;
    end;
  end;
end;

procedure DoubleMod(var A: TLimbs; const N: TLimbs);
var
  I: Integer;
  Carry, Next: Cardinal;
begin
  Carry := 0;
  for I := 0 to Limbs - 1 do
  begin
    Next := A[I] shr 31;
    A[I] := (A[I] shl 1) or Carry;
    Carry := Next;
  end;
  if (Carry <> 0) or (CmpLimbs(A, N) >= 0) then
    SubLimbs(A, N);
end;

procedure MontMul(const A, B, N: TLimbs; N0Inv: Cardinal; out R: TLimbs);
var
  T: TProduct;
  I, J, K: Integer;
  Carry, M, AI: Cardinal;
  S: UInt64;
  Borrow: Int64;
  TV: Int64;
begin
  FillChar(T, SizeOf(T), 0);

  for I := 0 to Limbs - 1 do
  begin
    AI := A[I];
    Carry := 0;
    for J := 0 to Limbs - 1 do
    begin
      S := UInt64(T[I + J]) + UInt64(AI) * B[J] + Carry;
      T[I + J] := Cardinal(S);
      Carry := Cardinal(S shr 32);
    end;
    T[I + Limbs] := Carry;
  end;

  for I := 0 to Limbs - 1 do
  begin
    M := T[I] * N0Inv;
    Carry := 0;
    for J := 0 to Limbs - 1 do
    begin
      S := UInt64(T[I + J]) + UInt64(M) * N[J] + Carry;
      T[I + J] := Cardinal(S);
      Carry := Cardinal(S shr 32);
    end;
    K := I + Limbs;
    while (Carry <> 0) and (K <= High(T)) do
    begin
      S := UInt64(T[K]) + Carry;
      T[K] := Cardinal(S);
      Carry := Cardinal(S shr 32);
      Inc(K);
    end;
  end;

  if T[Limbs * 2] <> 0 then
  begin
    // Результат имеет вид 2^4096 + low - N; вычитаем N только из младших limbs.
    Borrow := 0;
    for I := 0 to Limbs - 1 do
    begin
      TV := Int64(T[Limbs + I]) - Int64(N[I]) - Borrow;
      if TV < 0 then
      begin
        T[Limbs + I] := Cardinal(TV + $100000000);
        Borrow := 1;
      end
      else
      begin
        T[Limbs + I] := Cardinal(TV);
        Borrow := 0;
      end;
    end;
  end
  else
  begin
    for I := Limbs - 1 downto 0 do
    begin
      if T[Limbs + I] <> N[I] then
      begin
        if T[Limbs + I] > N[I] then
        begin
          Borrow := 0;
          for J := 0 to Limbs - 1 do
          begin
            TV := Int64(T[Limbs + J]) - Int64(N[J]) - Borrow;
            if TV < 0 then
            begin
              T[Limbs + J] := Cardinal(TV + $100000000);
              Borrow := 1;
            end
            else
            begin
              T[Limbs + J] := Cardinal(TV);
              Borrow := 0;
            end;
          end;
        end;
        Break;
      end;
    end;
  end;

  for I := 0 to Limbs - 1 do
    R[I] := T[Limbs + I];
end;

procedure BeBytesToLimbs(const AData: TBytes; out ALimbs: TLimbs);
var
  I, Base: Integer;
begin
  FillChar(ALimbs, SizeOf(ALimbs), 0);
  if Length(AData) < 512 then
    Exit;
  for I := 0 to Limbs - 1 do
  begin
    Base := 512 - (I + 1) * 4;
    ALimbs[I] := (Cardinal(AData[Base]) shl 24) or
                 (Cardinal(AData[Base + 1]) shl 16) or
                 (Cardinal(AData[Base + 2]) shl 8) or
                 Cardinal(AData[Base + 3]);
  end;
end;

procedure LeBytesToLimbs(const AData: TBytes; out ALimbs: TLimbs);
var
  I, Base: Integer;
begin
  FillChar(ALimbs, SizeOf(ALimbs), 0);
  if Length(AData) < 512 then
    Exit;
  for I := 0 to Limbs - 1 do
  begin
    Base := I * 4;
    ALimbs[I] := Cardinal(AData[Base]) or
                 (Cardinal(AData[Base + 1]) shl 8) or
                 (Cardinal(AData[Base + 2]) shl 16) or
                 (Cardinal(AData[Base + 3]) shl 24);
  end;
end;

procedure LimbsToLeBytes(const ALimbs: TLimbs; out AData: TBytes);
var
  I, Base: Integer;
  V: Cardinal;
begin
  SetLength(AData, 512);
  for I := 0 to Limbs - 1 do
  begin
    Base := I * 4;
    V := ALimbs[I];
    AData[Base] := Byte(V and $FF);
    AData[Base + 1] := Byte((V shr 8) and $FF);
    AData[Base + 2] := Byte((V shr 16) and $FF);
    AData[Base + 3] := Byte((V shr 24) and $FF);
  end;
end;

function BigModPowLe(const ABase: TBytes; const AExponent, AModulus: TBytes): TBytes;
var
  N, Base, BaseMod, RMod, R2, Res, One, Tmp: TLimbs;
  Table: array[0..15] of TLimbs;
  N0Inv, X: Cardinal;
  I, K, Bi: Integer;
  Nib: Integer;
  Started: Boolean;

  procedure MulInto(const A, B: TLimbs; var Dst: TLimbs);
  var
    T: TLimbs;
  begin
    MontMul(A, B, N, N0Inv, T);
    Dst := T;
  end;

  procedure ProcessNibble(ANib: Integer);
  var
    Sq: Integer;
  begin
    if (not Started) and (ANib = 0) then
      Exit;
    Started := True;
    for Sq := 1 to 4 do
      MulInto(Res, Res, Res);
    if ANib <> 0 then
      MulInto(Res, Table[ANib], Res);
  end;

begin
  Result := nil;
  if (Length(ABase) < 512) or (Length(AExponent) < 512) or (Length(AModulus) < 512) then
    Exit;

  BeBytesToLimbs(AModulus, N);
  if (N[0] and 1) = 0 then
    Exit;

  // Вычисляем N0Inv = -N^{-1} mod 2^32
  X := 1;
  for I := 1 to 5 do
    X := X * (Cardinal(2) - N[0] * X);
  N0Inv := Cardinal(0) - X;

  // R mod N и R^2 mod N, где R = 2^4096
  FillChar(RMod, SizeOf(RMod), 0);
  RMod[0] := 1;
  for I := 1 to 4096 do
    DoubleMod(RMod, N);
  R2 := RMod;
  for I := 1 to 4096 do
    DoubleMod(R2, N);

  LeBytesToLimbs(ABase, Base);
  if CmpLimbs(Base, N) >= 0 then
    SubLimbs(Base, N);
  BaseMod := Base;

  // Переводим основание в домен Монтгомери
  MontMul(BaseMod, R2, N, N0Inv, Base);

  // Предвычисляем степени 0..15 в домене Монтгомери
  Table[0] := RMod;
  Table[1] := Base;
  for I := 2 to 15 do
    MontMul(Table[I - 1], Base, N, N0Inv, Table[I]);

  Res := RMod;
  Started := False;
  for Bi := 0 to 511 do
  begin
    Nib := (AExponent[Bi] shr 4) and $0F;
    ProcessNibble(Nib);
    Nib := AExponent[Bi] and $0F;
    ProcessNibble(Nib);
  end;

  if not Started then
  begin
    // Показатель равен нулю: результат равен 1 mod N.
    FillChar(Res, SizeOf(Res), 0);
    Res[0] := 1;
    LimbsToLeBytes(Res, Result);
    Exit;
  end;

  // Выходим из домена Монтгомери
  FillChar(One, SizeOf(One), 0);
  One[0] := 1;
  MontMul(Res, One, N, N0Inv, Tmp);
  LimbsToLeBytes(Tmp, Result);
end;

end.
