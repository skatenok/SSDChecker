unit SSD.MainForm;

{ Modern VCL front-end for SSD Checker. All UI is created at runtime so the
  project builds from a plain .dpr without .dfm files. }

interface

uses
  System.SysUtils, System.Classes, System.StrUtils, System.UITypes,
  System.Win.Registry,
  Winapi.Windows, Winapi.Messages, Vcl.Graphics, Vcl.Controls, Vcl.Forms,
  Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.ComCtrls, Vcl.Menus, Vcl.Themes, Vcl.Clipbrd,
  SSD.Types, SSD.Utils, SSD.NandDb, SSD.Platform, SSD.WinApi, SSD.Service, SSD.Smart,
  SSD.FlashId, SSD.Report, SSD.Benchmark, SSD.H2Test, SSD.QuickTest,
  SSD.Update, SSD.I18n;

procedure EnableHighDpi;

type
  TControlAccess = class(TControl)
  public
    property Font;
    property ParentFont;
    property MouseCapture;
    property OnMouseWheel;
  end;

  // График с собственной двойной буферизацией: при перетаскивании
  // и масштабировании не мелькает фон.
  THtGraphView = class(TCustomControl)
  private
    FOnGraphPaint: TNotifyEvent;
    procedure WMEraseBkgnd(var Message: TWMEraseBkgnd); message WM_ERASEBKGND;
  protected
    procedure Paint; override;
  public
    constructor Create(AOwner: TComponent); override;
    property OnGraphPaint: TNotifyEvent read FOnGraphPaint write FOnGraphPaint;
  end;

  // Мягкая скруглённая вкладка-переключатель с акцентной полосой.
  THtModeTab = class(TPanel)
  private
    FActive: Boolean;
    FActiveBg, FActiveBorder, FActiveText: TColor;
    FIdleBg, FIdleBorder, FIdleText: TColor;
    procedure SetActive(AValue: Boolean);
  protected
    procedure Paint; override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure SetColors(AActiveBg, AActiveBorder, AActiveText: TColor;
      AIdleBg, AIdleBorder, AIdleText: TColor);
    property Active: Boolean read FActive write SetActive;
  end;

  TSnapshotCacheEntry = record
    Key: string;
    Snapshot: TDriveSnapshot;
  end;

  TThemePalette = record
    TopBg, LeftBg, MainBg, ControllerBarBg: TColor;
    Text, TextDim, SectionTitle, Hint, HintDim, Meta: TColor;
    ControllerAccent: TColor;
    Accent, AccentHover, AccentDisabled, AccentText: TColor;
    DriveSelBg, DriveSelBar, DriveText, DriveMeta: TColor;
    DangerText, AdminOk, AdminWarn: TColor;
    SegBg, SegText, SegActiveBg, SegActiveText: TColor;
  end;

  THtTestMode = (htmFull, htmQuick);

  TMainForm = class(TForm)
  private
    // Layout
    pnlTop, pnlLeft, pnlMain, pnlDrive, pnlTabs: TPanel;
    lblTitle, lblMadeBy, lblAuthorLink, lblAdmin, lblDrives, lblDrivesHint: TLabel;
    btnRefresh, btnUpdate: TButton;
    lbDrives: TListBox;
    lblModel, lblMeta: TLabel;
    lblBadge: TPanel;
    lblBadgeText: TLabel;
    pcMain: TPageControl;
    // Overview
    tabOverview, tabHealth, tabFlash, tabTools, tabVolume, tabReport: TTabSheet;
    pnlOvUpper, pnlOvLower, pnlOvTop, pnlOvController, pnlHealthTop, pnlFlashTop, pnlToolsTop: TPanel;
    spOvSplit, spHealthSplit, spFlashSplit: TSplitter;
    FColDragLV: TListView;
    FColDragCol, FColDragStartX, FColDragStartWidth: Integer;
    btnFullScan: TPanel;
    lblScanHint, lblOverviewController, lblHealthHint, lblController: TLabel;
    lblForcePrompt, lblForceNote: TLabel;
    pnlForceArrow: TPanel;
    lvOverview, lvHealth, lvBanks: TListView;
    mmSummary, mmHealthInfo, mmFlash, mmReportPreview: TMemo;
    btnHealthRefresh: TButton;
    cbController: TComboBox;
    btnFlash: TButton;
    // Tools
    sbTools: TScrollBox;
    gbTrim, gbHmb, gbBench, gbHTest, gbDanger: TGroupBox;
    lblTrimInfo, lblHmbInfo: TMemo;
    lblDanger, lblEraseInfo: TLabel;
    btnTrim, btnHmb, btnSecureErase: TButton;
    rbBenchRead, rbBenchFile: TRadioButton;
    lblBlock, lblQueue, lblSec, lblSize, lblPath, lblBenchStatus: TLabel;
    edtBlock, edtQueue, edtSeconds, edtSize, edtPath: TEdit;
    btnPath, btnBenchStart, btnBenchCancel: TButton;
    pbBench: TProgressBar;
    mmBenchRes: TMemo;
    // H2Test-режим (линейная запись и проверка свободного места)
    lblHtPath, lblHtFree, lblHtLimit, lblHtStatus: TLabel;
    edtHtPath, edtHtLimit: TEdit;
    btnHtPath, btnHtStart, btnHtCancel, btnHtDelete: TButton;
    chkHtAutoDelete: TCheckBox;
    lblHtPrecision: TLabel;
    rbHtPrecTime, rbHtPrecSize: TRadioButton;
    cbHtPrecision: TComboBox;
    lblHtSpeedStats: TLabel;
    pbHt: TProgressBar;
    pbHtGraph: TPaintBox;
    mmHtRes: TMemo;
    FHtFullForm: TForm;
    FHtFullTop: TPanel;
    FHtFullTitle, FHtFullHint, FHtFullStats: TLabel;
    FHtFullSave, FHtFullClose: TButton;
    FHtFullGraph: THtGraphView;
    FHtGraphMenu: TPopupMenu;
    miHtGraphOpen, miHtGraphSave: TMenuItem;
    FHtWorker: TThread;
    FHtTimer: TTimer;
    FHtZoomL, FHtZoomR: Double;
    FHtPanning: Boolean;
    FHtPanStartX: Integer;
    FHtPanStartL, FHtPanStartR: Double;
    FHtPanNextPaint: UInt64;
    // Быстрая проверка (аналог ValiDrive)
    pnlHtMode: TPanel;
    segHtFull, segHtQuick: THtModeTab;
    gbHQuick: TGroupBox;
    lblQuickPath, lblQuickInfo, lblQuickStatus: TLabel;
    edtQuickPath: TEdit;
    btnQuickPath, btnQuickStart, btnQuickCancel: TButton;
    pbQuick: TProgressBar;
    pbQuickMap: TPaintBox;
    mmQuickRes: TMemo;
    FHtMode: THtTestMode;
    FQuickRunning: Boolean;
    FQuickWorker: TThread;
    FQuickTimer: TTimer;
    FQuickCells: TArray<TQuickCellStatus>;
    FQuickPhase: TQuickCheckPhase;
    FQuickDone: Integer;
    FQuickResult: TQuickCheckResult;
    FHealthBaseText: string;
    // Report
    lblReportHint, lblReportPath: TLabel;
    btnSaveHtml, btnSaveJson, btnSaveMd: TButton;
    sbStatus: TStatusBar;
    FSnapCache: TArray<TSnapshotCacheEntry>;
    FCurrentCacheKey: string;
    FOverviewMenu, FTableMenu, FMemoMenu: TPopupMenu;
    miOverviewCopyRow, miOverviewCopyValue, miOverviewCopyAll: TMenuItem;
    miTableCopyRow, miTableCopyAll: TMenuItem;
    miMemoCopy, miMemoCopyAll: TMenuItem;
    FContextList: TListView;
    FContextMemo: TMemo;
    pnlDriveFilter, pnlTheme, pnlLang: TPanel;
    segFilterSsd, segFilterFlash, segFilterHdd, segFilterAll: TPanel;
    segThemeDark, segThemeLight, segLangRu, segLangEn: TPanel;
    FStyleDark, FStyleLight: TStyleManager.TStyleServicesHandle;

    FDb: TNandDatabase;
    FDrives: TArray<TDriveInfo>;
    FSnapshot: TDriveSnapshot;
    FBenchCancel: Boolean;
    FHtCancel, FHtRunning: Boolean;
    FHtAutoDeleteRun, FHtUpdatingPrec: Boolean;
    FHtPrecMode: THtPrecisionMode;
    FHtPrecTimeIdx, FHtPrecSizeIdx: Integer;
    FHtTotalBytes: UInt64;
    FHtSamples: TArray<TH2TestSample>;
    FHtTrackedFiles: TArray<string>;
    FBusy: Boolean;
    FUpdateThread: TThread;
    FUpdateBusy, FUpdateManual, FAutoUpdateChecked: Boolean;
    FShownInit: Boolean;
    FOvSplitInit: Boolean;
    FInitOvSplitPending: Boolean;
    FScale: Double;
    FDriveFilter: Integer;
    FThemeLight: Boolean;
    FPal: TThemePalette;

    function NewLabel(AParent: TWinControl; const ACaption: string; ALeft, ATop: Integer;
      ASize: Integer = 0; ABold: Boolean = False; AColor: TColor = clNone): TLabel;
    function NewButton(AParent: TWinControl; const ACaption: string;
      ALeft, ATop, AWidth, AHeight: Integer; AHandler: TNotifyEvent): TButton;
    function NewListView(AParent: TWinControl; const ACols: array of string;
      const AWidths: array of Integer): TListView;
    function NewInfoMemo(AParent: TWinControl; ALeft, ATop, AWidth, AHeight: Integer): TMemo;
    function NewTab(const ACaption: string): TTabSheet;
    function NewSplitter(AParent: TWinControl; AAlign: TAlign): TSplitter;
    procedure SplitterPaint(Sender: TObject);
    procedure pcMainDrawTab(Control: TCustomTabControl; TabIndex: Integer; const Rect: TRect; Active: Boolean);
    function TableFlexCol(ALV: TListView): Integer;
    function ColumnMinWidth(ALV: TListView; ACol: Integer): Integer;
    function ColumnBoundaryAt(ALV: TListView; X: Integer): Integer;
    procedure ApplyColumnWidth(ALV: TListView; ACol, ANewWidth: Integer);
    procedure LVColumnMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure LVColumnMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure LVColumnMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure LVColumnMouseLeave(Sender: TObject);
    procedure BuildUI;
    procedure ApplyDesignScale;
    procedure DetachParentFonts(AControl: TControl);
    procedure ScaleControlTree(AControl: TControl; AScale: Double);
    function PX(AValue: Integer): Integer;
    function MakeSegment(AParent: TPanel; const ACaption: string; ALeft, AWidth: Integer;
      AHandler: TNotifyEvent; ATag: Integer): TPanel;
    procedure InitPalette;
    procedure LoadThemeStyle(ALight: Boolean);
    procedure ApplyThemeColors;
    procedure ApplyTheme(ALight: Boolean);
    procedure UpdateSegmentColors;
    procedure segFilterClick(Sender: TObject);
    procedure segThemeClick(Sender: TObject);
    procedure segLangClick(Sender: TObject);
    procedure ApplyLanguage;
    procedure BuildOverviewTab;
    procedure BuildHealthTab;
    procedure BuildFlashTab;
    procedure BuildToolsTab;
    procedure BuildVolumeCheckTab;
    procedure BuildReportTab;
    procedure ApplySelectedDrivePaths;

    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure WndProc(var Message: TMessage); override;
    procedure FormResize(Sender: TObject);
    procedure ForceTaskbarButton;
    procedure FixLayout;
    procedure lbDrivesDrawItem(Control: TWinControl; Index: Integer; Rect: TRect;
      State: TOwnerDrawState);
    procedure lbDrivesClick(Sender: TObject);
    procedure btnRefreshClick(Sender: TObject);
    procedure btnUpdateClick(Sender: TObject);
    procedure lblAuthorLinkClick(Sender: TObject);
    procedure lblForceArrowClick(Sender: TObject);
    procedure UpdateAutoCheck;
    procedure StartUpdateCheck(AManual: Boolean);
    procedure StartUpdateDownload(const AInfo: TUpdateInfo);
    procedure FinishUpdateWork;
    procedure HandleUpdateAvailable(const AInfo: TUpdateInfo; AManual: Boolean);
    procedure HandleUpdateNone(AManual: Boolean; const AError: string);
    procedure HandleUpdateDownloaded(const AInstallerPath, AVersion: string);
    procedure HandleUpdateDownloadFailed(const AError: string);
    procedure btnFullScanClick(Sender: TObject);
    procedure btnFullScanMouseEnter(Sender: TObject);
    procedure btnFullScanMouseLeave(Sender: TObject);
    procedure lvOverviewKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure lvOverviewMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure miOverviewMenuPopup(Sender: TObject);
    procedure miOverviewCopyRowClick(Sender: TObject);
    procedure miOverviewCopyValueClick(Sender: TObject);
    procedure miOverviewCopyAllClick(Sender: TObject);
    procedure CopyOverviewRow(AIncludeParam: Boolean);
    procedure InitCopyMenus;
    procedure CopyListRow(AList: TListView; AIncludeParam: Boolean);
    procedure CopyListAll(AList: TListView);
    procedure lvTableKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure lvTableMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure miTableMenuPopup(Sender: TObject);
    procedure miTableCopyRowClick(Sender: TObject);
    procedure miTableCopyAllClick(Sender: TObject);
    procedure MemoContextPopup(Sender: TObject; MousePos: TPoint; var Handled: Boolean);
    procedure MemoKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure miMemoCopyClick(Sender: TObject);
    procedure miMemoCopyAllClick(Sender: TObject);
    procedure btnHealthRefreshClick(Sender: TObject);
    procedure btnFlashClick(Sender: TObject);
    procedure btnTrimClick(Sender: TObject);
    procedure btnHmbClick(Sender: TObject);
    procedure btnPathClick(Sender: TObject);
    procedure btnBenchStartClick(Sender: TObject);
    procedure btnBenchCancelClick(Sender: TObject);
    procedure btnHtPathClick(Sender: TObject);
    procedure btnHtStartClick(Sender: TObject);
    procedure btnHtCancelClick(Sender: TObject);
    procedure btnHtDeleteClick(Sender: TObject);
    procedure rbHtPrecClick(Sender: TObject);
    procedure cbHtPrecisionChange(Sender: TObject);
    procedure UpdateHtPrecisionItems;
    procedure UpdateHtGraphPrecision;
    function CalcHtSpeedStats(APhase: TH2TestPhase; out AAvg, AMin, AMax: Double): Boolean;
    procedure UpdateHtSpeedStatsLabel;
    procedure segHtModeClick(Sender: TObject);
    procedure UpdateHtModeColors;
    procedure UpdateQuickInfo;
    procedure edtQuickPathChange(Sender: TObject);
    procedure btnQuickPathClick(Sender: TObject);
    procedure btnQuickStartClick(Sender: TObject);
    procedure btnQuickCancelClick(Sender: TObject);
    procedure QuickMapPaint(Sender: TObject);
    procedure QuickTimerTick(Sender: TObject);
    procedure UpdateQuickFromWorker;
    procedure FinishQuickTest;
    procedure ShowQuickResultText;
    procedure ResetQuickResult;
    procedure edtHtPathChange(Sender: TObject);
    procedure HtGraphPaint(Sender: TObject);
    procedure HtGraphClick(Sender: TObject);
    procedure HtGraphMenuOpenClick(Sender: TObject);
    procedure HtGraphMenuSaveClick(Sender: TObject);
    procedure HtFullGraphPaint(Sender: TObject);
    procedure HtFullFormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure HtFullFormResize(Sender: TObject);
    procedure btnHtFullSaveClick(Sender: TObject);
    procedure btnHtFullCloseClick(Sender: TObject);
    procedure ShowHtFullGraph;
    procedure SaveHtGraphInteractive;
    procedure DrawHtGraph(ACanvas: TCanvas; AWidth, AHeight: Integer; AScale: Double;
      AViewL, AViewR: Double);
    procedure HtTimerTick(Sender: TObject);
    procedure UpdateHtFromWorker;
    procedure FinishHtTest;
    procedure AddHtSample(const ASample: TH2TestSample);
    procedure HtFullGraphMouseWheel(Sender: TObject; Shift: TShiftState;
      WheelDelta: Integer; MousePos: TPoint; var Handled: Boolean);
    function HtFullGraphZoomAt(AWheelDelta: Integer;
      const AScreenPos: TPoint): Boolean;
    procedure HtFullGraphMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure HtFullGraphMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure HtFullGraphMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure HtFullGraphDblClick(Sender: TObject);
    procedure HtFullGraphZoom(AAnchorFrac, AFactor: Double);
    procedure UpdateHtGraphCursor;
    procedure UpdateHtFreeSpace;
    procedure UpdateHtDeleteButton;
    procedure ResetHtFullResult;
    procedure AddHtTrackedFile(const APath: string);
    procedure btnSecureEraseClick(Sender: TObject);
    procedure btnSaveHtmlClick(Sender: TObject);
    procedure btnSaveJsonClick(Sender: TObject);
    procedure btnSaveMdClick(Sender: TObject);

    procedure RefreshDrives;
    procedure SelectDrive(AItemIndex: Integer);
    procedure SetSnapshot(ANew: TDriveSnapshot);
    function ClipCacheKey(const D: TDriveInfo): string;
    function FindCachedSnapshot(const AKey: string): TDriveSnapshot;
    procedure CacheSnapshot(ASnap: TDriveSnapshot);
    procedure UpdateSnapshotCache;
    procedure ClearSnapshotCache;
    procedure UpdateAll;
    procedure UpdateHeader;
    procedure UpdateOverview;
    procedure UpdateHealth;
    function HealthInfoTextForItem(Item: TListItem): string;
    procedure ShowHealthInfoForItem(Item: TListItem);
    procedure lvHealthClick(Sender: TObject);
    procedure UpdateFlashTab;
    procedure UpdateTools;
    procedure UpdateReportPreview;
    function CurrentForceController: string;
    function CurrentDriveIndex: Integer;
    function CollectFull(AUpdateUI: Boolean): Boolean;
    procedure SaveReportAs(const AExt: string);
    procedure SetBusy(ABusy: Boolean);
  public
    constructor Create(AOwner: TComponent); override;
  end;

var
  MainForm: TMainForm;

implementation

uses
  System.Math, System.SyncObjs, Vcl.Imaging.pngimage;

const
  IOCTL_STORAGE_GET_DEVICE_NUMBER_ = $002D1080;
  // Градации точности графика проверки объёма.
  HT_TIME_PREC_S: array[0..5] of Double = (0.1, 0.25, 0.5, 1, 5, 10);
  HT_SIZE_PREC_MB: array[0..5] of Double = (1, 2.5, 5, 10, 50, 100);
  HT_TIME_LABEL_RU: array[0..5] of string = ('0,1 с', '0,25 с', '0,5 с', '1 с', '5 с', '10 с');
  HT_TIME_LABEL_EN: array[0..5] of string = ('0.1 s', '0.25 s', '0.5 s', '1 s', '5 s', '10 s');
  HT_SIZE_LABEL_RU: array[0..5] of string = ('1 МБ', '2,5 МБ', '5 МБ', '10 МБ', '50 МБ', '100 МБ');
  HT_SIZE_LABEL_EN: array[0..5] of string = ('1 MB', '2.5 MB', '5 MB', '10 MB', '50 MB', '100 MB');

type
  TStorageDeviceNumberInfo = record
    DeviceType: Cardinal;
    DeviceNumber: Cardinal;
    PartitionNumber: Cardinal;
  end;

constructor THtGraphView.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  DoubleBuffered := True;
  ControlStyle := ControlStyle + [csOpaque];
end;

constructor THtModeTab.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  BevelOuter := bvNone;
  StyleElements := [];
  Alignment := taCenter;
  Cursor := crHandPoint;
  ParentFont := False;
  Font.Name := 'Segoe UI';
  Font.Size := 10;
  Font.Style := [];
  FActive := False;
  FActiveBg := clHighlight;
  FActiveBorder := clHighlight;
  FActiveText := clHighlightText;
  FIdleBg := clBtnFace;
  FIdleBorder := clBtnShadow;
  FIdleText := clBtnText;
end;

procedure THtModeTab.SetActive(AValue: Boolean);
begin
  if FActive = AValue then
    Exit;
  FActive := AValue;
  Invalidate;
end;

procedure THtModeTab.SetColors(AActiveBg, AActiveBorder, AActiveText: TColor;
  AIdleBg, AIdleBorder, AIdleText: TColor);
begin
  FActiveBg := AActiveBg;
  FActiveBorder := AActiveBorder;
  FActiveText := AActiveText;
  FIdleBg := AIdleBg;
  FIdleBorder := AIdleBorder;
  FIdleText := AIdleText;
  Invalidate;
end;

procedure THtModeTab.Paint;
var
  R, TextR: TRect;
  C: TCanvas;
  Bg, Border, TxtColor: TColor;
  BarH, Pad: Integer;
begin
  C := Canvas;
  R := ClientRect;
  C.Brush.Style := bsSolid;
  if Parent is TPanel then
    C.Brush.Color := TPanel(Parent).Color
  else
    C.Brush.Color := FIdleBg;
  C.FillRect(R);

  if FActive then
  begin
    Bg := FActiveBg;
    Border := FActiveBorder;
    TxtColor := FActiveText;
  end
  else
  begin
    Bg := FIdleBg;
    Border := FIdleBorder;
    TxtColor := FIdleText;
  end;

  C.Brush.Style := bsSolid;
  C.Brush.Color := Bg;
  C.Pen.Style := psSolid;
  C.Pen.Width := 1;
  C.Pen.Color := Border;
  // Прямые вкладки без скругления.
  C.Rectangle(R.Left + 1, R.Top + 1, R.Right - 1, R.Bottom - 1);

  // Акцентная полоска снизу у выбранной вкладки.
  if FActive then
  begin
    BarH := Max(2, R.Height div 12);
    C.Pen.Style := psClear;
    C.Brush.Color := FActiveBorder;
    C.FillRect(Rect(R.Left + 2, R.Bottom - BarH - 1,
      R.Right - 2, R.Bottom - 1));
  end;

  TextR := R;
  Pad := Max(2, R.Height div 8);
  Inc(TextR.Left, Pad);
  Dec(TextR.Right, Pad);
  C.Brush.Style := bsClear;
  C.Pen.Style := psClear;
  C.Font.Assign(Font);
  C.Font.Style := [];
  C.Font.Color := TxtColor;
  DrawText(C.Handle, PChar(Caption), -1, TextR,
    DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS or DT_NOPREFIX);
end;

procedure THtGraphView.WMEraseBkgnd(var Message: TWMEraseBkgnd);
begin
  // Фон полностью перерисовывается в Paint — не даём Windows стирать область отдельно.
  Message.Result := 1;
end;

procedure THtGraphView.Paint;
begin
  inherited;
  if Assigned(FOnGraphPaint) then
    FOnGraphPaint(Self);
end;

function VolumeRootForDisk(ADiskIndex: Integer): string;
var
  Buf: array[0..1023] of Char;
  Len, I: DWORD;
  Root, Target: string;
  H: THandle;
  SDN: TStorageDeviceNumberInfo;
  Bytes: DWORD;
begin
  Result := '';
  if ADiskIndex < 0 then
    Exit;
  Len := GetLogicalDriveStrings(SizeOf(Buf) div SizeOf(Char) - 1, Buf);
  if Len = 0 then
    Exit;
  I := 0;
  while I < Len do
  begin
    Root := PChar(@Buf[I]);
    Inc(I, Length(Root) + 1);
    if (Length(Root) < 2) or (Root[2] <> ':') then
      Continue;
    // Пропускаем пустые/недоступные тома (например, кардридер без карты или CD-ROM).
    if not DirectoryExists(Root) then
      Continue;
    case GetDriveType(PChar(Root)) of
      DRIVE_FIXED, DRIVE_REMOVABLE, DRIVE_RAMDISK:
        ;
    else
      Continue;
    end;
    Target := '\\.\' + Copy(Root, 1, 2);
    H := CreateFile(PChar(Target), 0, FILE_SHARE_READ or FILE_SHARE_WRITE, nil,
      OPEN_EXISTING, 0, 0);
    if H = INVALID_HANDLE_VALUE then
      Continue;
    try
      Bytes := 0;
      FillChar(SDN, SizeOf(SDN), 0);
      if DeviceIoControl(H, IOCTL_STORAGE_GET_DEVICE_NUMBER_, nil, 0,
        @SDN, SizeOf(SDN), Bytes, nil) and
        (SDN.DeviceNumber = Cardinal(ADiskIndex)) then
      begin
        Result := Root;
        Exit;
      end;
    finally
      CloseHandle(H);
    end;
  end;
end;

type
  TH2TestWorker = class(TThread)
  private
    FCfg: TH2TestConfig;
    FResult: TH2TestResult;
    FLock: TCriticalSection;
    FQueuedSamples: TArray<TH2TestSample>;
    FPendingPhase: TH2TestPhase;
    FPendingDone, FPendingTotal: UInt64;
    FPendingElapsed: Double;
    FPendingSpeed: Double;
    FHasProgress: Boolean;
    FCancelFlag: Integer;
    procedure Progress(const ASample: TH2TestSample; APhase: TH2TestPhase;
      ADoneBytes, ATotalBytes: UInt64; AElapsedSec: Double);
    function CancelRequested: Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(const ACfg: TH2TestConfig);
    destructor Destroy; override;
    procedure RequestCancel;
    function TakeProgress(out APhase: TH2TestPhase; out ADoneBytes, ATotalBytes: UInt64;
      out AElapsedSec, ASpeedMBps: Double; out ASamples: TArray<TH2TestSample>): Boolean;
    property TestResult: TH2TestResult read FResult;
  end;

constructor TH2TestWorker.Create(const ACfg: TH2TestConfig);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FCfg := ACfg;
  FLock := TCriticalSection.Create;
  FCancelFlag := 0;
end;

destructor TH2TestWorker.Destroy;
begin
  FLock.Free;
  inherited;
end;

procedure TH2TestWorker.RequestCancel;
begin
  InterlockedExchange(FCancelFlag, 1);
end;

function TH2TestWorker.CancelRequested: Boolean;
begin
  Result := InterlockedCompareExchange(FCancelFlag, 0, 0) <> 0;
end;

procedure TH2TestWorker.Progress(const ASample: TH2TestSample; APhase: TH2TestPhase;
  ADoneBytes, ATotalBytes: UInt64; AElapsedSec: Double);
begin
  FLock.Enter;
  try
    SetLength(FQueuedSamples, Length(FQueuedSamples) + 1);
    FQueuedSamples[High(FQueuedSamples)] := ASample;
    FPendingPhase := APhase;
    FPendingDone := ADoneBytes;
    FPendingTotal := ATotalBytes;
    FPendingElapsed := AElapsedSec;
    FPendingSpeed := ASample.SpeedMBps;
    FHasProgress := True;
  finally
    FLock.Leave;
  end;
end;

function TH2TestWorker.TakeProgress(out APhase: TH2TestPhase;
  out ADoneBytes, ATotalBytes: UInt64; out AElapsedSec, ASpeedMBps: Double;
  out ASamples: TArray<TH2TestSample>): Boolean;
begin
  FLock.Enter;
  try
    Result := FHasProgress;
    APhase := FPendingPhase;
    ADoneBytes := FPendingDone;
    ATotalBytes := FPendingTotal;
    AElapsedSec := FPendingElapsed;
    ASpeedMBps := FPendingSpeed;
    ASamples := FQueuedSamples;
    SetLength(FQueuedSamples, 0);
    FHasProgress := False;
  finally
    FLock.Leave;
  end;
end;

procedure TH2TestWorker.Execute;
begin
  FResult := RunH2Test(FCfg,
    procedure(const ASample: TH2TestSample; APhase: TH2TestPhase;
      ADoneBytes, ATotalBytes: UInt64; AElapsedSec: Double)
    begin
      Progress(ASample, APhase, ADoneBytes, ATotalBytes, AElapsedSec);
    end,
    function: Boolean
    begin
      Result := CancelRequested;
    end,
    nil);
end;

type
  THtQuickWorker = class(TThread)
  private
    FFolder: string;
    FLimitBytes: UInt64;
    FResult: TQuickCheckResult;
    FLock: TCriticalSection;
    FCells: TArray<TQuickCellStatus>;
    FPhase: TQuickCheckPhase;
    FDone: Integer;
    FHasProgress: Boolean;
    FCancelFlag: Integer;
    procedure Progress(ACellIndex: Integer; AStatus: TQuickCellStatus;
      APhase: TQuickCheckPhase; ADone, ATotal: Integer);
    function CancelRequested: Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(const AFolder: string; ALimitBytes: UInt64);
    destructor Destroy; override;
    procedure RequestCancel;
    function TakeProgress(out ACells: TArray<TQuickCellStatus>;
      out APhase: TQuickCheckPhase; out ADone: Integer): Boolean;
    property TestResult: TQuickCheckResult read FResult;
  end;

constructor THtQuickWorker.Create(const AFolder: string; ALimitBytes: UInt64);
var
  I: Integer;
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FFolder := AFolder;
  FLimitBytes := ALimitBytes;
  FLock := TCriticalSection.Create;
  FCancelFlag := 0;
  SetLength(FCells, QCHECK_CELL_COUNT);
  for I := 0 to High(FCells) do
    FCells[I] := qcsPending;
  FPhase := qcpWrite;
  FDone := 0;
  FHasProgress := False;
end;

destructor THtQuickWorker.Destroy;
begin
  FLock.Free;
  inherited;
end;

procedure THtQuickWorker.RequestCancel;
begin
  InterlockedExchange(FCancelFlag, 1);
end;

function THtQuickWorker.CancelRequested: Boolean;
begin
  Result := InterlockedCompareExchange(FCancelFlag, 0, 0) <> 0;
end;

procedure THtQuickWorker.Progress(ACellIndex: Integer;
  AStatus: TQuickCellStatus; APhase: TQuickCheckPhase;
  ADone, ATotal: Integer);
begin
  FLock.Enter;
  try
    if (ACellIndex >= 0) and (ACellIndex < Length(FCells)) then
      FCells[ACellIndex] := AStatus;
    FPhase := APhase;
    FDone := ADone;
    FHasProgress := True;
  finally
    FLock.Leave;
  end;
end;

function THtQuickWorker.TakeProgress(out ACells: TArray<TQuickCellStatus>;
  out APhase: TQuickCheckPhase; out ADone: Integer): Boolean;
begin
  FLock.Enter;
  try
    Result := FHasProgress;
    ACells := FCells;
    APhase := FPhase;
    ADone := FDone;
    FHasProgress := False;
  finally
    FLock.Leave;
  end;
end;

procedure THtQuickWorker.Execute;
begin
  FResult := RunQuickCheck(FFolder, FLimitBytes,
    procedure(ACellIndex: Integer; AStatus: TQuickCellStatus;
      APhase: TQuickCheckPhase; ADone, ATotal: Integer)
    begin
      Progress(ACellIndex, AStatus, APhase, ADone, ATotal);
    end,
    function: Boolean
    begin
      Result := CancelRequested;
    end);
end;

function GetSystemDpiValue: Integer;
var
  DC: HDC;
begin
  Result := 96;
  DC := GetDC(0);
  if DC <> 0 then
  begin
    Result := GetDeviceCaps(DC, LOGPIXELSX);
    ReleaseDC(0, DC);
  end;
  if Result <= 0 then
    Result := 96;
end;

procedure EnableHighDpi;
type
  TSetProcessDpiAwarenessContext = function(AValue: THandle): BOOL; stdcall;
  TSetProcessDPIAware = function: BOOL; stdcall;
var
  User32: HMODULE;
  ProcCtx: TSetProcessDpiAwarenessContext;
  ProcOld: TSetProcessDPIAware;
begin
  User32 := GetModuleHandle('user32.dll');
  if User32 = 0 then
    Exit;
  ProcCtx := TSetProcessDpiAwarenessContext(GetProcAddress(User32, 'SetProcessDpiAwarenessContext'));
  if Assigned(ProcCtx) then
    // DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = -4
    if ProcCtx(THandle(-4)) then
      Exit;
  ProcOld := TSetProcessDPIAware(GetProcAddress(User32, 'SetProcessDPIAware'));
  if Assigned(ProcOld) then
    ProcOld();
end;

{ ---------------------------------------------------------------------------
  Small control factories
  --------------------------------------------------------------------------- }
function TMainForm.NewLabel(AParent: TWinControl; const ACaption: string; ALeft, ATop: Integer;
  ASize: Integer; ABold: Boolean; AColor: TColor): TLabel;
begin
  Result := TLabel.Create(Self);
  Result.Parent := AParent;
  Result.Caption := ACaption;
  Result.Left := ALeft;
  Result.Top := ATop;
  Result.Transparent := True;
  if ASize > 0 then
    Result.Font.Size := ASize;
  if ABold then
    Result.Font.Style := [fsBold];
  if AColor <> clNone then
  begin
    Result.StyleElements := [];
    Result.Font.Color := AColor;
  end;
end;

function TMainForm.NewButton(AParent: TWinControl; const ACaption: string;
  ALeft, ATop, AWidth, AHeight: Integer; AHandler: TNotifyEvent): TButton;
begin
  Result := TButton.Create(Self);
  Result.Parent := AParent;
  Result.Caption := ACaption;
  Result.Left := ALeft;
  Result.Top := ATop;
  Result.Width := AWidth;
  Result.Height := AHeight;
  Result.OnClick := AHandler;
end;

function TMainForm.NewListView(AParent: TWinControl; const ACols: array of string;
  const AWidths: array of Integer): TListView;
var
  I: Integer;
begin
  Result := TListView.Create(Self);
  Result.Parent := AParent;
  Result.ViewStyle := vsReport;
  Result.ReadOnly := True;
  Result.RowSelect := True;
  Result.BorderStyle := bsNone;
  Result.GridLines := False;
  Result.HideSelection := False;
  for I := Low(ACols) to High(ACols) do
  begin
    Result.Columns.Add.Caption := ACols[I];
    if I <= High(AWidths) then
      Result.Columns[I].Width := AWidths[I];
  end;
end;

function TMainForm.NewInfoMemo(AParent: TWinControl; ALeft, ATop, AWidth, AHeight: Integer): TMemo;
begin
  Result := TMemo.Create(Self);
  Result.Parent := AParent;
  Result.Left := ALeft;
  Result.Top := ATop;
  Result.Width := AWidth;
  Result.Height := AHeight;
  Result.ReadOnly := True;
  Result.ScrollBars := ssNone;
  Result.WordWrap := True;
  Result.BorderStyle := bsNone;
  Result.TabStop := False;
  Result.Font.Size := 9;
end;

function TMainForm.NewTab(const ACaption: string): TTabSheet;
begin
  Result := TTabSheet.Create(Self);
  Result.PageControl := pcMain;
  Result.Caption := ACaption;
end;

function TMainForm.NewSplitter(AParent: TWinControl; AAlign: TAlign): TSplitter;
begin
  Result := TSplitter.Create(Self);
  Result.Parent := AParent;
  Result.Align := AAlign;
  Result.AutoSnap := False;
  Result.ResizeStyle := rsUpdate;
  Result.Beveled := False;
  Result.StyleElements := [];
  Result.MinSize := PX(60);
  if AAlign in [alLeft, alRight] then
  begin
    Result.Width := 6;
    Result.Cursor := crHSplit;
  end
  else
  begin
    Result.Height := 6;
    Result.Cursor := crVSplit;
  end;
  Result.OnPaint := SplitterPaint;
end;

procedure TMainForm.SplitterPaint(Sender: TObject);
var
  S: TSplitter;
  CX, CY: Integer;
begin
  S := Sender as TSplitter;
  S.Canvas.Brush.Color := FPal.ControllerBarBg;
  S.Canvas.FillRect(S.ClientRect);
  S.Canvas.Pen.Color := FPal.SectionTitle;
  S.Canvas.Pen.Width := 2;
  CX := S.ClientWidth div 2;
  CY := S.ClientHeight div 2;
  if S.Width >= S.Height then
  begin
    // Горизонтальный разделитель: короткая полоска-захват по центру.
    S.Canvas.MoveTo(CX - 18, CY);
    S.Canvas.LineTo(CX + 18, CY);
  end
  else
  begin
    // Вертикальный разделитель: короткая полоска-захват по центру.
    S.Canvas.MoveTo(CX, CY - 18);
    S.Canvas.LineTo(CX, CY + 18);
  end;
end;

procedure TMainForm.pcMainDrawTab(Control: TCustomTabControl; TabIndex: Integer;
  const Rect: TRect; Active: Boolean);
var
  R, Inner, TextR: TRect;
  C: TCanvas;
  Caption: string;
begin
  C := Control.Canvas;
  if (Control is TPageControl) and (TabIndex >= 0) and
     (TabIndex < TPageControl(Control).PageCount) then
    Caption := TPageControl(Control).Pages[TabIndex].Caption
  else
    Caption := '';

  R := Rect;
  // Фон полосы вкладок и контрастная рамка, чтобы вкладки читались как вкладки.
  C.Brush.Style := bsSolid;
  C.Pen.Style := psSolid;
  C.Pen.Width := 1;
  C.Brush.Color := FPal.MainBg;
  C.FillRect(R);

  Inner := R;
  InflateRect(Inner, -1, -1);
  if Inner.Right <= Inner.Left then
    Exit;

  if Active then
  begin
    C.Brush.Color := FPal.Accent;
    C.Pen.Color := FPal.AccentHover;
  end
  else
  begin
    C.Brush.Color := FPal.SegBg;
    C.Pen.Color := FPal.SectionTitle;
  end;
  C.Rectangle(Inner);

  C.Brush.Style := bsClear;
  if Control is TPageControl then
    C.Font.Assign(TPageControl(Control).Font)
  else
    C.Font.Assign(Self.Font);
  if Active then
  begin
    C.Font.Style := [];
    C.Font.Color := FPal.AccentText;
  end
  else
  begin
    C.Font.Style := [];
    C.Font.Color := FPal.Text;
  end;
  TextR := Inner;
  SetBkMode(C.Handle, TRANSPARENT);
  DrawText(C.Handle, PChar(Caption), Length(Caption), TextR,
    DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS);
  C.Brush.Style := bsSolid;
end;

function TMainForm.TableFlexCol(ALV: TListView): Integer;
begin
  if ALV = lvOverview then
    Result := 1
  else if ALV = lvHealth then
    Result := 2
  else if ALV = lvBanks then
    Result := 2
  else
    Result := -1;
end;

function TMainForm.ColumnMinWidth(ALV: TListView; ACol: Integer): Integer;
begin
  if ALV = lvOverview then
  begin
    if ACol = 0 then
      Result := PX(100)
    else
      Result := PX(140);
  end
  else if ALV = lvHealth then
  begin
    case ACol of
      0: Result := PX(48);
      1: Result := PX(110);
      2: Result := PX(160);
      3, 4: Result := PX(80);
    else
      Result := PX(60);
    end;
  end
  else if ALV = lvBanks then
  begin
    case ACol of
      0: Result := PX(60);
      1: Result := PX(160);
      2: Result := PX(160);
    else
      Result := PX(60);
    end;
  end
  else
    Result := PX(60);
end;

procedure TMainForm.ApplyColumnWidth(ALV: TListView; ACol, ANewWidth: Integer);
var
  Flex, OldW, Delta, MinW, MinFlex, MaxW: Integer;
begin
  if (ALV = nil) or (ACol < 0) or (ACol >= ALV.Columns.Count) then
    Exit;
  Flex := TableFlexCol(ALV);
  MinW := ColumnMinWidth(ALV, ACol);
  OldW := ALV.Columns[ACol].Width;
  if ANewWidth < MinW then
    ANewWidth := MinW;

  if (Flex >= 0) and (Flex < ALV.Columns.Count) and (ACol < Flex) then
  begin
    // Гибкая колонка справа забирает/отдаёт разницу, сохраняя общую ширину.
    MinFlex := ColumnMinWidth(ALV, Flex);
    MaxW := OldW + Max(0, ALV.Columns[Flex].Width - MinFlex);
    if ANewWidth > MaxW then
      ANewWidth := MaxW;
    if ANewWidth < MinW then
      ANewWidth := MinW;
    Delta := ANewWidth - OldW;
    if Delta = 0 then
      Exit;
    ALV.Columns[ACol].Width := ANewWidth;
    ALV.Columns[Flex].Width := Max(MinFlex, ALV.Columns[Flex].Width - Delta);
  end
  else
    ALV.Columns[ACol].Width := ANewWidth;
end;

function TMainForm.ColumnBoundaryAt(ALV: TListView; X: Integer): Integer;
var
  I, Edge, Dist, BestDist, HitSlop: Integer;
begin
  Result := -1;
  if (ALV = nil) or (ALV.Columns.Count < 2) then
    Exit;
  HitSlop := Max(4, PX(6));
  Edge := 0;
  BestDist := HitSlop + 1;
  for I := 0 to ALV.Columns.Count - 2 do
  begin
    Inc(Edge, ALV.Columns[I].Width);
    Dist := Abs(X - Edge);
    if Dist < BestDist then
    begin
      BestDist := Dist;
      Result := I;
    end;
  end;
end;

procedure TMainForm.LVColumnMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  LV: TListView;
  B: Integer;
begin
  if (Button <> mbLeft) or not (Sender is TListView) then
    Exit;
  LV := Sender as TListView;
  B := ColumnBoundaryAt(LV, X);
  if B < 0 then
    Exit;
  FColDragLV := LV;
  FColDragCol := B;
  FColDragStartX := Mouse.CursorPos.X;
  FColDragStartWidth := LV.Columns[B].Width;
  LV.Cursor := crHSplit;
  SetCapture(LV.Handle);
end;

procedure TMainForm.LVColumnMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  LV: TListView;
  B: Integer;
begin
  if not (Sender is TListView) then
    Exit;
  LV := Sender as TListView;
  if FColDragLV = LV then
  begin
    if ssLeft in Shift then
      ApplyColumnWidth(LV, FColDragCol,
        FColDragStartWidth + (Mouse.CursorPos.X - FColDragStartX));
    Exit;
  end;
  if FColDragLV <> nil then
    Exit;
  B := ColumnBoundaryAt(LV, X);
  if B >= 0 then
    LV.Cursor := crHSplit
  else
    LV.Cursor := crDefault;
end;

procedure TMainForm.LVColumnMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if (FColDragLV <> nil) and (Sender = FColDragLV) then
  begin
    FColDragLV := nil;
    ReleaseCapture;
    TListView(Sender).Cursor := crDefault;
  end;
end;

procedure TMainForm.LVColumnMouseLeave(Sender: TObject);
begin
  if (FColDragLV = nil) and (Sender is TListView) then
    TListView(Sender).Cursor := crDefault;
end;

{ ---------------------------------------------------------------------------
  UI construction
  --------------------------------------------------------------------------- }
function DetectSystemLightTheme: Boolean;
var
  R: TRegistry;
begin
  Result := True; // if the system setting cannot be read, use the light theme
  try
    R := TRegistry.Create(KEY_READ);
    try
      R.RootKey := HKEY_CURRENT_USER;
      if R.OpenKeyReadOnly('Software\Microsoft\Windows\CurrentVersion\Themes\Personalize') then
      begin
        if R.ValueExists('AppsUseLightTheme') then
          Result := R.ReadInteger('AppsUseLightTheme') <> 0;
        R.CloseKey;
      end;
    finally
      R.Free;
    end;
  except
    Result := True;
  end;
end;

constructor TMainForm.Create(AOwner: TComponent);
begin
  inherited CreateNew(AOwner);
  InitLanguageFromSystem;
  FThemeLight := DetectSystemLightTheme;
  InitPalette;
  LoadThemeStyle(FThemeLight);
  FDriveFilter := 0;
  FDb := TNandDatabase.Create;
  BuildUI;
end;

procedure TMainForm.BuildUI;
begin
  // Design coordinates below are for 96 DPI. On high-DPI displays the whole
  // control tree is scaled after construction so text stays native-crisp.
  FScale := GetSystemDpiValue / 96.0;
  if FScale < 1 then
    FScale := 1;

  Caption := 'SSD Checker ' + APP_VERSION;
  ClientWidth := 1320;
  ClientHeight := 850;
  Constraints.MinWidth := 1120;
  Constraints.MinHeight := 740;
  Position := poScreenCenter;
  Font.Name := 'Segoe UI';
  Font.Size := 10;
  OnCreate := FormCreate;
  OnDestroy := FormDestroy;
  OnShow := FormShow;
  OnResize := FormResize;

  // Status bar goes first (bottom)
  sbStatus := TStatusBar.Create(Self);
  sbStatus.Parent := Self;
  sbStatus.SimplePanel := True;
  sbStatus.SimpleText := 'Готово';

  // Top header
  pnlTop := TPanel.Create(Self);
  pnlTop.Parent := Self;
  pnlTop.Align := alTop;
  pnlTop.Height := 60;
  pnlTop.BevelOuter := bvNone;
  pnlTop.StyleElements := [];
  pnlTop.Color := FPal.TopBg;

  lblTitle := NewLabel(pnlTop, 'SSD Checker', 22, 14, 18, True, FPal.Text);
  lblTitle.Font.Name := 'Segoe UI Semibold';
  lblMadeBy := NewLabel(pnlTop, 'made by', 158, 22, 9, False, FPal.TextDim);
  lblAuthorLink := NewLabel(pnlTop, 'skatenok', 216, 22, 9, True, FPal.ControllerAccent);
  lblAuthorLink.Font.Style := [fsBold, fsUnderline];
  lblAuthorLink.Cursor := crHandPoint;
  lblAuthorLink.OnClick := lblAuthorLinkClick;

  lblAdmin := NewLabel(pnlTop, '', 1320 - 20 - 430, 23, 9, True, FPal.Meta);
  lblAdmin.Width := 430;
  lblAdmin.Alignment := taRightJustify;
  lblAdmin.AutoSize := False;
  lblAdmin.Anchors := [akTop, akRight];

  btnRefresh := NewButton(pnlTop, 'Обновить список', 1320 - 20 - 170, 13, 170, 34, btnRefreshClick);
  btnRefresh.Anchors := [akTop, akRight];

  btnUpdate := NewButton(pnlTop, 'Обновления', 0, 13, 124, 34, btnUpdateClick);
  btnUpdate.Anchors := [akTop, akRight];

  pnlTheme := TPanel.Create(Self);
  pnlTheme.Parent := pnlTop;
  pnlTheme.Left := 430;
  pnlTheme.Top := 13;
  pnlTheme.Width := 196;
  pnlTheme.Height := 34;
  pnlTheme.Anchors := [akTop, akRight];
  pnlTheme.BevelOuter := bvNone;
  pnlTheme.StyleElements := [];
  pnlTheme.Color := FPal.SegBg;
  segThemeDark := MakeSegment(pnlTheme, 'Тёмная', 0, 97, segThemeClick, 0);
  segThemeLight := MakeSegment(pnlTheme, 'Светлая', 99, 97, segThemeClick, 1);

  // Переключатель языка интерфейса RU / EN — справа от переключателя темы.
  pnlLang := TPanel.Create(Self);
  pnlLang.Parent := pnlTop;
  pnlLang.Left := 636;
  pnlLang.Top := 13;
  pnlLang.Width := 84;
  pnlLang.Height := 34;
  pnlLang.Anchors := [akTop, akRight];
  pnlLang.BevelOuter := bvNone;
  pnlLang.StyleElements := [];
  pnlLang.Color := FPal.SegBg;
  segLangRu := MakeSegment(pnlLang, 'RU', 0, 41, segLangClick, 0);
  segLangEn := MakeSegment(pnlLang, 'EN', 43, 41, segLangClick, 1);

  // Left drive list
  pnlLeft := TPanel.Create(Self);
  pnlLeft.Parent := Self;
  pnlLeft.Align := alLeft;
  pnlLeft.Width := 310;
  pnlLeft.BevelOuter := bvNone;
  pnlLeft.StyleElements := [];
  pnlLeft.Color := FPal.LeftBg;

  lblDrives := NewLabel(pnlLeft, 'НАКОПИТЕЛИ', 18, 16, 9, True, FPal.SectionTitle);
  pnlDriveFilter := TPanel.Create(Self);
  pnlDriveFilter.Parent := pnlLeft;
  pnlDriveFilter.Left := 116;
  pnlDriveFilter.Top := 10;
  pnlDriveFilter.Width := 178;
  pnlDriveFilter.Height := 28;
  pnlDriveFilter.BevelOuter := bvNone;
  pnlDriveFilter.StyleElements := [];
  pnlDriveFilter.Color := FPal.SegBg;
  segFilterSsd := MakeSegment(pnlDriveFilter, 'SSD', 0, 42, segFilterClick, 0);
  segFilterFlash := MakeSegment(pnlDriveFilter, 'Flash', 44, 48, segFilterClick, 1);
  segFilterHdd := MakeSegment(pnlDriveFilter, 'HDD', 94, 42, segFilterClick, 2);
  segFilterAll := MakeSegment(pnlDriveFilter, 'ALL', 138, 40, segFilterClick, 3);
  lbDrives := TListBox.Create(Self);
  lbDrives.Parent := pnlLeft;
  lbDrives.Left := 0;
  lbDrives.Top := 44;
  lbDrives.Width := 310;
  lbDrives.Height := 850 - 72 - 44 - 64;
  lbDrives.Anchors := [akLeft, akTop, akRight, akBottom];
  lbDrives.Style := lbOwnerDrawFixed;
  lbDrives.ItemHeight := 58;
  lbDrives.Color := FPal.LeftBg;
  lbDrives.BorderStyle := bsNone;
  lbDrives.Font.Name := 'Segoe UI';
  lbDrives.Font.Size := 10;
  lbDrives.OnDrawItem := lbDrivesDrawItem;
  lbDrives.OnClick := lbDrivesClick;

  lblDrivesHint := NewLabel(pnlLeft, 'SMART и Flash ID зависят от контроллера и прав администратора', 18, 690, 8, False, FPal.HintDim);
  lblDrivesHint.Width := 274;
  lblDrivesHint.Height := 44;
  lblDrivesHint.WordWrap := True;
  lblDrivesHint.AutoSize := False;
  lblDrivesHint.Anchors := [akLeft, akBottom, akRight];

  // Main area
  pnlMain := TPanel.Create(Self);
  pnlMain.Parent := Self;
  pnlMain.Align := alClient;
  pnlMain.BevelOuter := bvNone;
  pnlMain.StyleElements := [];
  pnlMain.Color := FPal.MainBg;

  pnlDrive := TPanel.Create(Self);
  pnlDrive.Parent := pnlMain;
  pnlDrive.Align := alTop;
  pnlDrive.Height := 86;
  pnlDrive.BevelOuter := bvNone;
  pnlDrive.StyleElements := [];
  pnlDrive.Color := FPal.MainBg;

  lblModel := NewLabel(pnlDrive, 'Накопитель не выбран', 22, 10, 15, True, FPal.Text);
  lblMeta := NewLabel(pnlDrive, '', 22, 46, 9, False, FPal.Meta);

  lblBadge := TPanel.Create(Self);
  lblBadge.Parent := pnlDrive;
  lblBadge.Width := 200;
  lblBadge.Height := 38;
  lblBadge.Left := 1320 - 310 - 200 - 26;
  lblBadge.Top := 22;
  lblBadge.Anchors := [akTop, akRight];
  lblBadge.BevelOuter := bvNone;
  lblBadge.StyleElements := [];
  lblBadge.Color := RGB(90, 100, 115);
  lblBadgeText := TLabel.Create(Self);
  lblBadgeText.Parent := lblBadge;
  lblBadgeText.Align := alClient;
  lblBadgeText.Alignment := taCenter;
  lblBadgeText.Layout := tlCenter;
  lblBadgeText.Transparent := True;
  lblBadgeText.StyleElements := [];
  lblBadgeText.Font.Name := 'Segoe UI';
  lblBadgeText.Font.Size := 10;
  lblBadgeText.Font.Style := [fsBold];
  lblBadgeText.Font.Color := clWhite;
  lblBadgeText.Caption := 'Нет данных';

  pnlTabs := TPanel.Create(Self);
  pnlTabs.Parent := pnlMain;
  pnlTabs.Align := alClient;
  pnlTabs.BevelOuter := bvNone;
  pnlTabs.StyleElements := [];
  pnlTabs.Color := FPal.MainBg;

  pcMain := TPageControl.Create(Self);
  pcMain.Parent := pnlTabs;
  pcMain.Align := alClient;
  pcMain.AlignWithMargins := True;
  pcMain.Margins.SetBounds(14, 0, 14, 12);
  // Вкладки расположены сверху, чтобы не терялись в нижней части окна;
  // высота полосы вкладок уменьшается на 20% без изменения шрифта.
  pcMain.TabPosition := tpTop;
  pcMain.OwnerDraw := True;
  pcMain.OnDrawTab := pcMainDrawTab;

  tabOverview := NewTab('Обзор');
  tabHealth := NewTab('SMART');
  tabFlash := NewTab('NAND Flash');
  tabTools := NewTab('Инструменты');
  tabVolume := NewTab('Проверка объёма');
  tabReport := NewTab('Отчёт');

  BuildOverviewTab;
  BuildHealthTab;
  BuildFlashTab;
  BuildToolsTab;
  BuildVolumeCheckTab;
  BuildReportTab;
  InitCopyMenus;
  ApplyDesignScale;
  UpdateSegmentColors;
  ApplyLanguage;
end;

procedure TMainForm.ScaleControlTree(AControl: TControl; AScale: Double);
var
  I: Integer;
  W: TWinControl;
  LV: TListView;
begin
  if AScale <= 1.01 then
    Exit;
  AControl.Left := Round(AControl.Left * AScale);
  AControl.Top := Round(AControl.Top * AScale);
  AControl.Width := Round(AControl.Width * AScale);
  AControl.Height := Round(AControl.Height * AScale);
  if TControlAccess(AControl).Font.Size > 0 then
    TControlAccess(AControl).Font.Size := Max(1, Round(TControlAccess(AControl).Font.Size * AScale));
  if AControl is TListView then
  begin
    LV := TListView(AControl);
    for I := 0 to LV.Columns.Count - 1 do
      LV.Columns[I].Width := Round(LV.Columns[I].Width * AScale);
  end;
  if AControl is TListBox then
    TListBox(AControl).ItemHeight := Round(TListBox(AControl).ItemHeight * AScale);
  if AControl is TWinControl then
  begin
    W := TWinControl(AControl);
    for I := 0 to W.ControlCount - 1 do
      ScaleControlTree(W.Controls[I], AScale);
  end;
end;

procedure TMainForm.DetachParentFonts(AControl: TControl);
var
  I: Integer;
  W: TWinControl;
begin
  // Stop font propagation from parent to children so every font can be
  // scaled exactly once in ScaleControlTree.
  if TControlAccess(AControl).ParentFont then
    TControlAccess(AControl).ParentFont := False;
  if AControl is TWinControl then
  begin
    W := TWinControl(AControl);
    for I := 0 to W.ControlCount - 1 do
      DetachParentFonts(W.Controls[I]);
  end;
end;

procedure TMainForm.ApplyDesignScale;
var
  I: Integer;
begin
  if FScale <= 1.01 then
    Exit;
  for I := 0 to ControlCount - 1 do
    DetachParentFonts(Controls[I]);
  Self.Font.Size := Max(1, Round(Self.Font.Size * FScale));
  ClientWidth := Round(ClientWidth * FScale);
  ClientHeight := Round(ClientHeight * FScale);
  Constraints.MinWidth := Round(Constraints.MinWidth * FScale);
  Constraints.MinHeight := Round(Constraints.MinHeight * FScale);
  for I := 0 to ControlCount - 1 do
    ScaleControlTree(Controls[I], FScale);
end;

function TMainForm.PX(AValue: Integer): Integer;
begin
  Result := Round(AValue * FScale);
end;

procedure TMainForm.BuildOverviewTab;
begin
  // Перетаскиваемая граница между верхним и нижним блоками.
  spOvSplit := NewSplitter(tabOverview, alTop);

  // Верхний блок: таблица информации + полоса «Полная диагностика».
  // Высота верхнего и нижнего блоков выравнивается в FixLayout при первом показе.
  pnlOvUpper := TPanel.Create(Self);
  pnlOvUpper.Parent := tabOverview;
  pnlOvUpper.Align := alTop;
  pnlOvUpper.Height := 380;
  pnlOvUpper.BevelOuter := bvNone;
  pnlOvUpper.ParentBackground := True;

  // 1) Information table on top
  lvOverview := NewListView(pnlOvUpper, ['Параметр', 'Значение'], [290, 880]);
  lvOverview.Align := alClient;
  lvOverview.AlignWithMargins := True;
  lvOverview.Margins.SetBounds(4, 2, 4, 0);
  lvOverview.OnKeyDown := lvOverviewKeyDown;
  lvOverview.OnMouseDown := lvOverviewMouseDown;
  lvOverview.OnMouseMove := LVColumnMouseMove;
  lvOverview.OnMouseUp := LVColumnMouseUp;
  lvOverview.OnMouseLeave := LVColumnMouseLeave;

  FOverviewMenu := TPopupMenu.Create(Self);
  miOverviewCopyRow := TMenuItem.Create(FOverviewMenu);
  miOverviewCopyRow.Caption := 'Копировать строку';
  miOverviewCopyRow.OnClick := miOverviewCopyRowClick;
  FOverviewMenu.Items.Add(miOverviewCopyRow);
  miOverviewCopyValue := TMenuItem.Create(FOverviewMenu);
  miOverviewCopyValue.Caption := 'Копировать значение';
  miOverviewCopyValue.OnClick := miOverviewCopyValueClick;
  FOverviewMenu.Items.Add(miOverviewCopyValue);
  miOverviewCopyAll := TMenuItem.Create(FOverviewMenu);
  miOverviewCopyAll.Caption := 'Копировать всё';
  miOverviewCopyAll.OnClick := miOverviewCopyAllClick;
  FOverviewMenu.Items.Add(miOverviewCopyAll);
  FOverviewMenu.OnPopup := miOverviewMenuPopup;
  lvOverview.PopupMenu := FOverviewMenu;

  // 2) "Полная диагностика" band at the bottom of the upper block
  pnlOvTop := TPanel.Create(Self);
  pnlOvTop.Parent := pnlOvUpper;
  pnlOvTop.Align := alBottom;
  pnlOvTop.Height := 46;
  pnlOvTop.BevelOuter := bvNone;
  pnlOvTop.ParentBackground := True;

  lblScanHint := NewLabel(pnlOvTop, 'SMART · TRIM · HMB · Flash ID', 12, 14, 9, False, FPal.Hint);
  btnFullScan := TPanel.Create(Self);
  btnFullScan.Parent := pnlOvTop;
  btnFullScan.Caption := 'Полная диагностика';
  btnFullScan.Left := 760;
  btnFullScan.Top := 6;
  btnFullScan.Width := 200;
  btnFullScan.Height := 34;
  btnFullScan.Anchors := [akTop, akRight];
  btnFullScan.BevelOuter := bvNone;
  btnFullScan.StyleElements := [];
  btnFullScan.Color := FPal.Accent;
  btnFullScan.Font.Name := 'Segoe UI';
  btnFullScan.Font.Size := 10;
  btnFullScan.Font.Style := [fsBold];
  btnFullScan.Font.Color := FPal.AccentText;
  btnFullScan.Alignment := taCenter;
  btnFullScan.VerticalAlignment := taVerticalCenter;
  btnFullScan.Cursor := crHandPoint;
  btnFullScan.OnClick := btnFullScanClick;
  btnFullScan.OnMouseEnter := btnFullScanMouseEnter;
  btnFullScan.OnMouseLeave := btnFullScanMouseLeave;

  // Нижний блок: строка контроллера + сводка/рекомендации.
  pnlOvLower := TPanel.Create(Self);
  pnlOvLower.Parent := tabOverview;
  pnlOvLower.Align := alClient;
  pnlOvLower.BevelOuter := bvNone;
  pnlOvLower.ParentBackground := True;

  // Accent bar with the detected controller model
  pnlOvController := TPanel.Create(Self);
  pnlOvController.Parent := pnlOvLower;
  pnlOvController.Align := alTop;
  pnlOvController.Height := 30;
  pnlOvController.BevelOuter := bvNone;
  pnlOvController.StyleElements := [];
  pnlOvController.Color := FPal.ControllerBarBg;
  lblOverviewController := NewLabel(pnlOvController, 'Контроллер: нет данных', 12, 6, 10, True, FPal.ControllerAccent);

  // 3) Summary / recommendations / error messages at the bottom
  mmSummary := TMemo.Create(Self);
  mmSummary.Parent := pnlOvLower;
  mmSummary.Align := alClient;
  mmSummary.AlignWithMargins := True;
  mmSummary.Margins.SetBounds(4, 2, 4, 4);
  mmSummary.ReadOnly := True;
  mmSummary.ScrollBars := ssVertical;
  mmSummary.WordWrap := True;
  mmSummary.BorderStyle := bsNone;
  mmSummary.Font.Name := 'Consolas';
  mmSummary.Font.Size := 10;
  mmSummary.TabStop := False;

  // TSplitter — TGraphicControl, поэтому в Controls[] он всегда раньше
  // оконных панелей. Задаём разные начальные Top, чтобы VCL при первом
  // выравнивании поставил разделитель под верхним блоком, а не над ним.
  pnlOvUpper.Top := 0;
  spOvSplit.Top := 1;
  tabOverview.Realign;
end;

procedure TMainForm.BuildHealthTab;
begin
  pnlHealthTop := TPanel.Create(Self);
  pnlHealthTop.Parent := tabHealth;
  pnlHealthTop.Align := alTop;
  pnlHealthTop.Height := 44;
  pnlHealthTop.BevelOuter := bvNone;
  pnlHealthTop.ParentBackground := True;

  lblHealthHint := NewLabel(pnlHealthTop, 'SMART-атрибуты ATA или показатели NVMe SMART/Health', 4, 14, 9, False, FPal.Hint);
  btnHealthRefresh := NewButton(pnlHealthTop, 'Обновить SMART', 0, 5, 160, 32, btnHealthRefreshClick);
  btnHealthRefresh.Anchors := [akTop, akRight];
  btnHealthRefresh.Left := 760 - 160;

  // Перетаскиваемая граница между таблицей SMART и нижним блоком информации.
  spHealthSplit := NewSplitter(tabHealth, alBottom);

  mmHealthInfo := TMemo.Create(Self);
  mmHealthInfo.Parent := tabHealth;
  mmHealthInfo.Align := alBottom;
  mmHealthInfo.AlignWithMargins := True;
  mmHealthInfo.Margins.SetBounds(4, 6, 4, 4);
  mmHealthInfo.Height := 86;
  mmHealthInfo.ReadOnly := True;
  mmHealthInfo.ScrollBars := ssVertical;
  mmHealthInfo.WordWrap := True;
  mmHealthInfo.BorderStyle := bsNone;
  mmHealthInfo.Font.Name := 'Consolas';
  mmHealthInfo.Font.Size := 10;
  mmHealthInfo.TabStop := False;

  lvHealth := NewListView(tabHealth, ['ID', 'Атрибут', 'Raw / Значение', 'V / W / T', 'Статус'],
    [58, 300, 420, 120, 120]);
  lvHealth.Align := alClient;
  lvHealth.AlignWithMargins := True;
  lvHealth.Margins.SetBounds(4, 0, 4, 0);
  lvHealth.ShowHint := False;
  lvHealth.OnClick := lvHealthClick;

  mmHealthInfo.Top := 1;
  spHealthSplit.Top := 0;
  tabHealth.Realign;
end;

procedure TMainForm.BuildFlashTab;
begin
  pnlFlashTop := TPanel.Create(Self);
  pnlFlashTop.Parent := tabFlash;
  pnlFlashTop.Align := alTop;
  pnlFlashTop.Height := 96;
  pnlFlashTop.BevelOuter := bvNone;
  pnlFlashTop.ParentBackground := True;

  // Строка 1: обнаруженный контроллер (длинный текст обрезается по ширине).
  lblController := NewLabel(pnlFlashTop, 'Контроллер: не определён', 4, 6, 10, True);
  lblController.AutoSize := False;
  lblController.Width := 600;
  lblController.Height := 22;
  lblController.WordWrap := False;
  lblController.ShowHint := True;

  // Строка 2: явный выбор семейства контроллера для чтения Flash ID.
  lblForcePrompt := NewLabel(pnlFlashTop, 'Семейство контроллера:', 4, 42, 9, False, FPal.Hint);
  lblForcePrompt.AutoSize := True;

  cbController := TComboBox.Create(Self);
  cbController.Parent := pnlFlashTop;
  cbController.Style := csDropDownList;
  cbController.Font.Name := 'Segoe UI';
  cbController.Font.Size := 10;
  cbController.Items.Add('Авто (определить автоматически)');
  cbController.Items.AddStrings(['SMI', 'Phison', 'Maxio']);
  cbController.Items.AddStrings(['Realtek', 'Marvell', 'Innogrit', 'Tenafe', 'Yeestor', 'SandForce']);
  cbController.ItemIndex := 0;
  cbController.Left := 176;
  cbController.Top := 34;
  cbController.Width := 250;
  cbController.Height := 30;
  cbController.ShowHint := True;
  cbController.Hint := 'Семейство контроллера для чтения Flash ID. Обычно оставляйте «Авто»; ' +
    'выберите вручную, если автоопределение не сработало.';

  // Стрелка выпадающего списка поверх правого края комбобокса: в тёмной теме
  // стандартная стрелка почти не видна, поэтому делаем её явной и кликабельной.
  pnlForceArrow := TPanel.Create(Self);
  pnlForceArrow.Parent := pnlFlashTop;
  pnlForceArrow.BevelOuter := bvNone;
  pnlForceArrow.StyleElements := [];
  pnlForceArrow.Caption := '▼';
  pnlForceArrow.Alignment := taCenter;
  pnlForceArrow.VerticalAlignment := taVerticalCenter;
  pnlForceArrow.Cursor := crHandPoint;
  pnlForceArrow.Font.Name := 'Segoe UI';
  pnlForceArrow.Font.Size := 9;
  pnlForceArrow.Font.Style := [fsBold];
  pnlForceArrow.Color := FPal.SegBg;
  pnlForceArrow.Font.Color := FPal.SegText;
  pnlForceArrow.OnClick := lblForceArrowClick;
  pnlForceArrow.Top := cbController.Top;
  pnlForceArrow.Height := cbController.Height;
  pnlForceArrow.Width := 28;
  pnlForceArrow.Left := cbController.Left + cbController.Width - pnlForceArrow.Width;
  pnlForceArrow.BringToFront;

  btnFlash := NewButton(pnlFlashTop, 'Читать Flash ID', 450, 32, 170, 34, btnFlashClick);

  lblForceNote := NewLabel(pnlFlashTop,
    'Если автоопределение не сработало, выберите семейство контроллера вручную.',
    4, 72, 8, False, FPal.HintDim);
  lblForceNote.AutoSize := False;
  lblForceNote.Width := 600;
  lblForceNote.Height := 18;
  lblForceNote.WordWrap := False;

  // Перетаскиваемая граница между таблицей банков и нижним блоком Flash ID.
  spFlashSplit := NewSplitter(tabFlash, alBottom);

  mmFlash := TMemo.Create(Self);
  mmFlash.Parent := tabFlash;
  mmFlash.Align := alBottom;
  mmFlash.AlignWithMargins := True;
  mmFlash.Margins.SetBounds(4, 6, 4, 4);
  mmFlash.Height := 92;
  mmFlash.ReadOnly := True;
  mmFlash.ScrollBars := ssVertical;
  mmFlash.WordWrap := True;
  mmFlash.BorderStyle := bsNone;
  mmFlash.Font.Name := 'Consolas';
  mmFlash.Font.Size := 10;
  mmFlash.TabStop := False;

  lvBanks := NewListView(tabFlash, ['Bank', 'Flash ID', 'Расшифровка'], [90, 270, 760]);
  lvBanks.Align := alClient;
  lvBanks.AlignWithMargins := True;
  lvBanks.Margins.SetBounds(4, 0, 4, 0);
  mmFlash.Top := 1;
  spFlashSplit.Top := 0;
  tabFlash.Realign;
end;

procedure TMainForm.BuildToolsTab;
begin
  // Содержимое вкладки в прокручиваемой области, чтобы новые блоки не сжимали старые.
  sbTools := TScrollBox.Create(Self);
  sbTools.Parent := tabTools;
  sbTools.Align := alClient;
  sbTools.BorderStyle := bsNone;
  sbTools.Color := FPal.MainBg;
  sbTools.StyleElements := [];
  sbTools.AutoScroll := True;
  sbTools.HorzScrollBar.Visible := False;

  // Benchmark
  gbBench := TGroupBox.Create(Self);
  gbBench.Parent := sbTools;
  gbBench.Align := alNone;
  gbBench.Height := 252;
  gbBench.Caption := ' Бенчмарк случайного ввода-вывода ';

  rbBenchRead := TRadioButton.Create(Self);
  rbBenchRead.Parent := gbBench;
  rbBenchRead.Left := 16;
  rbBenchRead.Top := 26;
  rbBenchRead.Width := 360;
  rbBenchRead.Caption := 'Чтение с диска (только чтение, безопасно)';
  rbBenchRead.Checked := True;

  rbBenchFile := TRadioButton.Create(Self);
  rbBenchFile.Parent := gbBench;
  rbBenchFile.Left := 16;
  rbBenchFile.Top := 50;
  rbBenchFile.Width := 520;
  rbBenchFile.Caption := 'Чтение + запись в тестовый файл (файл создаётся во временной папке и удаляется)';

  lblBlock := NewLabel(gbBench, 'Блок, байт:', 16, 84, 9);
  edtBlock := TEdit.Create(Self);
  edtBlock.Parent := gbBench;
  edtBlock.Left := 96;
  edtBlock.Top := 80;
  edtBlock.Width := 66;
  edtBlock.Text := '4096';

  lblQueue := NewLabel(gbBench, 'Очередь:', 180, 84, 9);
  edtQueue := TEdit.Create(Self);
  edtQueue.Parent := gbBench;
  edtQueue.Left := 242;
  edtQueue.Top := 80;
  edtQueue.Width := 44;
  edtQueue.Text := '4';

  lblSec := NewLabel(gbBench, 'Секунд:', 304, 84, 9);
  edtSeconds := TEdit.Create(Self);
  edtSeconds.Parent := gbBench;
  edtSeconds.Left := 366;
  edtSeconds.Top := 80;
  edtSeconds.Width := 44;
  edtSeconds.Text := '5';

  lblSize := NewLabel(gbBench, 'Область, МБ:', 428, 84, 9);
  edtSize := TEdit.Create(Self);
  edtSize.Parent := gbBench;
  edtSize.Left := 524;
  edtSize.Top := 80;
  edtSize.Width := 56;
  edtSize.Text := '256';

  lblPath := NewLabel(gbBench, 'Папка для файла:', 16, 118, 9);
  edtPath := TEdit.Create(Self);
  edtPath.Parent := gbBench;
  edtPath.Left := 140;
  edtPath.Top := 114;
  edtPath.Width := 480;
  edtPath.Anchors := [akLeft, akTop, akRight];
  edtPath.Text := '';
  btnPath := NewButton(gbBench, '…', 626, 112, 36, 28, btnPathClick);
  btnPath.Anchors := [akTop, akRight];

  btnBenchStart := NewButton(gbBench, 'Запустить', 16, 154, 150, 36, btnBenchStartClick);
  btnBenchCancel := NewButton(gbBench, 'Отмена', 176, 154, 110, 36, btnBenchCancelClick);
  btnBenchCancel.Enabled := False;

  pbBench := TProgressBar.Create(Self);
  pbBench.Parent := gbBench;
  pbBench.Left := 306;
  pbBench.Top := 162;
  pbBench.Width := 330;
  pbBench.Height := 20;
  pbBench.Anchors := [akLeft, akTop, akRight];

  lblBenchStatus := NewLabel(gbBench, 'Готово', 648, 164, 9);
  lblBenchStatus.Anchors := [akTop, akRight];
  lblBenchStatus.AutoSize := False;
  lblBenchStatus.Width := 200;
  lblBenchStatus.Left := 848 - 200;

  mmBenchRes := TMemo.Create(Self);
  mmBenchRes.Parent := gbBench;
  mmBenchRes.Left := 16;
  mmBenchRes.Top := 198;
  mmBenchRes.Width := 820;
  mmBenchRes.Height := 46;
  mmBenchRes.Anchors := [akLeft, akTop, akRight];
  mmBenchRes.ReadOnly := True;
  mmBenchRes.ScrollBars := ssVertical;
  mmBenchRes.WordWrap := True;
  mmBenchRes.BorderStyle := bsNone;
  mmBenchRes.Font.Name := 'Consolas';
  mmBenchRes.Font.Size := 10;
  mmBenchRes.TabStop := False;

  // TRIM + HMB
  pnlToolsTop := TPanel.Create(Self);
  pnlToolsTop.Parent := sbTools;
  pnlToolsTop.Align := alNone;
  pnlToolsTop.Height := 126;
  pnlToolsTop.BevelOuter := bvNone;
  pnlToolsTop.ParentBackground := True;

  gbTrim := TGroupBox.Create(Self);
  gbTrim.Parent := pnlToolsTop;
  gbTrim.Left := 2;
  gbTrim.Top := 2;
  gbTrim.Width := 430;
  gbTrim.Height := 118;
  gbTrim.Caption := ' TRIM ';
  gbTrim.Anchors := [akLeft, akTop];

  lblTrimInfo := NewInfoMemo(gbTrim, 12, 24, 285, 84);
  lblTrimInfo.Text := 'Нажмите «Проверить TRIM»';
  lblTrimInfo.Anchors := [akLeft, akTop, akRight];
  btnTrim := NewButton(gbTrim, 'Проверить TRIM', 308, 42, 112, 34, btnTrimClick);
  btnTrim.Anchors := [akTop, akRight];

  gbHmb := TGroupBox.Create(Self);
  gbHmb.Parent := pnlToolsTop;
  gbHmb.Left := 442;
  gbHmb.Top := 2;
  gbHmb.Width := 580;
  gbHmb.Height := 118;
  gbHmb.Caption := ' HMB (Host Memory Buffer) ';
  gbHmb.Anchors := [akLeft, akTop, akRight];

  lblHmbInfo := NewInfoMemo(gbHmb, 12, 24, 430, 84);
  lblHmbInfo.Text := 'Нажмите «Проверить HMB»';
  lblHmbInfo.Anchors := [akLeft, akTop, akRight];
  btnHmb := NewButton(gbHmb, 'Проверить HMB', 458, 42, 112, 34, btnHmbClick);
  btnHmb.Anchors := [akTop, akRight];

  // Dangerous operations
  gbDanger := TGroupBox.Create(Self);
  gbDanger.Parent := sbTools;
  gbDanger.Align := alNone;
  gbDanger.Height := 170;
  gbDanger.Caption := ' Опасные операции ';

  lblDanger := NewLabel(gbDanger,
    'Secure Erase (NVMe Format NVM) уничтожает ВСЕ данные на накопителе без возможности восстановления. ' +
    'Команда отправляется только для NVMe и только после двойного подтверждения. ' +
    'Убедитесь, что выбрана правильная модель и сделана резервная копия.', 16, 28, 9);
  lblDanger.Width := 760;
  lblDanger.Height := 56;
  lblDanger.WordWrap := True;
  lblDanger.AutoSize := False;
  lblDanger.Anchors := [akLeft, akTop, akRight];
  lblDanger.StyleElements := [];
  lblDanger.Font.Color := FPal.DangerText;

  btnSecureErase := NewButton(gbDanger, 'Secure Erase (NVMe)…', 16, 96, 220, 36, btnSecureEraseClick);
  lblEraseInfo := NewLabel(gbDanger, 'Требуются права администратора', 252, 105, 9, False, FPal.Meta);
end;

procedure TMainForm.BuildVolumeCheckTab;
begin
  // Отдельная вкладка «Проверка объёма»: линейная запись и проверка данных.
  gbHTest := TGroupBox.Create(Self);
  gbHTest.Parent := tabVolume;
  gbHTest.Align := alNone;
  gbHTest.Height := 504;
  gbHTest.Caption := '';
  FHtMode := htmFull;
  FHtPrecMode := hpmTime;
  FHtPrecTimeIdx := 1; // 0,25 с — как было по умолчанию
  FHtPrecSizeIdx := 1; // 2,5 МБ

  lblHtPath := NewLabel(gbHTest, 'Папка:', 16, 27, 9);
  edtHtPath := TEdit.Create(Self);
  edtHtPath.Parent := gbHTest;
  edtHtPath.Left := 76;
  edtHtPath.Top := 22;
  edtHtPath.Width := 600;
  edtHtPath.Anchors := [akLeft, akTop, akRight];
  edtHtPath.Text := '';
  edtHtPath.OnChange := edtHtPathChange;
  btnHtPath := NewButton(gbHTest, '…', 700, 20, 36, 28, btnHtPathClick);
  btnHtPath.Anchors := [akTop, akRight];

  chkHtAutoDelete := TCheckBox.Create(Self);
  chkHtAutoDelete.Parent := gbHTest;
  chkHtAutoDelete.Left := 16;
  chkHtAutoDelete.Top := 54;
  chkHtAutoDelete.Width := 400;
  chkHtAutoDelete.Height := 22;
  chkHtAutoDelete.Caption := 'Удалять тестовые файлы после проверки автоматически';
  chkHtAutoDelete.Checked := True;
  chkHtAutoDelete.Anchors := [akLeft, akTop];
  chkHtAutoDelete.ShowHint := True;

  lblHtFree := NewLabel(gbHTest, 'Свободно: …', 16, 84, 9, False, FPal.Hint);
  lblHtFree.AutoSize := False;
  lblHtFree.Width := 240;
  lblHtLimit := NewLabel(gbHTest, 'Лимит, МБ (0 — всё свободное):', 270, 84, 9, False, FPal.Hint);
  edtHtLimit := TEdit.Create(Self);
  edtHtLimit.Parent := gbHTest;
  edtHtLimit.Left := 520;
  edtHtLimit.Top := 79;
  edtHtLimit.Width := 64;
  edtHtLimit.Text := '0';

  btnHtStart := NewButton(gbHTest, 'Записать и проверить', 16, 110, 190, 34, btnHtStartClick);
  btnHtCancel := NewButton(gbHTest, 'Отмена', 214, 110, 100, 34, btnHtCancelClick);
  btnHtCancel.Enabled := False;
  btnHtDelete := NewButton(gbHTest, 'Удалить тестовые файлы', 322, 110, 190, 34, btnHtDeleteClick);

  lblHtStatus := NewLabel(gbHTest, 'Готово', 0, 176, 9, False, FPal.Hint);
  lblHtStatus.AutoSize := False;
  lblHtStatus.WordWrap := False;
  lblHtStatus.EllipsisPosition := epEndEllipsis;
  lblHtStatus.Width := 200;
  lblHtStatus.Anchors := [akTop, akRight];
  lblHtStatus.Left := 800 - 200 - 16;

  pbHt := TProgressBar.Create(Self);
  pbHt.Parent := gbHTest;
  pbHt.Left := 16;
  pbHt.Top := 150;
  pbHt.Width := 800;
  pbHt.Height := 16;
  pbHt.Anchors := [akLeft, akTop, akRight];

  lblHtPrecision := NewLabel(gbHTest, 'Точность графика:', 16, 178, 9, False, FPal.Hint);
  lblHtPrecision.ShowHint := True;
  rbHtPrecTime := TRadioButton.Create(Self);
  rbHtPrecTime.Parent := gbHTest;
  rbHtPrecTime.Left := 156;
  rbHtPrecTime.Top := 174;
  rbHtPrecTime.Width := 112;
  rbHtPrecTime.Height := 22;
  rbHtPrecTime.Caption := 'По времени';
  rbHtPrecTime.Checked := True;
  rbHtPrecTime.Tag := 0;
  rbHtPrecTime.OnClick := rbHtPrecClick;
  rbHtPrecTime.ShowHint := True;
  rbHtPrecSize := TRadioButton.Create(Self);
  rbHtPrecSize.Parent := gbHTest;
  rbHtPrecSize.Left := 274;
  rbHtPrecSize.Top := 174;
  rbHtPrecSize.Width := 150;
  rbHtPrecSize.Height := 22;
  rbHtPrecSize.Caption := 'По размеру блока';
  rbHtPrecSize.Tag := 1;
  rbHtPrecSize.OnClick := rbHtPrecClick;
  rbHtPrecSize.ShowHint := True;
  cbHtPrecision := TComboBox.Create(Self);
  cbHtPrecision.Parent := gbHTest;
  cbHtPrecision.Left := 434;
  cbHtPrecision.Top := 170;
  cbHtPrecision.Width := 110;
  cbHtPrecision.Height := 26;
  cbHtPrecision.Style := csDropDownList;
  cbHtPrecision.Font.Name := 'Segoe UI';
  cbHtPrecision.Font.Size := 9;
  cbHtPrecision.OnChange := cbHtPrecisionChange;
  cbHtPrecision.ShowHint := True;
  UpdateHtPrecisionItems;

  lblHtSpeedStats := NewLabel(gbHTest, '', 544, 107, 8, False, FPal.Text);
  lblHtSpeedStats.AutoSize := False;
  lblHtSpeedStats.WordWrap := False;
  lblHtSpeedStats.EllipsisPosition := epEndEllipsis;
  lblHtSpeedStats.Height := 38;
  lblHtSpeedStats.Width := 240;
  lblHtSpeedStats.Anchors := [akTop, akRight];
  lblHtSpeedStats.Left := 544;

  pbHtGraph := TPaintBox.Create(Self);
  pbHtGraph.Parent := gbHTest;
  pbHtGraph.Left := 16;
  pbHtGraph.Top := 202;
  pbHtGraph.Width := 800;
  pbHtGraph.Height := 214;
  pbHtGraph.Anchors := [akLeft, akTop, akRight];
  pbHtGraph.Font.Name := 'Segoe UI';
  pbHtGraph.Font.Size := 8;
  pbHtGraph.OnPaint := HtGraphPaint;
  pbHtGraph.OnClick := HtGraphClick;
  pbHtGraph.Cursor := crHandPoint;
  pbHtGraph.ShowHint := True;
  pbHtGraph.Hint := 'Нажмите, чтобы открыть график на весь экран. Правая кнопка — сохранить.';

  FHtGraphMenu := TPopupMenu.Create(Self);
  miHtGraphOpen := TMenuItem.Create(FHtGraphMenu);
  miHtGraphOpen.Caption := 'Открыть на весь экран';
  miHtGraphOpen.OnClick := HtGraphMenuOpenClick;
  FHtGraphMenu.Items.Add(miHtGraphOpen);
  miHtGraphSave := TMenuItem.Create(FHtGraphMenu);
  miHtGraphSave.Caption := 'Сохранить график как PNG…';
  miHtGraphSave.OnClick := HtGraphMenuSaveClick;
  FHtGraphMenu.Items.Add(miHtGraphSave);
  pbHtGraph.PopupMenu := FHtGraphMenu;

  mmHtRes := TMemo.Create(Self);
  mmHtRes.Parent := gbHTest;
  mmHtRes.Left := 16;
  mmHtRes.Top := 424;
  mmHtRes.Width := 800;
  mmHtRes.Height := 72;
  mmHtRes.Anchors := [akLeft, akTop, akRight];
  mmHtRes.ReadOnly := True;
  mmHtRes.ScrollBars := ssVertical;
  mmHtRes.WordWrap := True;
  mmHtRes.BorderStyle := bsNone;
  mmHtRes.Font.Name := 'Consolas';
  mmHtRes.Font.Size := 10;
  mmHtRes.TabStop := False;

  FHtTimer := TTimer.Create(Self);
  FHtTimer.Enabled := False;
  FHtTimer.Interval := 200;
  FHtTimer.OnTimer := HtTimerTick;
  FHtZoomL := 0;
  FHtZoomR := 1;

  // Страница быстрой проверки (аналог ValiDrive).
  gbHQuick := TGroupBox.Create(Self);
  gbHQuick.Parent := tabVolume;
  gbHQuick.Align := alNone;
  gbHQuick.Height := 504;
  gbHQuick.Caption := '';
  gbHQuick.Visible := False;

  lblQuickPath := NewLabel(gbHQuick, 'Папка:', 16, 27, 9);
  edtQuickPath := TEdit.Create(Self);
  edtQuickPath.Parent := gbHQuick;
  edtQuickPath.Left := 76;
  edtQuickPath.Top := 22;
  edtQuickPath.Width := 600;
  edtQuickPath.Anchors := [akLeft, akTop, akRight];
  edtQuickPath.Text := '';
  edtQuickPath.OnChange := edtQuickPathChange;
  btnQuickPath := NewButton(gbHQuick, '…', 700, 20, 36, 28, btnQuickPathClick);
  btnQuickPath.Anchors := [akTop, akRight];

  lblQuickInfo := NewLabel(gbHQuick, 'Свободно: …', 16, 60, 9, False, FPal.Hint);
  lblQuickInfo.AutoSize := False;
  lblQuickInfo.Width := 760;
  lblQuickInfo.Height := 20;
  lblQuickInfo.Anchors := [akLeft, akTop, akRight];
  lblQuickInfo.ShowHint := True;

  btnQuickStart := NewButton(gbHQuick, 'Быстрая проверка', 16, 90, 190, 34, btnQuickStartClick);
  btnQuickCancel := NewButton(gbHQuick, 'Отмена', 214, 90, 100, 34, btnQuickCancelClick);
  btnQuickCancel.Enabled := False;
  lblQuickStatus := NewLabel(gbHQuick, 'Готово', 0, 98, 9, False, FPal.Hint);
  lblQuickStatus.AutoSize := False;
  lblQuickStatus.Width := 250;
  lblQuickStatus.Anchors := [akTop, akRight];
  lblQuickStatus.Left := 800 - 250;

  pbQuick := TProgressBar.Create(Self);
  pbQuick.Parent := gbHQuick;
  pbQuick.Left := 16;
  pbQuick.Top := 134;
  pbQuick.Width := 800;
  pbQuick.Height := 16;
  pbQuick.Anchors := [akLeft, akTop, akRight];

  pbQuickMap := TPaintBox.Create(Self);
  pbQuickMap.Parent := gbHQuick;
  pbQuickMap.Left := 16;
  pbQuickMap.Top := 160;
  pbQuickMap.Width := 800;
  pbQuickMap.Height := 212;
  pbQuickMap.Anchors := [akLeft, akTop, akRight];
  pbQuickMap.Font.Name := 'Segoe UI';
  pbQuickMap.Font.Size := 8;
  pbQuickMap.OnPaint := QuickMapPaint;

  mmQuickRes := TMemo.Create(Self);
  mmQuickRes.Parent := gbHQuick;
  mmQuickRes.Left := 16;
  mmQuickRes.Top := 384;
  mmQuickRes.Width := 800;
  mmQuickRes.Height := 96;
  mmQuickRes.Anchors := [akLeft, akTop, akRight];
  mmQuickRes.ReadOnly := True;
  mmQuickRes.ScrollBars := ssVertical;
  mmQuickRes.WordWrap := True;
  mmQuickRes.BorderStyle := bsNone;
  mmQuickRes.Font.Name := 'Consolas';
  mmQuickRes.Font.Size := 10;
  mmQuickRes.TabStop := False;

  FQuickTimer := TTimer.Create(Self);
  FQuickTimer.Enabled := False;
  FQuickTimer.Interval := 100;
  FQuickTimer.OnTimer := QuickTimerTick;
  FQuickResult := Default(TQuickCheckResult);
  SetLength(FQuickCells, QCHECK_CELL_COUNT);

  // Переключатель режимов на верхней границе блока (как вкладки).
  pnlHtMode := TPanel.Create(Self);
  pnlHtMode.Parent := tabVolume;
  pnlHtMode.Left := 10;
  pnlHtMode.Top := 0;
  pnlHtMode.Width := 760;
  pnlHtMode.Height := 24;
  pnlHtMode.BevelOuter := bvNone;
  pnlHtMode.StyleElements := [];
  pnlHtMode.Color := FPal.MainBg;

  segHtFull := THtModeTab.Create(Self);
  segHtFull.Parent := pnlHtMode;
  segHtFull.Left := 0;
  segHtFull.Top := 0;
  segHtFull.Width := 378;
  segHtFull.Height := 24;
  segHtFull.Caption := 'Линейная запись и проверка всего объёма (аналог h2testw)';
  segHtFull.Tag := 0;
  segHtFull.OnClick := segHtModeClick;

  segHtQuick := THtModeTab.Create(Self);
  segHtQuick.Parent := pnlHtMode;
  segHtQuick.Left := 382;
  segHtQuick.Top := 0;
  segHtQuick.Width := 378;
  segHtQuick.Height := 24;
  segHtQuick.Caption := 'Быстрая проверка (аналог ValiDrive)';
  segHtQuick.Tag := 1;
  segHtQuick.OnClick := segHtModeClick;

  pnlHtMode.BringToFront;
  UpdateHtModeColors;

  ShowQuickResultText;
  UpdateQuickInfo;
  UpdateHtFreeSpace;
  UpdateHtDeleteButton;
end;

procedure TMainForm.BuildReportTab;
begin
  lblReportHint := NewLabel(tabReport,
    'Отчёт объединяет состояние здоровья, SMART/Health, TRIM, HMB и расшифровку NAND Flash в один файл. ' +
    'Если полная диагностика ещё не выполнялась, она будет запущена автоматически перед сохранением.',
    16, 16, 9, False, FPal.Meta);
  lblReportHint.Width := 820;
  lblReportHint.Height := 48;
  lblReportHint.WordWrap := True;
  lblReportHint.AutoSize := False;

  btnSaveHtml := NewButton(tabReport, 'Сохранить HTML', 16, 76, 180, 38, btnSaveHtmlClick);
  btnSaveJson := NewButton(tabReport, 'Сохранить JSON', 208, 76, 170, 38, btnSaveJsonClick);
  btnSaveMd := NewButton(tabReport, 'Сохранить Markdown', 390, 76, 190, 38, btnSaveMdClick);

  lblReportPath := NewLabel(tabReport, '', 16, 128, 9, True);
  lblReportPath.Width := 820;
  lblReportPath.Height := 22;
  lblReportPath.AutoSize := False;
  lblReportPath.Anchors := [akLeft, akTop, akRight];

  mmReportPreview := TMemo.Create(Self);
  mmReportPreview.Parent := tabReport;
  mmReportPreview.Left := 16;
  mmReportPreview.Top := 158;
  mmReportPreview.Width := 900;
  mmReportPreview.Height := 380;
  mmReportPreview.Anchors := [akLeft, akTop, akRight, akBottom];
  mmReportPreview.ReadOnly := True;
  mmReportPreview.ScrollBars := ssVertical;
  mmReportPreview.WordWrap := True;
  mmReportPreview.BorderStyle := bsNone;
  mmReportPreview.Font.Name := 'Consolas';
  mmReportPreview.Font.Size := 10;
  mmReportPreview.TabStop := False;
end;

{ ---------------------------------------------------------------------------
  Theme and drive filter helpers
  --------------------------------------------------------------------------- }
function TMainForm.MakeSegment(AParent: TPanel; const ACaption: string;
  ALeft, AWidth: Integer; AHandler: TNotifyEvent; ATag: Integer): TPanel;
begin
  Result := TPanel.Create(Self);
  Result.Parent := AParent;
  Result.Caption := ACaption;
  Result.Left := ALeft;
  Result.Top := 0;
  Result.Width := AWidth;
  Result.Height := AParent.Height;
  Result.BevelOuter := bvNone;
  Result.StyleElements := [];
  Result.Alignment := taCenter;
  Result.VerticalAlignment := taVerticalCenter;
  Result.Cursor := crHandPoint;
  Result.Tag := ATag;
  Result.OnClick := AHandler;
  Result.Font.Name := 'Segoe UI';
  Result.Font.Size := 8;
  Result.Font.Style := [fsBold];
end;

procedure TMainForm.InitPalette;
begin
  if FThemeLight then
  begin
    FPal.TopBg := RGB(247, 249, 252);
    FPal.LeftBg := RGB(235, 239, 246);
    FPal.MainBg := RGB(243, 246, 250);
    FPal.ControllerBarBg := RGB(219, 233, 250);
    FPal.Text := RGB(20, 26, 36);
    FPal.TextDim := RGB(78, 92, 110);
    FPal.SectionTitle := RGB(76, 92, 112);
    FPal.Hint := RGB(85, 99, 116);
    FPal.HintDim := RGB(92, 105, 122);
    FPal.Meta := RGB(82, 96, 114);
    FPal.ControllerAccent := RGB(0, 92, 168);
    FPal.Accent := RGB(0, 108, 200);
    FPal.AccentHover := RGB(20, 134, 224);
    FPal.AccentDisabled := RGB(190, 198, 210);
    FPal.AccentText := clWhite;
    FPal.DriveSelBg := RGB(204, 224, 248);
    FPal.DriveSelBar := RGB(0, 108, 200);
    FPal.DriveText := RGB(20, 26, 36);
    FPal.DriveMeta := RGB(82, 96, 114);
    FPal.DangerText := RGB(166, 78, 0);
    FPal.AdminOk := RGB(16, 124, 66);
    FPal.AdminWarn := RGB(168, 100, 0);
    FPal.SegBg := RGB(222, 229, 239);
    FPal.SegText := RGB(68, 82, 100);
    FPal.SegActiveBg := RGB(0, 108, 200);
    FPal.SegActiveText := clWhite;
  end
  else
  begin
    FPal.TopBg := RGB(16, 20, 28);
    FPal.LeftBg := RGB(23, 26, 33);
    FPal.MainBg := RGB(20, 23, 30);
    FPal.ControllerBarBg := RGB(25, 32, 43);
    FPal.Text := clWhite;
    FPal.TextDim := RGB(138, 152, 172);
    FPal.SectionTitle := RGB(125, 142, 164);
    FPal.Hint := RGB(140, 152, 170);
    FPal.HintDim := RGB(110, 124, 144);
    FPal.Meta := RGB(150, 162, 180);
    FPal.ControllerAccent := RGB(112, 210, 255);
    FPal.Accent := RGB(0, 122, 204);
    FPal.AccentHover := RGB(32, 145, 225);
    FPal.AccentDisabled := RGB(64, 72, 84);
    FPal.AccentText := clWhite;
    FPal.DriveSelBg := RGB(32, 58, 92);
    FPal.DriveSelBar := RGB(82, 148, 255);
    FPal.DriveText := clWhite;
    FPal.DriveMeta := RGB(148, 160, 178);
    FPal.DangerText := RGB(255, 190, 120);
    FPal.AdminOk := RGB(80, 220, 150);
    FPal.AdminWarn := RGB(255, 190, 80);
    FPal.SegBg := RGB(31, 37, 47);
    FPal.SegText := RGB(150, 164, 184);
    FPal.SegActiveBg := RGB(0, 122, 204);
    FPal.SegActiveText := clWhite;
  end;
end;

procedure TMainForm.LoadThemeStyle(ALight: Boolean);
var
  StyleFile: string;
  Style: TStyleManager.TStyleServicesHandle;
begin
  Style := nil;
  if ALight then
  begin
    if FStyleLight = nil then
    begin
      StyleFile := ExtractFilePath(ParamStr(0)) + 'styles\Windows11_Modern_Light.vsf';
      if FileExists(StyleFile) then
        try
          FStyleLight := TStyleManager.LoadFromFile(StyleFile);
        except
          FStyleLight := nil;
        end;
    end;
    Style := FStyleLight;
  end
  else
  begin
    if FStyleDark = nil then
    begin
      StyleFile := ExtractFilePath(ParamStr(0)) + 'styles\Windows11_Modern_Dark.vsf';
      if FileExists(StyleFile) then
        try
          FStyleDark := TStyleManager.LoadFromFile(StyleFile);
        except
          FStyleDark := nil;
        end;
    end;
    Style := FStyleDark;
  end;
  if Style <> nil then
    try
      TStyleManager.SetStyle(Style);
    except
    end;
end;

procedure TMainForm.UpdateSegmentColors;

  procedure StyleSeg(ASeg: TPanel; AActive: Boolean);
  begin
    if ASeg = nil then
      Exit;
    ASeg.StyleElements := [];
    if AActive then
    begin
      ASeg.Color := FPal.SegActiveBg;
      ASeg.Font.Color := FPal.SegActiveText;
    end
    else
    begin
      ASeg.Color := FPal.SegBg;
      ASeg.Font.Color := FPal.SegText;
    end;
  end;

begin
  if pnlDriveFilter <> nil then
    pnlDriveFilter.Color := FPal.SegBg;
  if pnlTheme <> nil then
    pnlTheme.Color := FPal.SegBg;
  if pnlLang <> nil then
    pnlLang.Color := FPal.SegBg;
  StyleSeg(segFilterSsd, FDriveFilter = 0);
  StyleSeg(segFilterFlash, FDriveFilter = 1);
  StyleSeg(segFilterHdd, FDriveFilter = 2);
  StyleSeg(segFilterAll, FDriveFilter = 3);
  StyleSeg(segThemeDark, not FThemeLight);
  StyleSeg(segThemeLight, FThemeLight);
  StyleSeg(segLangRu, not IsEnglishUi);
  StyleSeg(segLangEn, IsEnglishUi);
end;

procedure TMainForm.ApplyThemeColors;
begin
  if pnlTop = nil then
    Exit;
  pnlTop.Color := FPal.TopBg;
  lblTitle.StyleElements := [];
  lblTitle.Font.Color := FPal.Text;
  lblMadeBy.StyleElements := [];
  lblMadeBy.Font.Color := FPal.TextDim;
  lblAuthorLink.StyleElements := [];
  lblAuthorLink.Font.Color := FPal.ControllerAccent;
  lblAdmin.StyleElements := [];
  if IsUserAnAdmin then
    lblAdmin.Font.Color := FPal.AdminOk
  else
    lblAdmin.Font.Color := FPal.AdminWarn;
  pnlLeft.Color := FPal.LeftBg;
  if lblDrives <> nil then
  begin
    lblDrives.StyleElements := [];
    lblDrives.Font.Color := FPal.SectionTitle;
  end;
  lbDrives.Color := FPal.LeftBg;
  lblDrivesHint.StyleElements := [];
  lblDrivesHint.Font.Color := FPal.HintDim;
  pnlMain.Color := FPal.MainBg;
  pnlDrive.Color := FPal.MainBg;
  lblModel.StyleElements := [];
  lblModel.Font.Color := FPal.Text;
  lblMeta.StyleElements := [];
  lblMeta.Font.Color := FPal.Meta;
  pnlTabs.Color := FPal.MainBg;
  if sbTools <> nil then
  begin
    sbTools.Color := FPal.MainBg;
    sbTools.StyleElements := [];
    // TScrollBoxStyleHook кэширует цвет кисти при создании окна, поэтому
    // после смены темы пересоздаём окно, чтобы фон вкладки «Инструменты»
    // соответствовал выбранной теме.
    if sbTools.HandleAllocated then
      sbTools.RecreateWnd;
  end;
  if lblHtFree <> nil then
  begin
    lblHtFree.StyleElements := [];
    lblHtFree.Font.Color := FPal.Hint;
  end;
  if lblHtLimit <> nil then
  begin
    lblHtLimit.StyleElements := [];
    lblHtLimit.Font.Color := FPal.Hint;
  end;
  if lblHtStatus <> nil then
  begin
    lblHtStatus.StyleElements := [];
    lblHtStatus.Font.Color := FPal.Hint;
  end;
  if lblHtPrecision <> nil then
  begin
    lblHtPrecision.StyleElements := [];
    lblHtPrecision.Font.Color := FPal.Hint;
  end;
  if lblHtSpeedStats <> nil then
  begin
    lblHtSpeedStats.StyleElements := [];
    lblHtSpeedStats.Font.Color := FPal.Text;
  end;
  if pnlHtMode <> nil then
  begin
    UpdateHtModeColors;
    if lblQuickPath <> nil then
    begin
      lblQuickPath.StyleElements := [];
      lblQuickPath.Font.Color := FPal.Hint;
    end;
    if lblQuickInfo <> nil then
    begin
      lblQuickInfo.StyleElements := [];
      lblQuickInfo.Font.Color := FPal.Hint;
    end;
    if lblQuickStatus <> nil then
    begin
      lblQuickStatus.StyleElements := [];
      lblQuickStatus.Font.Color := FPal.Hint;
    end;
    if pbQuickMap <> nil then
      pbQuickMap.Invalidate;
  end;
  if pbHtGraph <> nil then
    pbHtGraph.Invalidate;
  lblScanHint.StyleElements := [];
  lblScanHint.Font.Color := FPal.Hint;
  lblHealthHint.StyleElements := [];
  lblHealthHint.Font.Color := FPal.Hint;
  lblForcePrompt.StyleElements := [];
  lblForcePrompt.Font.Color := FPal.Hint;
  lblForceNote.StyleElements := [];
  lblForceNote.Font.Color := FPal.HintDim;
  if pnlForceArrow <> nil then
  begin
    pnlForceArrow.Color := FPal.SegBg;
    pnlForceArrow.Font.Color := FPal.SegText;
    pnlForceArrow.BringToFront;
  end;
  pnlOvController.Color := FPal.ControllerBarBg;
  lblOverviewController.StyleElements := [];
  lblOverviewController.Font.Color := FPal.ControllerAccent;
  lblDanger.StyleElements := [];
  lblDanger.Font.Color := FPal.DangerText;
  lblEraseInfo.StyleElements := [];
  lblEraseInfo.Font.Color := FPal.Meta;
  lblReportHint.StyleElements := [];
  lblReportHint.Font.Color := FPal.Meta;
  btnFullScan.Font.Color := FPal.AccentText;
  if btnFullScan.Enabled then
    btnFullScan.Color := FPal.Accent
  else
    btnFullScan.Color := FPal.AccentDisabled;
  UpdateSegmentColors;
  lbDrives.Invalidate;
  lvOverview.Invalidate;
  lvHealth.Invalidate;
  lvBanks.Invalidate;
  pcMain.Invalidate;
  if spOvSplit <> nil then
    spOvSplit.Invalidate;
  if spHealthSplit <> nil then
    spHealthSplit.Invalidate;
  if spFlashSplit <> nil then
    spFlashSplit.Invalidate;
  Invalidate;
end;

procedure ForceForegroundWindow(AHandle: HWND);
var
  FgHwnd: HWND;
  FgThread, CurThread: DWORD;
  Attached: Boolean;
begin
  if (AHandle = 0) or (not IsWindow(AHandle)) then
    Exit;
  CurThread := GetCurrentThreadId;
  FgHwnd := GetForegroundWindow;
  FgThread := 0;
  if FgHwnd <> 0 then
    FgThread := GetWindowThreadProcessId(FgHwnd, nil);
  Attached := False;
  if (FgThread <> 0) and (FgThread <> CurThread) then
    Attached := AttachThreadInput(CurThread, FgThread, True);
  try
    ShowWindow(AHandle, SW_SHOW);
    SetWindowPos(AHandle, HWND_TOPMOST, 0, 0, 0, 0,
      SWP_NOMOVE or SWP_NOSIZE or SWP_SHOWWINDOW);
    SetWindowPos(AHandle, HWND_NOTOPMOST, 0, 0, 0, 0,
      SWP_NOMOVE or SWP_NOSIZE or SWP_SHOWWINDOW);
    BringWindowToTop(AHandle);
    SetForegroundWindow(AHandle);
    SetActiveWindow(AHandle);
    SetFocus(AHandle);
  finally
    if Attached then
      AttachThreadInput(CurThread, FgThread, False);
  end;
end;

procedure TMainForm.ApplyTheme(ALight: Boolean);
var
  OldHandle: HWND;
  WasVisible, WasForeground: Boolean;
begin
  if FThemeLight = ALight then
  begin
    UpdateSegmentColors;
    Exit;
  end;

  OldHandle := Handle;
  WasVisible := IsWindowVisible(Handle);
  WasForeground := GetForegroundWindow = Handle;

  FThemeLight := ALight;
  InitPalette;
  LoadThemeStyle(ALight);
  ApplyThemeColors;
  FixLayout;

  // Окно обычно не пересоздаётся (см. WndProc). Но если VCL всё же
  // пересоздаст HWND, возвращаем окно на передний план и не теряем фокус.
  if Handle <> OldHandle then
  begin
    ForceTaskbarButton;
    if WasVisible then
    begin
      if not IsWindowVisible(Handle) then
        ShowWindow(Handle, SW_SHOW);
      if WasForeground then
        ForceForegroundWindow(Handle);
    end;
  end;
end;

procedure TMainForm.segFilterClick(Sender: TObject);
begin
  if FBusy then
    Exit;
  FDriveFilter := TComponent(Sender).Tag;
  UpdateSegmentColors;
  RefreshDrives;
end;

procedure TMainForm.segThemeClick(Sender: TObject);
begin
  if FBusy then
    Exit;
  ApplyTheme(TComponent(Sender).Tag = 1);
end;

procedure TMainForm.segLangClick(Sender: TObject);
var
  NewLang: TUiLanguage;
begin
  if TComponent(Sender).Tag = 1 then
    NewLang := ulEnglish
  else
    NewLang := ulRussian;
  if CurrentUiLanguage = NewLang then
    Exit;
  CurrentUiLanguage := NewLang;
  SaveLanguageChoice(NewLang);
  ApplyLanguage;
end;

procedure TMainForm.ApplyLanguage;
var
  D: TDriveInfo;
  Opt: TCollectOptions;
  NewSnap: TDriveSnapshot;
  Idx: Integer;
begin
  if (btnRefresh = nil) or (tabOverview = nil) then
    Exit;

  btnRefresh.Caption := Localize('Обновить список', 'Refresh list');
  btnUpdate.Caption := Localize('Обновления', 'Updates');
  segThemeDark.Caption := Localize('Тёмная', 'Dark');
  segThemeLight.Caption := Localize('Светлая', 'Light');
  lblDrives.Caption := Localize('НАКОПИТЕЛИ', 'DRIVES');

  if IsUserAnAdmin then
  begin
    lblAdmin.Caption := Localize('● Режим администратора', '● Administrator mode');
    lblDrivesHint.Caption := Localize(
      'Режим администратора активен. SMART и Flash ID доступны не на всех USB-контроллерах.',
      'Administrator mode is active. SMART and Flash ID are not available on every USB controller.');
    lblScanHint.Caption := Localize(
      'SMART · TRIM · HMB · Flash ID',
      'SMART · TRIM · HMB · Flash ID');
  end
  else
  begin
    lblAdmin.Caption := Localize('● Нужны права администратора', '● Administrator rights required');
    lblDrivesHint.Caption := Localize(
      'Для SMART и Flash ID нужны права администратора',
      'Administrator rights are required for SMART and Flash ID');
    lblScanHint.Caption := Localize(
      'SMART · TRIM · HMB · Flash ID (для Flash ID нужны права администратора)',
      'SMART · TRIM · HMB · Flash ID (Flash ID requires administrator rights)');
  end;

  // Вкладки
  tabOverview.Caption := Localize('Обзор', 'Overview');
  tabHealth.Caption := 'SMART';
  tabFlash.Caption := 'NAND Flash';
  tabTools.Caption := Localize('Инструменты', 'Tools');
  tabVolume.Caption := Localize('Проверка объёма', 'Volume Check');
  tabReport.Caption := Localize('Отчёт', 'Report');

  // Обзор
  if lvOverview.Columns.Count >= 2 then
  begin
    lvOverview.Columns[0].Caption := Localize('Параметр', 'Parameter');
    lvOverview.Columns[1].Caption := Localize('Значение', 'Value');
  end;
  if miOverviewCopyRow <> nil then
    miOverviewCopyRow.Caption := Localize('Копировать строку', 'Copy row');
  if miOverviewCopyValue <> nil then
    miOverviewCopyValue.Caption := Localize('Копировать значение', 'Copy value');
  if miOverviewCopyAll <> nil then
    miOverviewCopyAll.Caption := Localize('Копировать всё', 'Copy all');
  if btnFullScan <> nil then
    btnFullScan.Caption := Localize('Полная диагностика', 'Full diagnostics');

  // SMART
  lblHealthHint.Caption := Localize(
    'SMART-атрибуты ATA или показатели NVMe SMART/Health',
    'ATA SMART attributes or NVMe SMART/Health indicators');
  btnHealthRefresh.Caption := Localize('Обновить SMART', 'Refresh SMART');
  if lvHealth.Columns.Count >= 5 then
  begin
    lvHealth.Columns[0].Caption := 'ID';
    lvHealth.Columns[1].Caption := Localize('Атрибут', 'Attribute');
    lvHealth.Columns[2].Caption := Localize('Raw / Значение', 'Raw / Value');
    lvHealth.Columns[3].Caption := 'V / W / T';
    lvHealth.Columns[4].Caption := Localize('Статус', 'Status');
  end;

  // NAND Flash
  lblForcePrompt.Caption := Localize('Семейство контроллера:', 'Controller family:');
  if cbController.Items.Count > 0 then
  begin
    // При смене Items[0] VCL может сбросить выбранный пункт — сохраняем его.
    Idx := cbController.ItemIndex;
    cbController.Items[0] := Localize('Авто (определить автоматически)',
      'Auto (detect automatically)');
    if (Idx >= 0) and (Idx < cbController.Items.Count) then
      cbController.ItemIndex := Idx;
  end;
  cbController.Hint := Localize(
    'Семейство контроллера для чтения Flash ID. Обычно оставляйте «Авто»; ' +
    'выберите вручную, если автоопределение не сработало.',
    'Controller family for reading Flash ID. Usually keep "Auto"; ' +
    'select it manually if auto-detection did not work.');
  btnFlash.Caption := Localize('Читать Flash ID', 'Read Flash ID');
  lblForceNote.Caption := Localize(
    'Если автоопределение не сработало, выберите семейство контроллера вручную.',
    'If auto-detection failed, select the controller family manually.');
  if lvBanks.Columns.Count >= 3 then
  begin
    lvBanks.Columns[0].Caption := 'Bank';
    lvBanks.Columns[1].Caption := 'Flash ID';
    lvBanks.Columns[2].Caption := Localize('Расшифровка', 'Decode');
  end;

  // Инструменты
  gbBench.Caption := Localize(' Бенчмарк случайного ввода-вывода ', ' Random I/O benchmark ');
  rbBenchRead.Caption := Localize(
    'Чтение с диска (только чтение, безопасно)',
    'Read from disk (read-only, safe)');
  rbBenchFile.Caption := Localize(
    'Чтение + запись в тестовый файл (файл создаётся во временной папке и удаляется)',
    'Read + write to a test file (created in a temp folder and deleted)');
  lblBlock.Caption := Localize('Блок, байт:', 'Block, bytes:');
  lblQueue.Caption := Localize('Очередь:', 'Queue:');
  lblSec.Caption := Localize('Секунд:', 'Seconds:');
  lblSize.Caption := Localize('Область, МБ:', 'Area, MB:');
  lblPath.Caption := Localize('Папка для файла:', 'Folder for file:');
  btnBenchStart.Caption := Localize('Запустить', 'Start');
  btnBenchCancel.Caption := Localize('Отмена', 'Cancel');
  if btnBenchStart.Enabled then
    lblBenchStatus.Caption := Localize('Готово', 'Ready');
  lblTrimInfo.Text := Localize('Нажмите «Проверить TRIM»', 'Click "Test TRIM"');
  btnTrim.Caption := Localize('Проверить TRIM', 'Test TRIM');
  lblHmbInfo.Text := Localize('Нажмите «Проверить HMB»', 'Click "Test HMB"');
  btnHmb.Caption := Localize('Проверить HMB', 'Test HMB');
  gbDanger.Caption := Localize(' Опасные операции ', ' Dangerous operations ');
  lblDanger.Caption := Localize(
    'Secure Erase (NVMe Format NVM) уничтожает ВСЕ данные на накопителе без возможности восстановления. ' +
    'Команда отправляется только для NVMe и только после двойного подтверждения. ' +
    'Убедитесь, что выбрана правильная модель и сделана резервная копия.',
    'Secure Erase (NVMe Format NVM) destroys ALL data on the drive with no recovery. ' +
    'The command is sent only for NVMe and only after double confirmation. ' +
    'Make sure the correct model is selected and a backup exists.');
  btnSecureErase.Caption := 'Secure Erase (NVMe)…';

  // Проверка объёма
  gbHTest.Caption := '';
  gbHQuick.Caption := '';
  if segHtFull <> nil then
    segHtFull.Caption := Localize(
      'Линейная запись и проверка всего объёма (аналог h2testw)',
      'Sequential write and full-volume verification (h2testw-like)');
  if segHtQuick <> nil then
    segHtQuick.Caption := Localize('Быстрая проверка (аналог ValiDrive)',
      'Quick check (ValiDrive-like)');
  UpdateHtModeColors;
  lblQuickPath.Caption := Localize('Папка:', 'Folder:');
  btnQuickStart.Caption := Localize('Быстрая проверка', 'Quick check');
  btnQuickCancel.Caption := Localize('Отмена', 'Cancel');
  if not FQuickRunning then
    ShowQuickResultText;
  UpdateQuickInfo;
  if pbQuickMap <> nil then
    pbQuickMap.Invalidate;
  lblHtPath.Caption := Localize('Папка:', 'Folder:');
  lblHtLimit.Caption := Localize('Лимит, МБ (0 — всё свободное):', 'Limit, MB (0 — all free space):');
  chkHtAutoDelete.Caption := Localize('Удалять тестовые файлы после проверки автоматически',
    'Delete test files automatically after verification');
  chkHtAutoDelete.Hint := Localize(
    'Если включено, созданные тестом файлы удаляются сразу после завершения проверки.',
    'When enabled, files created by the test are deleted automatically after verification.');
  lblHtPrecision.Caption := Localize('Точность графика:', 'Graph precision:');
  rbHtPrecTime.Caption := Localize('По времени', 'By time');
  rbHtPrecSize.Caption := Localize('По размеру блока', 'By block size');
  lblHtPrecision.Hint := Localize(
    'Интервал усреднения точек графика: по времени или по объёму данных (размеру блока).',
    'Averaging interval for graph points: by time or by data volume (block size).');
  rbHtPrecTime.Hint := lblHtPrecision.Hint;
  rbHtPrecSize.Hint := lblHtPrecision.Hint;
  cbHtPrecision.Hint := lblHtPrecision.Hint;
  UpdateHtPrecisionItems;
  UpdateHtGraphPrecision;
  UpdateHtSpeedStatsLabel;
  btnHtStart.Caption := Localize('Записать и проверить', 'Write and verify');
  btnHtCancel.Caption := Localize('Отмена', 'Cancel');
  btnHtDelete.Caption := Localize('Удалить тестовые файлы', 'Delete test files');
  if (not FHtRunning) and (mmHtRes.Text = '') then
    lblHtStatus.Caption := Localize('Готово', 'Ready');
  if pbHtGraph <> nil then
    pbHtGraph.Hint := Localize(
      'Нажмите, чтобы открыть график на весь экран. Правая кнопка — сохранить.',
      'Click to open the chart full screen. Right-click to save.');
  if miHtGraphOpen <> nil then
    miHtGraphOpen.Caption := Localize('Открыть на весь экран', 'Open full screen');
  if miHtGraphSave <> nil then
    miHtGraphSave.Caption := Localize('Сохранить график как PNG…', 'Save chart as PNG…');

  // Отчёт
  lblReportHint.Caption := Localize(
    'Отчёт объединяет состояние здоровья, SMART/Health, TRIM, HMB и расшифровку NAND Flash в один файл. ' +
    'Если полная диагностика ещё не выполнялась, она будет запущена автоматически перед сохранением.',
    'The report combines health status, SMART/Health, TRIM, HMB and NAND Flash decoding into one file. ' +
    'If full diagnostics has not been run yet, it will start automatically before saving.');
  btnSaveHtml.Caption := Localize('Сохранить HTML', 'Save HTML');
  btnSaveJson.Caption := Localize('Сохранить JSON', 'Save JSON');
  btnSaveMd.Caption := Localize('Сохранить Markdown', 'Save Markdown');

  // Контекстные меню
  if miTableCopyRow <> nil then
    miTableCopyRow.Caption := Localize('Копировать строку', 'Copy row');
  if miTableCopyAll <> nil then
    miTableCopyAll.Caption := Localize('Копировать всё', 'Copy all');
  if miMemoCopy <> nil then
    miMemoCopy.Caption := Localize('Копировать', 'Copy');
  if miMemoCopyAll <> nil then
    miMemoCopyAll.Caption := Localize('Копировать всё', 'Copy all');

  // Если сейчас нет активной операции, пересобираем снимок текущего диска:
  // так все сохранённые тексты (SMART, Identify, Flash, паспорт USB) получают
  // формулировки на только что выбранном языке.
  if (FSnapshot <> nil) and (not FBusy) and (not FHtRunning) and (not FQuickRunning) and
    (not FUpdateBusy) and
    (lbDrives.ItemIndex >= 0) and (lbDrives.ItemIndex <= High(FDrives)) then
  begin
    D := FDrives[lbDrives.ItemIndex];
    Opt := DefaultCollectOptions;
    Opt.DoFlash := FSnapshot.Flash.Attempted;
    Screen.Cursor := crHourGlass;
    try
      try
        NewSnap := CollectSnapshot(D, FDb, Opt);
        NewSnap.Info := D;
        FCurrentCacheKey := ClipCacheKey(D);
        SetSnapshot(NewSnap);
      except
        // Если переопрос диска не удался, оставляем прежний снимок и просто
        // обновляем интерфейсные подписи на новом языке.
      end;
    finally
      Screen.Cursor := crDefault;
    end;
  end;

  if FSnapshot <> nil then
  begin
    UpdateAll;
    UpdateHtFreeSpace;
    UpdateHtDeleteButton;
    if (not FBusy) and (not FHtRunning) and (not FQuickRunning) and (not FUpdateBusy) then
      sbStatus.SimpleText := Localize('Выбран накопитель: ', 'Selected drive: ') +
        FSnapshot.Info.Model;
  end
  else
  begin
    lblModel.Caption := Localize('Накопитель не выбран', 'No drive selected');
    lblMeta.Caption := '';
    lblBadgeText.Caption := Localize('Нет данных', 'No data');
    lblOverviewController.Caption := Localize('Контроллер: нет данных', 'Controller: no data');
    lblController.Caption := Localize('Контроллер: не определён', 'Controller: not determined');
    lblReportPath.Caption := '';
    mmSummary.Text := '';
    mmHealthInfo.Text := '';
    mmFlash.Text := '';
    if IsUserAnAdmin then
      lblEraseInfo.Caption := Localize('Только для NVMe.', 'NVMe only.')
    else
      lblEraseInfo.Caption := Localize('Требуются права администратора',
        'Administrator rights are required');
    if (not FBusy) and (not FHtRunning) and (not FQuickRunning) and (not FUpdateBusy) then
      sbStatus.SimpleText := Localize('Готово', 'Ready');
  end;
  if pbHtGraph <> nil then
    pbHtGraph.Invalidate;
  lbDrives.Invalidate;
  UpdateSegmentColors;
  if FShownInit then
    FixLayout;
end;

{ ---------------------------------------------------------------------------
  Lifecycle
  --------------------------------------------------------------------------- }
procedure TMainForm.FormCreate(Sender: TObject);
var
  IconFile: string;
begin
  // Application / taskbar icon (loaded from ssdchecker.ico next to the exe)
  IconFile := ExtractFilePath(ParamStr(0)) + 'ssdchecker.ico';
  if FileExists(IconFile) then
    try
      Self.Icon.LoadFromFile(IconFile);
      Application.Icon.Assign(Self.Icon);
    except
      // Keep the default icon if the .ico file is missing or unreadable
    end;

  if not FDb.LoadDefault then
    sbStatus.SimpleText := Localize('База NAND не загружена: ', 'NAND database not loaded: ') + FDb.ErrorMessage;

  if IsUserAnAdmin then
  begin
    lblAdmin.Caption := Localize('● Режим администратора', '● Administrator mode');
    lblAdmin.StyleElements := [];
    lblAdmin.Font.Color := FPal.AdminOk;
  end
  else
  begin
    lblAdmin.Caption := Localize('● Нужны права администратора', '● Administrator rights required');
    lblAdmin.StyleElements := [];
    lblAdmin.Font.Color := FPal.AdminWarn;
  end;
  ApplyLanguage;
  RefreshDrives;
end;

procedure TMainForm.FormDestroy(Sender: TObject);
begin
  if FHtTimer <> nil then
    FHtTimer.Enabled := False;
  if FHtWorker <> nil then
  begin
    if FHtWorker is TH2TestWorker then
      TH2TestWorker(FHtWorker).RequestCancel;
    FHtWorker.WaitFor;
    FreeAndNil(FHtWorker);
  end;
  if FQuickTimer <> nil then
    FQuickTimer.Enabled := False;
  if FQuickWorker <> nil then
  begin
    if FQuickWorker is THtQuickWorker then
      THtQuickWorker(FQuickWorker).RequestCancel;
    FQuickWorker.WaitFor;
    FreeAndNil(FQuickWorker);
  end;
  if FUpdateThread <> nil then
  begin
    FUpdateThread.Terminate;
    FUpdateThread.WaitFor;
    TThread.RemoveQueuedEvents(FUpdateThread);
    FreeAndNil(FUpdateThread);
  end;
  FSnapshot.Free;
  ClearSnapshotCache;
  FDb.Free;
end;

procedure TMainForm.FormShow(Sender: TObject);
var
  I, J, N: Integer;
  P: string;
  NoUpdate: Boolean;
  R: TRect;
  TabH: Integer;
  FirstShow: Boolean;
begin
  NoUpdate := False;
  FirstShow := not FShownInit;
  if not FShownInit then
  begin
    FShownInit := True;
    // The runtime-created form may be owned by the hidden TApplication window,
    // which hides its taskbar button. Make it unowned and taskbar-eligible.
    ShowWindow(Handle, SW_HIDE);
    ForceTaskbarButton;
    ShowWindow(Handle, SW_SHOW);
  end;
  // Уменьшаем именно высоту полосы вкладок на 20% от фактической,
  // сохраняя масштаб и размер шрифта без изменений.
  if (pcMain.TabHeight = 0) and (pcMain.PageCount > 0) then
  begin
    R := pcMain.TabRect(0);
    TabH := R.Bottom - R.Top;
    if TabH > 0 then
      pcMain.TabHeight := Round(TabH * 0.8);
  end;
  // Keep the window inside the working area on small / scaled screens
  if (Screen.WorkAreaRect.Width > 0) and (Width > Screen.WorkAreaRect.Width) then
    Width := Screen.WorkAreaRect.Width - PX(16);
  if (Screen.WorkAreaRect.Height > 0) and (Height > Screen.WorkAreaRect.Height) then
    Height := Screen.WorkAreaRect.Height - PX(16);
  if FirstShow then
    FInitOvSplitPending := True;
  FixLayout;
  // Make sure small/large window icons are set for the taskbar and Alt+Tab
  if Self.Icon.Handle <> 0 then
  begin
    SendMessage(Handle, WM_SETICON, 0, LPARAM(Self.Icon.Handle));
    SendMessage(Handle, WM_SETICON, 1, LPARAM(Self.Icon.Handle));
    SendMessage(Handle, WM_SETICON, 2, LPARAM(Self.Icon.Handle));
  end;
  // Optional command-line helpers for automation and screenshots:
  //   /drive=<PhysicalDrive index>  /tab=<0..4>  /scan
  for I := 1 to ParamCount do
  begin
    P := ParamStr(I);
    if SameText(P, '/scan') then
      CollectFull(True)
    else if P.StartsWith('/drive=', True) then
    begin
      N := StrToIntDef(Copy(P, 8, MaxInt), -1);
      for J := 0 to High(FDrives) do
        if FDrives[J].Index = N then
        begin
          lbDrives.ItemIndex := J;
          SelectDrive(J);
          Break;
        end;
    end
    else if P.StartsWith('/tab=', True) then
    begin
      N := StrToIntDef(Copy(P, 6, MaxInt), 0);
      if (N >= 0) and (N < pcMain.PageCount) then
        pcMain.ActivePageIndex := N;
    end
    else if SameText(P, '/noupdate') then
      NoUpdate := True;
  end;
  if not NoUpdate then
    UpdateAutoCheck;
end;

procedure RefreshStyleHookColors(AControl: TWinControl);
var
  I: Integer;
  C: TControl;
  DC: HDC;
begin
  // Некоторые стандартные контролы (TMemo, TListBox, TComboBox) кэшируют
  // цвета кисти в style hook. При смене стиля без пересоздания окна
  // обновляем кэш, отправив им CN_CTLCOLORSTATIC с рабочим DC.
  for I := 0 to AControl.ControlCount - 1 do
  begin
    C := AControl.Controls[I];
    if not (C is TWinControl) then
      Continue;
    if ((C is TCustomEdit) or (C is TCustomListBox) or (C is TCustomComboBox)) and
      TWinControl(C).HandleAllocated then
    begin
      DC := GetDC(TWinControl(C).Handle);
      if DC <> 0 then
      try
        SendMessage(TWinControl(C).Handle, CN_CTLCOLORSTATIC, WPARAM(DC),
          LPARAM(TWinControl(C).Handle));
      finally
        ReleaseDC(TWinControl(C).Handle, DC);
      end;
    end;
    RefreshStyleHookColors(TWinControl(C));
  end;
end;

procedure TMainForm.WndProc(var Message: TMessage);
begin
  // VCL по умолчанию на CM_CUSTOMSTYLECHANGED пересоздаёт окно формы
  // (CM_RECREATEWND): окно на мгновение исчезает и теряет активацию.
  // Применяем новый стиль без пересоздания HWND: рассылаем CM_STYLECHANGED
  // дочерним контролам и перерисовываем окно вместе с рамкой.
  if (Message.Msg = CM_CUSTOMSTYLECHANGED) and HandleAllocated then
  begin
    SendMessage(Handle, WM_SETREDRAW, 0, 0);
    try
      Perform(CM_STYLECHANGED, 0, 0);
      RefreshStyleHookColors(Self);
    finally
      SendMessage(Handle, WM_SETREDRAW, 1, 0);
      SetWindowPos(Handle, 0, 0, 0, 0, 0,
        SWP_NOMOVE or SWP_NOSIZE or SWP_NOZORDER or SWP_NOACTIVATE or SWP_FRAMECHANGED);
      RedrawWindow(Handle, nil, 0,
        RDW_INVALIDATE or RDW_ERASE or RDW_FRAME or RDW_ALLCHILDREN or RDW_UPDATENOW);
    end;
    Exit;
  end;
  inherited WndProc(Message);
end;

procedure TMainForm.FormResize(Sender: TObject);
begin
  if pnlTop = nil then
    Exit;
  FixLayout;
end;

procedure TMainForm.ForceTaskbarButton;
var
  ExStyle: NativeInt;
begin
  if GetWindow(Handle, GW_OWNER) <> 0 then
    SetWindowLongPtr(Handle, GWLP_HWNDPARENT, 0);
  ExStyle := GetWindowLongPtr(Handle, GWL_EXSTYLE);
  if (ExStyle and WS_EX_APPWINDOW) = 0 then
    SetWindowLongPtr(Handle, GWL_EXSTYLE, ExStyle or WS_EX_APPWINDOW);
  if Application.Handle <> 0 then
    ShowWindow(Application.Handle, SW_HIDE);
end;

procedure TMainForm.FixLayout;
var
  AdminLeft, AdminWidth: Integer;
  Available, MinSide: Integer;
  ToolsY, ToolsW, ScrollBarW: Integer;
begin
  if (pnlTop = nil) or (pnlFlashTop = nil) or (lbDrives = nil) then
    Exit;
  // Overview: splitter between upper and lower blocks; equal heights initially.
  if (pnlOvUpper <> nil) and (pnlOvLower <> nil) and (spOvSplit <> nil) then
  begin
    MinSide := PX(120);
    spOvSplit.MinSize := MinSide;
    Available := tabOverview.ClientHeight - spOvSplit.Height;
    if Available >= MinSide * 2 then
    begin
      if not FOvSplitInit then
      begin
        if FInitOvSplitPending then
        begin
          pnlOvUpper.Height := Available div 2;
          FOvSplitInit := True;
          FInitOvSplitPending := False;
        end;
      end
      else
      begin
        if pnlOvUpper.Height < MinSide then
          pnlOvUpper.Height := MinSide;
        if pnlOvUpper.Height > Available - MinSide then
          pnlOvUpper.Height := Available - MinSide;
      end;
    end;
  end;
  // Left column: drive list stretches down to the bottom-left hint
  lbDrives.Left := 0;
  lbDrives.Top := PX(44);
  lbDrives.Width := pnlLeft.ClientWidth;
  lblDrivesHint.Top := pnlLeft.ClientHeight - lblDrivesHint.Height - PX(12);
  lblDrivesHint.Width := pnlLeft.ClientWidth - PX(36);
  lbDrives.Height := lblDrivesHint.Top - PX(8) - lbDrives.Top;

  // Заголовок: подпись «made by ...» выравниваем по базовой линии названия.
  lblMadeBy.Left := lblTitle.Left + lblTitle.Width + PX(14);
  lblMadeBy.Top := lblTitle.Top + lblTitle.Height - lblMadeBy.Height - PX(6);
  lblAuthorLink.Left := lblMadeBy.Left + lblMadeBy.Width + PX(5);
  lblAuthorLink.Top := lblMadeBy.Top;

  // Right-anchored controls need explicit positions after the form has its real size
  btnRefresh.Left := pnlTop.ClientWidth - btnRefresh.Width - PX(20);
  btnUpdate.Left := btnRefresh.Left - btnUpdate.Width - PX(14);
  // Порядок справа налево: Refresh, Update, RU/EN, Theme.
  pnlLang.Left := btnUpdate.Left - pnlLang.Width - PX(14);
  pnlTheme.Left := pnlLang.Left - pnlTheme.Width - PX(10);
  lblBadge.Left := pnlDrive.ClientWidth - lblBadge.Width - PX(26);

  // Статус администратора сжимается под свободное место между автором и темой
  AdminLeft := lblAuthorLink.Left + lblAuthorLink.Width + PX(20);
  AdminWidth := pnlTheme.Left - PX(14) - AdminLeft;
  if AdminWidth >= PX(120) then
  begin
    if AdminWidth > PX(400) then
      AdminWidth := PX(400);
    lblAdmin.Visible := True;
    lblAdmin.Width := AdminWidth;
    lblAdmin.Left := pnlTheme.Left - PX(14) - AdminWidth;
  end
  else
    lblAdmin.Visible := False;

  btnHealthRefresh.Left := pnlHealthTop.ClientWidth - btnHealthRefresh.Width - PX(4);
  btnFullScan.Left := pnlOvTop.ClientWidth - btnFullScan.Width - PX(4);
  pnlDriveFilter.Left := pnlLeft.ClientWidth - pnlDriveFilter.Width - PX(16);
  pnlDriveFilter.Top := PX(10);

  // Вкладка NAND Flash: длинный статус контроллера не наезжает на комбобокс
  lblController.Width := pnlFlashTop.ClientWidth - PX(8);
  if pnlForceArrow <> nil then
  begin
    pnlForceArrow.Left := cbController.Left + cbController.Width - PX(28);
    pnlForceArrow.Top := cbController.Top;
    pnlForceArrow.Width := PX(28);
    pnlForceArrow.Height := cbController.Height;
  end;
  btnFlash.Left := cbController.Left + cbController.Width + PX(24);
  lblForceNote.Width := pnlFlashTop.ClientWidth - PX(8);

  // Гибкие колонки таблиц подстраиваются под доступную ширину;
  // ширины остальных колонок сохраняются после ручного перетаскивания.
  if lvOverview.Columns.Count >= 2 then
    lvOverview.Columns[1].Width := Max(PX(140), lvOverview.ClientWidth - lvOverview.Columns[0].Width - PX(28));
  if lvHealth.Columns.Count >= 5 then
    lvHealth.Columns[2].Width := Max(PX(160), lvHealth.ClientWidth - lvHealth.Columns[0].Width -
      lvHealth.Columns[1].Width - lvHealth.Columns[3].Width - lvHealth.Columns[4].Width - PX(28));
  if lvBanks.Columns.Count >= 3 then
    lvBanks.Columns[2].Width := Max(PX(160), lvBanks.ClientWidth - lvBanks.Columns[0].Width -
      lvBanks.Columns[1].Width - PX(28));

  // Явная раскладка блоков вкладки «Инструменты» внутри прокручиваемой области:
  // бенчмарк случайного I/O -> TRIM/HMB -> опасные операции.
  if (sbTools <> nil) and (gbBench <> nil) and
     (pnlToolsTop <> nil) and (gbDanger <> nil) then
  begin
    ScrollBarW := GetSystemMetrics(SM_CXVSCROLL);
    ToolsW := sbTools.Width - ScrollBarW - PX(4);
    if ToolsW < PX(300) then
      ToolsW := PX(300);
    ToolsY := PX(2);

    gbBench.Left := PX(2);
    gbBench.Top := ToolsY;
    gbBench.Width := ToolsW;
    gbBench.Height := PX(252);
    Inc(ToolsY, gbBench.Height + PX(6));

    pnlToolsTop.Left := PX(2);
    pnlToolsTop.Top := ToolsY;
    pnlToolsTop.Width := ToolsW;
    pnlToolsTop.Height := PX(126);
    Inc(ToolsY, pnlToolsTop.Height + PX(4));

    gbDanger.Left := PX(2);
    gbDanger.Top := ToolsY;
    gbDanger.Width := ToolsW;
    gbDanger.Height := PX(170);
    Inc(ToolsY, gbDanger.Height + PX(6));

    sbTools.VertScrollBar.Range := ToolsY;
    sbTools.VertScrollBar.Visible := ToolsY > sbTools.ClientHeight;
  end;

  // Отдельные страницы «Проверка объёма»: полная и быстрая.
  if (tabVolume <> nil) and (gbHTest <> nil) then
  begin
    gbHTest.Left := PX(4);
    gbHTest.Top := PX(4);
    gbHTest.Width := Max(PX(300), tabVolume.ClientWidth - PX(8));
    gbHTest.Height := PX(504);
    if gbHQuick <> nil then
    begin
      gbHQuick.Left := gbHTest.Left;
      gbHQuick.Top := gbHTest.Top;
      gbHQuick.Width := gbHTest.Width;
      gbHQuick.Height := gbHTest.Height;
    end;
    if pnlHtMode <> nil then
    begin
      pnlHtMode.Left := gbHTest.Left + PX(8);
      pnlHtMode.Top := 0;
      pnlHtMode.Width := Max(PX(200), gbHTest.Width - PX(16));
      pnlHtMode.Height := PX(24);
      if segHtFull <> nil then
      begin
        segHtFull.Left := 0;
        segHtFull.Top := 0;
        segHtFull.Height := pnlHtMode.ClientHeight;
        segHtFull.Width := (pnlHtMode.ClientWidth - PX(4)) div 2;
      end;
      if segHtQuick <> nil then
      begin
        segHtQuick.Left := segHtFull.Width + PX(4);
        segHtQuick.Top := 0;
        segHtQuick.Height := pnlHtMode.ClientHeight;
        segHtQuick.Width := pnlHtMode.ClientWidth - segHtQuick.Left;
      end;
      pnlHtMode.BringToFront;
    end;
  end;

  gbHmb.Width := pnlToolsTop.ClientWidth - gbHmb.Left - PX(2);
  btnTrim.Left := gbTrim.ClientWidth - btnTrim.Width - PX(10);
  lblTrimInfo.Width := btnTrim.Left - PX(12) - PX(8);
  btnHmb.Left := gbHmb.ClientWidth - btnHmb.Width - PX(12);
  lblHmbInfo.Width := btnHmb.Left - PX(12) - PX(8);

  btnPath.Left := gbBench.ClientWidth - btnPath.Width - PX(16);
  edtPath.Width := btnPath.Left - edtPath.Left - PX(8);
  lblBenchStatus.Left := gbBench.ClientWidth - lblBenchStatus.Width - PX(16);
  pbBench.Width := lblBenchStatus.Left - pbBench.Left - PX(12);
  mmBenchRes.Width := gbBench.ClientWidth - PX(32);

  // H2Test-режим: поля и график подстраиваются под ширину вкладки.
  btnHtPath.Left := gbHTest.ClientWidth - btnHtPath.Width - PX(16);
  edtHtPath.Width := btnHtPath.Left - edtHtPath.Left - PX(8);
  lblHtStatus.Left := gbHTest.ClientWidth - lblHtStatus.Width - PX(16);
  pbHt.Width := gbHTest.ClientWidth - PX(32);
  pbHtGraph.Width := gbHTest.ClientWidth - PX(32);
  // Счётчики скорости стоят справа от кнопок: ширина расширяется до 300,
  // но на узком окне не заходит на кнопки (остаётся зазор не меньше 8).
  lblHtSpeedStats.Width := PX(300);
  if lblHtSpeedStats.Width > gbHTest.ClientWidth - (btnHtDelete.Left + btnHtDelete.Width) - PX(24) then
    lblHtSpeedStats.Width := Max(PX(100), gbHTest.ClientWidth - (btnHtDelete.Left + btnHtDelete.Width) - PX(24));
  lblHtSpeedStats.Left := gbHTest.ClientWidth - lblHtSpeedStats.Width - PX(16);
  mmHtRes.Width := gbHTest.ClientWidth - PX(32);

  // Быстрая проверка: элементы подстраиваются под ширину блока.
  if gbHQuick <> nil then
  begin
    btnQuickPath.Left := gbHQuick.ClientWidth - btnQuickPath.Width - PX(16);
    edtQuickPath.Width := btnQuickPath.Left - edtQuickPath.Left - PX(8);
    lblQuickInfo.Width := gbHQuick.ClientWidth - PX(32);
    lblQuickStatus.Left := gbHQuick.ClientWidth - lblQuickStatus.Width - PX(16);
    pbQuick.Width := gbHQuick.ClientWidth - PX(32);
    pbQuickMap.Width := gbHQuick.ClientWidth - PX(32);
    mmQuickRes.Width := gbHQuick.ClientWidth - PX(32);
  end;

  lblDanger.Width := gbDanger.ClientWidth - PX(32);
  mmReportPreview.Width := tabReport.ClientWidth - PX(32);
  mmReportPreview.Height := tabReport.ClientHeight - mmReportPreview.Top - PX(12);
  lblReportHint.Width := tabReport.ClientWidth - PX(32);
  lblReportPath.Width := tabReport.ClientWidth - PX(32);
end;

{ ---------------------------------------------------------------------------
  Drive list
  --------------------------------------------------------------------------- }
function DriveMatchesFilter(const D: TDriveInfo; AFilter: Integer): Boolean;
begin
  case AFilter of
    0: Result := D.IsSsd;
    1: Result := D.IsFlash or D.IsMemoryCard;
    2: Result := (not D.IsSsd) and (not D.IsFlash) and (not D.IsMemoryCard) and
      (D.MediaType = 'HDD');
  else
    Result := True;
  end;
end;

procedure TMainForm.RefreshDrives;
var
  PrevModel: string;
  All: TArray<TDriveInfo>;
  I, Prev: Integer;
begin
  PrevModel := '';
  if (lbDrives.ItemIndex >= 0) and (lbDrives.ItemIndex <= High(FDrives)) then
    PrevModel := FDrives[lbDrives.ItemIndex].Model;
  All := TStorageDevice.EnumerateDrives;
  SetLength(FDrives, 0);
  for I := 0 to High(All) do
    if DriveMatchesFilter(All[I], FDriveFilter) then
    begin
      SetLength(FDrives, Length(FDrives) + 1);
      FDrives[High(FDrives)] := All[I];
    end;
  lbDrives.Items.BeginUpdate;
  try
    lbDrives.Items.Clear;
    for I := 0 to High(FDrives) do
      lbDrives.Items.Add(FDrives[I].Model);
  finally
    lbDrives.Items.EndUpdate;
  end;
  if Length(FDrives) = 0 then
  begin
    SetSnapshot(nil);
    UpdateAll;
    ApplySelectedDrivePaths;
    case FDriveFilter of
      0: lblModel.Caption := Localize('Нет SSD', 'No SSD');
      1: lblModel.Caption := Localize('Нет Flash-накопителей', 'No flash drives');
      2: lblModel.Caption := Localize('Нет HDD', 'No HDD');
    else
      lblModel.Caption := Localize('Накопители не найдены', 'No drives found');
    end;
    lblMeta.Caption := '';
    sbStatus.SimpleText := lblModel.Caption;
    Exit;
  end;
  Prev := 0;
  if PrevModel <> '' then
    for I := 0 to High(FDrives) do
      if SameText(FDrives[I].Model, PrevModel) then
      begin
        Prev := I;
        Break;
      end;
  lbDrives.ItemIndex := Prev;
  SelectDrive(Prev);
end;

procedure TMainForm.lbDrivesDrawItem(Control: TWinControl; Index: Integer; Rect: TRect;
  State: TOwnerDrawState);
var
  C: TCanvas;
  D: TDriveInfo;
  R: TRect;
  S: string;
  Selected: Boolean;
begin
  if (Index < 0) or (Index > High(FDrives)) then
    Exit;
  C := (Control as TListBox).Canvas;
  D := FDrives[Index];
  Selected := odSelected in State;
  C.Brush.Style := bsSolid;
  if Selected then
  begin
    C.Brush.Color := FPal.DriveSelBg;
    C.FillRect(Rect);
    C.Brush.Color := FPal.DriveSelBar;
    R := Rect;
    R.Right := Rect.Left + PX(4);
    C.FillRect(R);
  end
  else
  begin
    C.Brush.Color := FPal.LeftBg;
    C.FillRect(Rect);
  end;
  C.Brush.Style := bsClear;

  C.Font.Assign(lbDrives.Font);
  C.Font.Style := [fsBold];
  C.Font.Color := FPal.DriveText;
  R := Rect;
  Inc(R.Left, PX(16));
  Inc(R.Top, PX(8));
  R.Bottom := R.Top + PX(22);
  R.Right := Rect.Right - PX(8);
  DrawText(C.Handle, PChar(D.Model), Length(D.Model), R,
    DT_LEFT or DT_SINGLELINE or DT_END_ELLIPSIS or DT_NOPREFIX);

  C.Font.Style := [];
  C.Font.Size := Max(1, Round(9 * FScale));
  C.Font.Color := FPal.DriveMeta;
  S := Trim(D.BusName + '  ·  ' + D.MediaType + '  ·  ' + FormatBytes(D.SizeBytes));
  R := Rect;
  Inc(R.Left, PX(16));
  R.Top := Rect.Top + PX(31);
  R.Bottom := R.Top + PX(18);
  R.Right := Rect.Right - PX(8);
  DrawText(C.Handle, PChar(S), Length(S), R,
    DT_LEFT or DT_SINGLELINE or DT_END_ELLIPSIS or DT_NOPREFIX);
end;

procedure TMainForm.lbDrivesClick(Sender: TObject);
begin
  if FBusy then
  begin
    Exit;
  end;
  SelectDrive(lbDrives.ItemIndex);
end;

procedure TMainForm.btnRefreshClick(Sender: TObject);
begin
  if FBusy then
    Exit;
  RefreshDrives;
end;

function TMainForm.ClipCacheKey(const D: TDriveInfo): string;
begin
  Result := Format('%d|%s|%s|%s|%d',
    [D.Index, D.Model, D.Serial, D.Firmware, D.SizeBytes]);
end;

function CloneDriveSnapshot(ASrc: TDriveSnapshot): TDriveSnapshot;
begin
  Result := TDriveSnapshot.Create(ASrc.Info);
  Result.AtaId := ASrc.AtaId;
  Result.NvmeId := ASrc.NvmeId;
  Result.Smart := ASrc.Smart;
  Result.NvmeHealth := ASrc.NvmeHealth;
  Result.Flash := ASrc.Flash;
  Result.UsbPassport := ASrc.UsbPassport;
  Result.Trim := ASrc.Trim;
  Result.Hmb := ASrc.Hmb;
  Result.CollectedAt := ASrc.CollectedAt;
end;

function TMainForm.FindCachedSnapshot(const AKey: string): TDriveSnapshot;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to High(FSnapCache) do
    if FSnapCache[I].Key = AKey then
      Exit(FSnapCache[I].Snapshot);
end;

procedure TMainForm.CacheSnapshot(ASnap: TDriveSnapshot);
var
  Key: string;
  I: Integer;
begin
  if ASnap = nil then
    Exit;
  Key := FCurrentCacheKey;
  if Key = '' then
    Key := ClipCacheKey(ASnap.Info);
  for I := 0 to High(FSnapCache) do
    if FSnapCache[I].Key = Key then
    begin
      FSnapCache[I].Snapshot.Free;
      FSnapCache[I].Snapshot := CloneDriveSnapshot(ASnap);
      Exit;
    end;
  SetLength(FSnapCache, Length(FSnapCache) + 1);
  FSnapCache[High(FSnapCache)].Key := Key;
  FSnapCache[High(FSnapCache)].Snapshot := CloneDriveSnapshot(ASnap);
end;

procedure TMainForm.UpdateSnapshotCache;
begin
  if FSnapshot <> nil then
    CacheSnapshot(FSnapshot);
end;

procedure TMainForm.ClearSnapshotCache;
var
  I: Integer;
begin
  for I := 0 to High(FSnapCache) do
    FSnapCache[I].Snapshot.Free;
  SetLength(FSnapCache, 0);
end;

procedure TMainForm.SetSnapshot(ANew: TDriveSnapshot);
begin
  FSnapshot.Free;
  FSnapshot := ANew;
  if FSnapshot <> nil then
    CacheSnapshot(FSnapshot);
end;

procedure TMainForm.ApplySelectedDrivePaths;
var
  Root, Folder: string;
begin
  if (edtPath = nil) or (edtHtPath = nil) or (edtQuickPath = nil) then
    Exit;
  Root := '';
  if FSnapshot <> nil then
    Root := VolumeRootForDisk(FSnapshot.Info.Index);
  if Root <> '' then
  begin
    // По умолчанию используем отдельную папку на выбранном томе,
    // чтобы не писать тестовые файлы прямо в корень диска.
    Folder := IncludeTrailingPathDelimiter(Root) + 'temp_test_disk';
    if not DirectoryExists(Folder) then
      if not ForceDirectories(Folder) then
        Folder := '';
    if (Folder = '') and DirectoryExists(Root) then
      Folder := Root;
    edtPath.Text := Folder;
    edtHtPath.Text := Folder;
    edtQuickPath.Text := Folder;
    if (lblHtStatus <> nil) and
      ((lblHtStatus.Caption = 'Нет доступного тома') or
       (lblHtStatus.Caption = 'No accessible volume')) then
      lblHtStatus.Caption := Localize('Готово', 'Ready');
  end
  else
  begin
    // У выбранного диска нет смонтированного тома с буквой — не подменяем путь чужим диском.
    edtPath.Text := '';
    edtHtPath.Text := '';
    edtQuickPath.Text := '';
    if lblHtStatus <> nil then
      lblHtStatus.Caption := Localize('Нет доступного тома', 'No accessible volume');
    if lblQuickStatus <> nil then
      lblQuickStatus.Caption := Localize('Нет доступного тома', 'No accessible volume');
  end;
  UpdateHtFreeSpace;
  UpdateHtDeleteButton;
  UpdateQuickInfo;
end;

procedure TMainForm.SelectDrive(AItemIndex: Integer);
var
  Opt: TCollectOptions;
  D: TDriveInfo;
  Key: string;
  Cached: TDriveSnapshot;
  NewSnap: TDriveSnapshot;
  FromCache: Boolean;
begin
  if (AItemIndex < 0) or (AItemIndex > High(FDrives)) then
    Exit;
  D := FDrives[AItemIndex];
  Key := ClipCacheKey(D);
  Cached := FindCachedSnapshot(Key);
  FromCache := Cached <> nil;
  Screen.Cursor := crHourGlass;
  try
    if FromCache then
    begin
      NewSnap := CloneDriveSnapshot(Cached);
      NewSnap.Info := D;
    end
    else
    begin
      Opt := DefaultCollectOptions;
      Opt.DoFlash := False;
      try
        NewSnap := CollectSnapshot(D, FDb, Opt);
        NewSnap.Info := D;
      except
        on E: Exception do
        begin
          NewSnap := TDriveSnapshot.Create(D);
          NewSnap.Info := D;
        end;
      end;
    end;
    FCurrentCacheKey := Key;
    SetSnapshot(NewSnap);
    UpdateAll;
    ApplySelectedDrivePaths;
    if FromCache then
      sbStatus.SimpleText := Localize('Выбран накопитель: ', 'Selected drive: ') +
        FSnapshot.Info.Model + Localize(' (данные из кэша)', ' (cached data)')
    else
      sbStatus.SimpleText := Localize('Выбран накопитель: ', 'Selected drive: ') +
        FSnapshot.Info.Model;
  finally
    Screen.Cursor := crDefault;
  end;
end;

{ ---------------------------------------------------------------------------
  Snapshot rendering
  --------------------------------------------------------------------------- }
procedure TMainForm.UpdateAll;
begin
  UpdateHeader;
  UpdateOverview;
  UpdateHealth;
  UpdateFlashTab;
  UpdateTools;
  UpdateReportPreview;
end;

procedure TMainForm.UpdateHeader;
var
  Color: TColor;
begin
  if FSnapshot = nil then
  begin
    lblModel.Caption := Localize('Накопитель не выбран', 'No drive selected');
    lblMeta.Caption := '';
    lblBadgeText.Caption := Localize('Нет данных', 'No data');
    lblBadge.Color := RGB(90, 100, 115);
    Exit;
  end;
  lblModel.Caption := FSnapshot.Info.Model;
  lblMeta.Caption := Trim(FSnapshot.Info.BusName + '  ·  ' + FSnapshot.Info.MediaType + '  ·  ' +
    FormatBytes(FSnapshot.Info.SizeBytes) + '  ·  ' + Localize('прошивка ', 'firmware ') + FSnapshot.Info.Firmware +
    IfThen(FSnapshot.Info.Serial <> '', '  ·  S/N ' + FSnapshot.Info.Serial, ''));
  case FSnapshot.OverallHealth of
    hlGood: Color := RGB(34, 170, 100);
    hlWarning: Color := RGB(220, 145, 30);
    hlBad: Color := RGB(215, 65, 65);
  else
    Color := RGB(120, 130, 146);
  end;
  lblBadge.Color := Color;
  lblBadgeText.Caption := FSnapshot.OverallHealthText;
end;

procedure TMainForm.UpdateOverview;
var
  Kv: TKeyValueArray;
  I: Integer;
  Item: TListItem;
begin
  lvOverview.Items.BeginUpdate;
  try
    lvOverview.Items.Clear;
    if FSnapshot <> nil then
    begin
      Kv := BuildOverviewKV(FSnapshot);
      for I := 0 to High(Kv) do
      begin
        Item := lvOverview.Items.Add;
        Item.Caption := Kv[I].Key;
        Item.SubItems.Add(Kv[I].Value);
      end;
    end;
  finally
    lvOverview.Items.EndUpdate;
  end;
  if FSnapshot <> nil then
    mmSummary.Text := BuildSummaryText(FSnapshot)
  else
    mmSummary.Text := '';
  if FSnapshot = nil then
    lblOverviewController.Caption := Localize('Контроллер: нет данных', 'Controller: no data')
  else if (FSnapshot.Flash.Attempted) and (FSnapshot.Flash.ControllerName <> '') then
    lblOverviewController.Caption := Localize('Контроллер: ', 'Controller: ') + FSnapshot.Flash.ControllerName
  else if FSnapshot.Flash.Attempted then
    lblOverviewController.Caption := Localize('Контроллер: не определён', 'Controller: not determined')
  else
    lblOverviewController.Caption := Localize('Контроллер: нет данных', 'Controller: no data');
end;

function TMainForm.HealthInfoTextForItem(Item: TListItem): string;
var
  Id, Idx: Integer;
  Title, Help: string;
begin
  Result := '';
  if (Item = nil) or (FSnapshot = nil) then
    Exit;

  if SameText(Item.Caption, 'NVMe') then
  begin
    if Item.SubItems.Count = 0 then
      Exit;
    Idx := Integer(NativeInt(Item.Data));
    Title := Item.SubItems[0];
    Help := NvmeHealthFieldHelp(Idx);
    if Help <> '' then
      Result := Title + sLineBreak + Help;
    Exit;
  end;

  Id := Integer(NativeInt(Item.Data));
  if (Id > 0) and (Item.SubItems.Count > 0) then
  begin
    Title := Item.SubItems[0];
    Result := Format(Localize('%s (ID %d)', '%s (ID %d)'), [Title, Id]) +
      sLineBreak + AtaAttrHelp(Id);
  end;
end;

procedure TMainForm.ShowHealthInfoForItem(Item: TListItem);
var
  Txt: string;
begin
  Txt := HealthInfoTextForItem(Item);
  if Txt = '' then
    mmHealthInfo.Text := FHealthBaseText
  else
    mmHealthInfo.Text := FHealthBaseText + sLineBreak + sLineBreak + Txt;
  mmHealthInfo.SelStart := 0;
  mmHealthInfo.SelLength := 0;
  mmHealthInfo.Perform(EM_SCROLLCARET, 0, 0);
end;

procedure TMainForm.lvHealthClick(Sender: TObject);
var
  P: TPoint;
  Item: TListItem;
begin
  if lvHealth = nil then
    Exit;
  P := lvHealth.ScreenToClient(Mouse.CursorPos);
  Item := lvHealth.GetItemAt(P.X, P.Y);
  ShowHealthInfoForItem(Item);
end;

procedure TMainForm.UpdateHealth;
var
  Kv: TKeyValueArray;
  I: Integer;
  Item: TListItem;
  L: string;
begin
  FHealthBaseText := '';
  lvHealth.Items.BeginUpdate;
  try
    lvHealth.Items.Clear;
    if FSnapshot = nil then
      Exit;
    if FSnapshot.NvmeHealth.Available then
    begin
      Kv := BuildNvmeHealthKv(FSnapshot.NvmeHealth, FSnapshot.Hmb);
      for I := 0 to High(Kv) do
      begin
        Item := lvHealth.Items.Add;
        Item.Data := Pointer(NativeInt(I));
        Item.Caption := 'NVMe';
        Item.SubItems.Add(Kv[I].Key);
        Item.SubItems.Add(Kv[I].Value);
        Item.SubItems.Add('');
        Item.SubItems.Add('');
      end;
    end
    else if FSnapshot.Smart.Available then
    begin
      for I := 0 to High(FSnapshot.Smart.Attributes) do
      begin
        Item := lvHealth.Items.Add;
        Item.Data := Pointer(NativeInt(FSnapshot.Smart.Attributes[I].Id));
        Item.Caption := IntToStr(FSnapshot.Smart.Attributes[I].Id);
        Item.SubItems.Add(AtaAttrName(FSnapshot.Smart.Attributes[I].Id));
        Item.SubItems.Add(FSnapshot.Smart.Attributes[I].RawDisplay);
        Item.SubItems.Add(Format('%d / %d / %d', [FSnapshot.Smart.Attributes[I].Value,
          FSnapshot.Smart.Attributes[I].Worst, FSnapshot.Smart.Attributes[I].Threshold]));
        Item.SubItems.Add(SmartStatusText(FSnapshot.Smart.Attributes[I].Status,
          FSnapshot.Smart.Attributes[I].StatusText));
      end;
    end
    else
    begin
      Item := lvHealth.Items.Add;
      Item.Caption := '—';
      Item.SubItems.Add(Localize('SMART/Health недоступен', 'SMART/Health unavailable'));
      if FSnapshot.Info.IsNvme and (FSnapshot.NvmeHealth.ErrorMessage <> '') then
        L := FSnapshot.NvmeHealth.ErrorMessage
      else if FSnapshot.Smart.ErrorMessage <> '' then
        L := FSnapshot.Smart.ErrorMessage
      else if IsUserAnAdmin then
        L := Localize('Контроллер не сообщает SMART/Health', 'The controller does not report SMART/Health')
      else
        L := Localize('Запустите программу от имени администратора', 'Run the application as administrator');
      Item.SubItems.Add(L);
      Item.SubItems.Add('');
      Item.SubItems.Add('');
    end;
  finally
    lvHealth.Items.EndUpdate;
  end;

  if FSnapshot = nil then
    mmHealthInfo.Text := ''
  else
  begin
    L := FSnapshot.OverallHealthText + ' — ' + FSnapshot.OverallHealthDetails;
    if (not FSnapshot.NvmeHealth.Available) and (FSnapshot.NvmeHealth.ErrorMessage <> '') then
      L := L + sLineBreak + FSnapshot.NvmeHealth.ErrorMessage;
    if (not FSnapshot.Smart.Available) and (FSnapshot.Smart.ErrorMessage <> '') then
      L := L + sLineBreak + FSnapshot.Smart.ErrorMessage;
    FHealthBaseText := L;
    mmHealthInfo.Text := L;
  end;
end;

procedure TMainForm.UpdateFlashTab;
var
  I: Integer;
  Item: TListItem;
  F: TFlashIdResult;
begin
  lvBanks.Items.BeginUpdate;
  try
    lvBanks.Items.Clear;
    if FSnapshot = nil then
    begin
      lblController.Caption := Localize('Контроллер: не определён', 'Controller: not determined');
      lblController.Hint := lblController.Caption;
      mmFlash.Text := '';
      Exit;
    end;
    F := FSnapshot.Flash;
    if not F.Attempted then
    begin
      lblController.Caption := Localize('Контроллер: не определён', 'Controller: not determined');
      lblController.Hint := lblController.Caption;
      mmFlash.Text := Localize(
        'Flash ID ещё не запрашивался. Нажмите «Читать Flash ID» или «Полная диагностика».',
        'Flash ID has not been requested yet. Click "Read Flash ID" or "Full diagnostics".');
      Exit;
    end;
    if F.ControllerName <> '' then
      lblController.Caption := Localize('Контроллер: ', 'Controller: ') + F.ControllerName
    else
      lblController.Caption := Localize('Контроллер: не определён', 'Controller: not determined');
    lblController.Hint := lblController.Caption;

    if F.Supported then
    begin
      for I := 0 to High(F.Banks) do
      begin
        Item := lvBanks.Items.Add;
        Item.Caption := Format('Bank%.2d', [F.Banks[I].BankNum]);
        Item.SubItems.Add(F.Banks[I].Hex);
        Item.SubItems.Add(F.Banks[I].Description);
      end;
      if Length(F.Banks) = 0 then
        mmFlash.Text := IfThen(F.Message <> '', F.Message,
          Localize('Банки NAND не обнаружены.', 'No NAND banks detected.'))
      else
        mmFlash.Text := IfThen(F.Message <> '', F.Message + sLineBreak, '') +
          Format(Localize('Прочитано банков: %d', 'Banks read: %d'), [Length(F.Banks)]);
    end
    else
    begin
      mmFlash.Text := F.Message;
      if (FSnapshot.Smart.Available) and (FSnapshot.Smart.ControllerHint <> '') then
        mmFlash.Text := mmFlash.Text + sLineBreak +
          Localize('По данным SMART контроллер: ', 'Controller according to SMART: ') +
          FSnapshot.Smart.ControllerHint;
    end;
  finally
    lvBanks.Items.EndUpdate;
  end;
end;

procedure TMainForm.UpdateTools;
var
  S: string;
begin
  if FSnapshot = nil then
  begin
    lblTrimInfo.Text := Localize('Накопитель не выбран', 'No drive selected');
    lblHmbInfo.Text := Localize('Накопитель не выбран', 'No drive selected');
    Exit;
  end;

  // TRIM
  if FSnapshot.Trim.Available then
  begin
    if FSnapshot.Trim.Supported and FSnapshot.Trim.TrimEnabled then
      S := Localize('TRIM: поддерживается и включён', 'TRIM: supported and enabled')
    else if FSnapshot.Trim.Supported then
      S := Localize('TRIM: поддерживается, но выключен', 'TRIM: supported but disabled')
    else
      S := Localize('TRIM: не поддерживается', 'TRIM: not supported');
    if FSnapshot.Trim.DeterministicTrim then
      S := S + sLineBreak + Localize('Детерминированное чтение после TRIM: да',
        'Deterministic read after TRIM: yes');
    if FSnapshot.Trim.Note <> '' then
      S := S + sLineBreak + FSnapshot.Trim.Note;
  end
  else
    S := Localize('TRIM: нет данных', 'TRIM: no data') + sLineBreak + FSnapshot.Trim.Note;
  lblTrimInfo.Text := S;

  // HMB
  if FSnapshot.Hmb.Available then
  begin
    S := Localize('Поддерживается: ', 'Supported: ') +
      IfThen(FSnapshot.Hmb.Supported, Localize('да', 'yes'), Localize('нет', 'no')) + sLineBreak +
      Format(Localize('Preferred: %d КБ · Minimum: %d КБ', 'Preferred: %d KB · Minimum: %d KB'),
        [FSnapshot.Hmb.PreferredKB, FSnapshot.Hmb.MinimumKB]) +
      sLineBreak + Localize('Включён: ', 'Enabled: ') +
      IfThen(FSnapshot.Hmb.Enabled, Localize('да', 'yes'), Localize('нет / неизвестно', 'no / unknown'));
    if FSnapshot.Hmb.Note <> '' then
      S := S + sLineBreak + FSnapshot.Hmb.Note;
  end
  else
    S := Localize('HMB: нет данных', 'HMB: no data') +
      IfThen(FSnapshot.Hmb.Note <> '', ' — ' + FSnapshot.Hmb.Note, '');
  lblHmbInfo.Text := S;

  // Secure erase availability hint
  if FSnapshot.Info.IsNvme then
  begin
    if IsUserAnAdmin then
      lblEraseInfo.Caption := Localize('Только для NVMe.', 'NVMe only.')
    else
      lblEraseInfo.Caption := Localize('Только для NVMe. Требуются права администратора.',
        'NVMe only. Administrator rights are required.');
  end
  else
    lblEraseInfo.Caption := Localize('Недоступно: накопитель не NVMe (',
      'Unavailable: the drive is not NVMe (') + FSnapshot.Info.BusName + ').';
end;

procedure TMainForm.UpdateReportPreview;
begin
  if FSnapshot <> nil then
    mmReportPreview.Text := BuildSummaryText(FSnapshot)
  else
    mmReportPreview.Text := '';
end;

function TMainForm.CurrentForceController: string;
begin
  case cbController.ItemIndex of
    1: Result := 'smi';
    2: Result := 'phison';
    3: Result := 'maxio';
    4: Result := 'realtek';
    5: Result := 'marvell';
    6: Result := 'innogrit';
    7: Result := 'tenafe';
    8: Result := 'yeestor';
    9: Result := 'sandforce';
  else
    Result := '';
  end;
end;

function TMainForm.CurrentDriveIndex: Integer;
begin
  if (lbDrives.ItemIndex >= 0) and (lbDrives.ItemIndex <= High(FDrives)) then
    Result := FDrives[lbDrives.ItemIndex].Index
  else
    Result := -1;
end;

procedure TMainForm.SetBusy(ABusy: Boolean);
begin
  FBusy := ABusy;
  btnRefresh.Enabled := not ABusy;
  btnFullScan.Enabled := not ABusy;
  if ABusy then
    btnFullScan.Color := FPal.AccentDisabled
  else
    btnFullScan.Color := FPal.Accent;
  btnHealthRefresh.Enabled := not ABusy;
  btnFlash.Enabled := not ABusy;
  btnTrim.Enabled := not ABusy;
  btnHmb.Enabled := not ABusy;
  lbDrives.Enabled := not ABusy;
  cbController.Enabled := not ABusy;
  Screen.Cursor := crHourGlass;
  if not ABusy then
    Screen.Cursor := crDefault;
end;

function TMainForm.CollectFull(AUpdateUI: Boolean): Boolean;
var
  Info: TDriveInfo;
  NewSnap: TDriveSnapshot;
begin
  Result := False;
  if FSnapshot = nil then
    Exit;
  Info := FSnapshot.Info;
  SetBusy(True);
  sbStatus.SimpleText := Localize('Полная диагностика: SMART, TRIM, HMB, Flash ID...',
    'Full diagnostics: SMART, TRIM, HMB, Flash ID...');
  Application.ProcessMessages;
  try
    try
      NewSnap := CollectSnapshot(Info, FDb, DefaultCollectOptions);
      SetSnapshot(NewSnap);
      Result := True;
    except
      on E: Exception do
      begin
        sbStatus.SimpleText := Localize('Ошибка диагностики: ', 'Diagnostics error: ') + E.Message;
        MessageDlg(Localize('Ошибка диагностики: ', 'Diagnostics error: ') + E.Message, mtError, [mbOK], 0);
      end;
    end;
    if AUpdateUI then
    begin
      UpdateAll;
      if Result then
        sbStatus.SimpleText := Localize('Полная диагностика завершена: ', 'Full diagnostics completed: ') +
          FSnapshot.Info.Model;
    end;
  finally
    SetBusy(False);
  end;
end;

{ ---------------------------------------------------------------------------
  Handlers
  --------------------------------------------------------------------------- }
procedure TMainForm.btnFullScanClick(Sender: TObject);
begin
  if not FBusy then
    CollectFull(True);
end;

procedure TMainForm.btnFullScanMouseEnter(Sender: TObject);
begin
  if btnFullScan.Enabled then
    btnFullScan.Color := FPal.AccentHover;
end;

procedure TMainForm.btnFullScanMouseLeave(Sender: TObject);
begin
  if btnFullScan.Enabled then
    btnFullScan.Color := FPal.Accent;
end;

procedure TMainForm.lvOverviewKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key = Ord('C')) and (ssCtrl in Shift) then
  begin
    CopyOverviewRow(True);
    Key := 0;
  end;
end;

procedure TMainForm.lvOverviewMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  Item: TListItem;
begin
  LVColumnMouseDown(Sender, Button, Shift, X, Y);
  if Button = mbRight then
  begin
    Item := lvOverview.GetItemAt(X, Y);
    if Item <> nil then
    begin
      Item.Selected := True;
      Item.Focused := True;
    end;
  end;
end;

procedure TMainForm.miOverviewMenuPopup(Sender: TObject);
begin
  miOverviewCopyRow.Enabled := lvOverview.Selected <> nil;
  miOverviewCopyValue.Enabled := lvOverview.Selected <> nil;
  miOverviewCopyAll.Enabled := lvOverview.Items.Count > 0;
end;

procedure TMainForm.miOverviewCopyRowClick(Sender: TObject);
begin
  CopyOverviewRow(True);
end;

procedure TMainForm.miOverviewCopyValueClick(Sender: TObject);
begin
  CopyOverviewRow(False);
end;

procedure TMainForm.miOverviewCopyAllClick(Sender: TObject);
begin
  CopyListAll(lvOverview);
end;

procedure TMainForm.CopyOverviewRow(AIncludeParam: Boolean);
var
  Item: TListItem;
  S: string;
begin
  Item := lvOverview.Selected;
  if Item = nil then
    Item := lvOverview.ItemFocused;
  if Item = nil then
    Exit;
  S := '';
  if Item.SubItems.Count > 0 then
    S := Item.SubItems[0];
  if AIncludeParam then
    S := Item.Caption + ': ' + S;
  if S <> '' then
  begin
    Clipboard.AsText := S;
    sbStatus.SimpleText := Localize('Скопировано: ', 'Copied: ') + S;
  end;
end;

procedure TMainForm.CopyListRow(AList: TListView; AIncludeParam: Boolean);
var
  Item: TListItem;
  S: string;
  I: Integer;
begin
  if AList = nil then
    Exit;
  Item := AList.Selected;
  if Item = nil then
    Item := AList.ItemFocused;
  if Item = nil then
    Exit;
  S := '';
  if AIncludeParam then
  begin
    if Item.SubItems.Count <= 1 then
    begin
      S := Item.Caption;
      if Item.SubItems.Count = 1 then
        S := S + ': ' + Item.SubItems[0];
    end
    else
    begin
      S := Item.Caption;
      for I := 0 to Item.SubItems.Count - 1 do
        if Item.SubItems[I] <> '' then
          S := S + ' | ' + Item.SubItems[I];
    end;
  end
  else if Item.SubItems.Count > 0 then
    S := Item.SubItems[0]
  else
    S := Item.Caption;
  if S <> '' then
  begin
    Clipboard.AsText := S;
    sbStatus.SimpleText := Localize('Скопировано: ', 'Copied: ') + S;
  end;
end;

procedure TMainForm.CopyListAll(AList: TListView);
var
  I, J: Integer;
  Item: TListItem;
  S, Row: string;
begin
  if AList = nil then
    Exit;
  S := '';
  for I := 0 to AList.Items.Count - 1 do
  begin
    Item := AList.Items[I];
    if Item.SubItems.Count <= 1 then
    begin
      Row := Item.Caption;
      if Item.SubItems.Count = 1 then
        Row := Row + ': ' + Item.SubItems[0];
    end
    else
    begin
      Row := Item.Caption;
      for J := 0 to Item.SubItems.Count - 1 do
        if Item.SubItems[J] <> '' then
          Row := Row + ' | ' + Item.SubItems[J];
    end;
    if S <> '' then
      S := S + sLineBreak;
    S := S + Row;
  end;
  if S <> '' then
  begin
    Clipboard.AsText := S;
    sbStatus.SimpleText := Format(Localize('Скопировано строк: %d', 'Copied rows: %d'), [AList.Items.Count]);
  end;
end;

procedure TMainForm.lvTableKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key = Ord('C')) and (ssCtrl in Shift) then
  begin
    CopyListRow(Sender as TListView, True);
    Key := 0;
  end;
end;

procedure TMainForm.lvTableMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  Item: TListItem;
begin
  LVColumnMouseDown(Sender, Button, Shift, X, Y);
  if Button = mbRight then
  begin
    FContextList := Sender as TListView;
    Item := FContextList.GetItemAt(X, Y);
    if Item <> nil then
    begin
      Item.Selected := True;
      Item.Focused := True;
    end;
  end;
end;

procedure TMainForm.miTableMenuPopup(Sender: TObject);
begin
  miTableCopyRow.Enabled := (FContextList <> nil) and (FContextList.Selected <> nil);
  miTableCopyAll.Enabled := (FContextList <> nil) and (FContextList.Items.Count > 0);
end;

procedure TMainForm.miTableCopyRowClick(Sender: TObject);
begin
  CopyListRow(FContextList, True);
end;

procedure TMainForm.miTableCopyAllClick(Sender: TObject);
begin
  CopyListAll(FContextList);
end;

procedure TMainForm.MemoContextPopup(Sender: TObject; MousePos: TPoint;
  var Handled: Boolean);
begin
  FContextMemo := Sender as TMemo;
end;

procedure TMainForm.MemoKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
var
  M: TMemo;
begin
  if (Key = Ord('C')) and (ssCtrl in Shift) then
  begin
    M := Sender as TMemo;
    if (M.SelLength = 0) and (M.Text <> '') then
    begin
      Clipboard.AsText := M.Text;
      sbStatus.SimpleText := Localize('Скопирован весь текст', 'Copied all text');
      Key := 0;
    end;
  end;
end;

procedure TMainForm.miMemoCopyClick(Sender: TObject);
begin
  if FContextMemo = nil then
    Exit;
  if FContextMemo.SelLength > 0 then
  begin
    Clipboard.AsText := FContextMemo.SelText;
    sbStatus.SimpleText := Localize('Скопировано выделенное', 'Copied selection');
  end
  else if FContextMemo.Text <> '' then
  begin
    Clipboard.AsText := FContextMemo.Text;
    sbStatus.SimpleText := Localize('Скопирован весь текст', 'Copied all text');
  end;
end;

procedure TMainForm.miMemoCopyAllClick(Sender: TObject);
begin
  if (FContextMemo <> nil) and (FContextMemo.Text <> '') then
  begin
    Clipboard.AsText := FContextMemo.Text;
    sbStatus.SimpleText := Localize('Скопирован весь текст', 'Copied all text');
  end;
end;

procedure TMainForm.InitCopyMenus;

  procedure SetupMemo(AMemo: TMemo);
  begin
    if AMemo = nil then
      Exit;
    AMemo.PopupMenu := FMemoMenu;
    AMemo.OnContextPopup := MemoContextPopup;
    AMemo.OnKeyDown := MemoKeyDown;
  end;

  procedure SetupTable(AList: TListView);
  begin
    if AList = nil then
      Exit;
    AList.PopupMenu := FTableMenu;
    AList.OnKeyDown := lvTableKeyDown;
    AList.OnMouseDown := lvTableMouseDown;
    AList.OnMouseMove := LVColumnMouseMove;
    AList.OnMouseUp := LVColumnMouseUp;
    AList.OnMouseLeave := LVColumnMouseLeave;
  end;

begin
  FTableMenu := TPopupMenu.Create(Self);
  miTableCopyRow := TMenuItem.Create(FTableMenu);
  miTableCopyRow.Caption := Localize('Копировать строку', 'Copy row');
  miTableCopyRow.OnClick := miTableCopyRowClick;
  FTableMenu.Items.Add(miTableCopyRow);
  miTableCopyAll := TMenuItem.Create(FTableMenu);
  miTableCopyAll.Caption := Localize('Копировать всё', 'Copy all');
  miTableCopyAll.OnClick := miTableCopyAllClick;
  FTableMenu.Items.Add(miTableCopyAll);
  FTableMenu.OnPopup := miTableMenuPopup;
  SetupTable(lvHealth);
  SetupTable(lvBanks);

  FMemoMenu := TPopupMenu.Create(Self);
  miMemoCopy := TMenuItem.Create(FMemoMenu);
  miMemoCopy.Caption := Localize('Копировать', 'Copy');
  miMemoCopy.OnClick := miMemoCopyClick;
  FMemoMenu.Items.Add(miMemoCopy);
  miMemoCopyAll := TMenuItem.Create(FMemoMenu);
  miMemoCopyAll.Caption := Localize('Копировать всё', 'Copy all');
  miMemoCopyAll.OnClick := miMemoCopyAllClick;
  FMemoMenu.Items.Add(miMemoCopyAll);
  SetupMemo(mmSummary);
  SetupMemo(mmHealthInfo);
  SetupMemo(mmFlash);
  SetupMemo(lblTrimInfo);
  SetupMemo(lblHmbInfo);
  SetupMemo(mmBenchRes);
  SetupMemo(mmReportPreview);
end;

procedure TMainForm.btnHealthRefreshClick(Sender: TObject);
var
  D: TDriveInfo;
  Dev: TStorageDevice;
  NewSnap: TDriveSnapshot;
begin
  if FSnapshot = nil then
    Exit;
  D := FDrives[lbDrives.ItemIndex];
  Dev := TStorageDevice.Create(D);
  try
    NewSnap := TDriveSnapshot.Create(FSnapshot.Info);
    try
      if D.IsNvme then
      begin
        NewSnap.NvmeId := Dev.ReadNvmeIdentify;
        NewSnap.NvmeHealth := Dev.ReadNvmeHealth;
        NewSnap.Hmb := FSnapshot.Hmb;
      end
      else
      begin
        NewSnap.AtaId := Dev.ReadAtaIdentify;
        NewSnap.Smart := Dev.ReadAtaSmart;
      end;
      NewSnap.Trim := FSnapshot.Trim;
      NewSnap.Flash := FSnapshot.Flash;
      NewSnap.UsbPassport := FSnapshot.UsbPassport;
      NewSnap.CollectedAt := FSnapshot.CollectedAt;
      SetSnapshot(NewSnap);
      UpdateHeader;
      UpdateHealth;
      UpdateOverview;
      UpdateReportPreview;
      sbStatus.SimpleText := Localize('SMART обновлён', 'SMART refreshed');
    except
      on E: Exception do
      begin
        NewSnap.Free;
        MessageDlg(Localize('Ошибка обновления SMART: ', 'SMART refresh error: ') + E.Message,
          mtError, [mbOK], 0);
      end;
    end;
  finally
    Dev.Free;
  end;
end;

procedure TMainForm.lblForceArrowClick(Sender: TObject);
begin
  if (cbController <> nil) and cbController.Enabled then
  begin
    cbController.SetFocus;
    cbController.DroppedDown := True;
  end;
end;

procedure TMainForm.btnFlashClick(Sender: TObject);
var
  D: TDriveInfo;
  Dev: TStorageDevice;
  Reader: TFlashIdReader;
  Res: TFlashIdResult;
  F: string;

  procedure ApplyFlashResult;
  begin
    FSnapshot.Flash := Res;
    UpdateSnapshotCache;
    UpdateFlashTab;
    UpdateOverview;
    UpdateReportPreview;
  end;

begin
  if FSnapshot = nil then
    Exit;
  D := FDrives[lbDrives.ItemIndex];
  Dev := TStorageDevice.Create(D);
  try
    SetBusy(True);
    sbStatus.SimpleText := Localize('Чтение Flash ID...', 'Reading Flash ID...');
    Application.ProcessMessages;
    try
      F := CurrentForceController;
      Reader := TFlashIdReader.Create(FDb);
      try
        // Обычное чтение всегда read-only. Разблокировка S17 выполняется
        // только после двух явных подтверждений пользователя.
        Res := Reader.Read(Dev, F, False);
        if Res.NeedsUnlock then
        begin
          if MessageBox(Handle, PChar(Localize(
            'Внимание! Обнаружен контроллер Phison PS3117 (S17) в заблокированном состоянии.' + sLineBreak + sLineBreak +
            'Для чтения Flash ID потребуется разблокировка: будут отправлены служебные команды ATA/VUC ' +
            '(engineering mode 0x92, C4/E0/C5/C6), изменяющие состояние контроллера.' + sLineBreak + sLineBreak +
            'Кратко об опасностях:' + sLineBreak +
            '• контроллер временно переходит в сервисный (разблокированный) режим;' + sLineBreak +
            '• прерывание питания/связи или ошибка handshake могут оставить его' + sLineBreak +
            '  в промежуточном состоянии до перезагрузки;' + sLineBreak +
            '• возможны сбои или потеря данных, особенно на системном диске;' + sLineBreak +
            '• сервисные команды не документированы и не гарантируются производителем.' + sLineBreak + sLineBreak +
            'Продолжить подготовку к разблокировке?',
            'Warning! Phison PS3117 (S17) controller detected in a locked state.' + sLineBreak + sLineBreak +
            'Reading Flash ID requires unlocking: service ATA/VUC commands will be sent ' +
            '(engineering mode 0x92, C4/E0/C5/C6) that change the controller state.' + sLineBreak + sLineBreak +
            'Hazards in brief:' + sLineBreak +
            '• the controller temporarily enters a service (unlocked) mode;' + sLineBreak +
            '• a power/link loss or a handshake error may leave it' + sLineBreak +
            '  in an intermediate state until reboot;' + sLineBreak +
            '• failures or data loss are possible, especially on the system drive;' + sLineBreak +
            '• service commands are undocumented and not guaranteed by the vendor.' + sLineBreak + sLineBreak +
            'Continue preparing to unlock?')),
            PChar(Localize('Разблокировка Phison S17', 'Phison S17 unlock')),
            MB_ICONWARNING or MB_YESNO or MB_DEFBUTTON2) <> IDYES then
          begin
            ApplyFlashResult;
            sbStatus.SimpleText := Localize('Разблокировка S17 отменена пользователем',
              'S17 unlock cancelled by user');
            Exit;
          end;

          if MessageBox(Handle, PChar(Localize(
            'Подтвердите разблокировку Phison S17 ещё раз.' + sLineBreak + sLineBreak +
            'Во время разблокировки не отключайте питание и не запускайте операции с накопителем.' + sLineBreak +
            'Разблокировка меняет состояние контроллера; при сбое или ошибке handshake диск может' + sLineBreak +
            'потребовать перезагрузки/переподключения, а данные на диске могут пострадать.' + sLineBreak +
            'Убедитесь, что важные данные сохранены, и лучше используйте несистемный диск.' + sLineBreak + sLineBreak +
            'Выполнить разблокировку S17 и прочитать Flash ID?',
            'Confirm the Phison S17 unlock once more.' + sLineBreak + sLineBreak +
            'Do not disconnect power or start operations on the drive during unlocking.' + sLineBreak +
            'Unlocking changes the controller state; after a failure or handshake error the drive may' + sLineBreak +
            'need a reboot/reconnect, and data on the drive may be damaged.' + sLineBreak +
            'Make sure important data is backed up and preferably use a non-system drive.' + sLineBreak + sLineBreak +
            'Unlock S17 and read Flash ID?')),
            PChar(Localize('Подтверждение разблокировки Phison S17', 'Confirm Phison S17 unlock')),
            MB_ICONWARNING or MB_YESNO or MB_DEFBUTTON2) <> IDYES then
          begin
            ApplyFlashResult;
            sbStatus.SimpleText := Localize('Разблокировка S17 отменена пользователем',
              'S17 unlock cancelled by user');
            Exit;
          end;

          // Пользователь подтвердил оба предупреждения — запускаем S17 unlock.
          Res := Reader.Read(Dev, F, True);
        end;
      finally
        Reader.Free;
      end;
      ApplyFlashResult;
      if Res.Supported then
        sbStatus.SimpleText := Format(Localize('Flash ID: контроллер %s, банков: %d',
          'Flash ID: controller %s, banks: %d'), [Res.ControllerName, Length(Res.Banks)])
      else
        sbStatus.SimpleText := Localize('Flash ID не прочитан: ', 'Flash ID not read: ') + Res.Message;
    except
      on E: Exception do
        MessageDlg(Localize('Ошибка чтения Flash ID: ', 'Flash ID read error: ') + E.Message,
          mtError, [mbOK], 0);
    end;
  finally
    SetBusy(False);
  end;
end;

procedure TMainForm.btnTrimClick(Sender: TObject);
var
  D: TDriveInfo;
  Dev: TStorageDevice;
begin
  if FSnapshot = nil then
    Exit;
  D := FDrives[lbDrives.ItemIndex];
  Dev := TStorageDevice.Create(D);
  try
    FSnapshot.Trim := Dev.ReadTrimInfo;
    UpdateSnapshotCache;
    UpdateTools;
    UpdateOverview;
    UpdateReportPreview;
    sbStatus.SimpleText := Localize('Информация о TRIM обновлена', 'TRIM information updated');
  finally
    Dev.Free;
  end;
end;

procedure TMainForm.btnHmbClick(Sender: TObject);
var
  D: TDriveInfo;
  Dev: TStorageDevice;
begin
  if FSnapshot = nil then
    Exit;
  D := FDrives[lbDrives.ItemIndex];
  Dev := TStorageDevice.Create(D);
  try
    FSnapshot.Hmb := Dev.ReadNvmeHmb;
    UpdateSnapshotCache;
    UpdateTools;
    UpdateOverview;
    UpdateReportPreview;
    sbStatus.SimpleText := Localize('Информация о HMB обновлена', 'HMB information updated');
  finally
    Dev.Free;
  end;
end;

procedure TMainForm.btnPathClick(Sender: TObject);
var
  Dlg: TFileOpenDialog;
begin
  Dlg := TFileOpenDialog.Create(Self);
  try
    Dlg.Options := [fdoPickFolders, fdoPathMustExist, fdoForceFileSystem];
    Dlg.Title := Localize('Выберите папку для временного файла бенчмарка',
      'Select a folder for the benchmark temporary file');
    if Dlg.Execute then
      edtPath.Text := Dlg.FileName;
  finally
    Dlg.Free;
  end;
end;

procedure TMainForm.btnBenchStartClick(Sender: TObject);
var
  Cfg: TBenchConfig;
  Res: TBenchResult;
  BlockSize, Queue, Secs, SizeMB, N: Integer;
  BasePath: string;
  BaseFolder: string;
begin
  if FSnapshot = nil then
    Exit;
  if not TryStrToInt(Trim(edtBlock.Text), BlockSize) then
  begin
    MessageDlg(Localize('Некорректный размер блока.', 'Invalid block size.'),
      mtWarning, [mbOK], 0);
    Exit;
  end;
  if not TryStrToInt(Trim(edtQueue.Text), Queue) then
  begin
    MessageDlg(Localize('Некорректная глубина очереди.', 'Invalid queue depth.'),
      mtWarning, [mbOK], 0);
    Exit;
  end;
  if not TryStrToInt(Trim(edtSeconds.Text), Secs) then
  begin
    MessageDlg(Localize('Некорректная длительность теста.', 'Invalid test duration.'),
      mtWarning, [mbOK], 0);
    Exit;
  end;
  if not TryStrToInt(Trim(edtSize.Text), SizeMB) then
  begin
    MessageDlg(Localize('Некорректный размер области теста.', 'Invalid test area size.'),
      mtWarning, [mbOK], 0);
    Exit;
  end;
  N := CurrentDriveIndex;
  if N < 0 then
    Exit;

  Cfg := Default(TBenchConfig);
  Cfg.DriveIndex := N;
  if rbBenchFile.Checked then
    Cfg.Mode := bmFileReadWrite
  else
    Cfg.Mode := bmRawRead;
  Cfg.BlockSize := BlockSize;
  Cfg.QueueDepth := Queue;
  Cfg.Seconds := Secs;
  Cfg.FileSizeMB := SizeMB;
  BaseFolder := Trim(edtPath.Text);
  if BaseFolder = '' then
  begin
    MessageDlg(Localize('Укажите папку для тестового файла на выбранном накопителе.',
      'Specify a folder for the test file on the selected drive.'),
      mtWarning, [mbOK], 0);
    Exit;
  end;
  BasePath := IncludeTrailingPathDelimiter(BaseFolder) + 'ssdchecker_bench.tmp';
  Cfg.FilePath := BasePath;

  FBenchCancel := False;
  btnBenchStart.Enabled := False;
  btnBenchCancel.Enabled := True;
  btnRefresh.Enabled := False;
  btnFullScan.Enabled := False;
  lbDrives.Enabled := False;
  pbBench.Position := 0;
  mmBenchRes.Text := '';
  lblBenchStatus.Caption := Localize('Выполняется...', 'Running...');
  sbStatus.SimpleText := Localize('Бенчмарк выполняется...', 'Benchmark running...');

  try
    Res := RunBenchmark(Cfg,
      procedure(const DoneOps: UInt64; const ElapsedSec: Double)
      begin
        if Cfg.Seconds > 0 then
          pbBench.Position := Min(100, Round(ElapsedSec / Cfg.Seconds * 100));
        lblBenchStatus.Caption := Format(Localize('%.0f оп/с · %.1f с', '%.0f ops/s · %.1f s'),
          [DoneOps / Max(ElapsedSec, 0.001), ElapsedSec]);
      end,
      function: Boolean
      begin
        Result := FBenchCancel;
      end,
      procedure
      begin
        Application.ProcessMessages;
      end);
  finally
    btnBenchStart.Enabled := True;
    btnBenchCancel.Enabled := False;
    btnRefresh.Enabled := True;
    btnFullScan.Enabled := True;
    lbDrives.Enabled := True;
  end;

  if not Res.Ok then
  begin
    lblBenchStatus.Caption := Localize('Ошибка', 'Error');
    mmBenchRes.Text := Localize('Ошибка: ', 'Error: ') + Res.ErrorMessage;
    sbStatus.SimpleText := Localize('Бенчмарк: ', 'Benchmark: ') + Res.ErrorMessage;
    Exit;
  end;
  pbBench.Position := 100;
  lblBenchStatus.Caption := Format('%.0f IOPS · %.1f ' +
    Localize('МБ/с', 'MB/s'), [Res.Iops, Res.MBps]) +
    IfThen(Res.Cancelled, Localize(' (отменено)', ' (cancelled)'), '');
  mmBenchRes.Text :=
    Format(Localize('Операций: %d, передано: %s, время: %.2f с',
      'Operations: %d, transferred: %s, time: %.2f s'),
      [Res.Operations, FormatBytes(Res.BytesTransferred), Res.Seconds]) + sLineBreak +
    Format(Localize('IOPS: %.0f, скорость: %.1f МБ/с', 'IOPS: %.0f, speed: %.1f MB/s'),
      [Res.Iops, Res.MBps]) + sLineBreak +
    Format(Localize('Задержка: avg %.3f мс, min %.3f мс, max %.3f мс',
      'Latency: avg %.3f ms, min %.3f ms, max %.3f ms'),
      [Res.AvgLatencyMs, Res.MinLatencyMs, Res.MaxLatencyMs]);
  mmBenchRes.Text := StringReplace(mmBenchRes.Text, sLineBreak, '   ', [rfReplaceAll]);
  sbStatus.SimpleText := Localize('Бенчмарк завершён', 'Benchmark completed');
end;

procedure TMainForm.btnBenchCancelClick(Sender: TObject);
begin
  FBenchCancel := True;
end;

procedure TMainForm.AddHtTrackedFile(const APath: string);
var
  I: Integer;
begin
  if APath = '' then
    Exit;
  for I := 0 to High(FHtTrackedFiles) do
    if SameText(FHtTrackedFiles[I], APath) then
      Exit;
  SetLength(FHtTrackedFiles, Length(FHtTrackedFiles) + 1);
  FHtTrackedFiles[High(FHtTrackedFiles)] := APath;
end;

procedure TMainForm.UpdateHtDeleteButton;
begin
  if btnHtDelete = nil then
    Exit;
  if FHtRunning then
    btnHtDelete.Enabled := False
  else
    btnHtDelete.Enabled := (Length(FHtTrackedFiles) > 0) or
      (Length(H2TestFindFiles(Trim(edtHtPath.Text))) > 0);
end;

procedure TMainForm.UpdateHtFreeSpace;
var
  FreeBytes: UInt64;
  Err: string;
begin
  if (lblHtFree = nil) or (edtHtPath = nil) then
    Exit;
  if H2TestGetFreeBytes(Trim(edtHtPath.Text), FreeBytes, Err) then
  begin
    lblHtFree.Caption := Localize('Свободно: ', 'Free: ') + FormatBytes(Int64(FreeBytes));
    lblHtFree.Hint := '';
  end
  else
  begin
    lblHtFree.Caption := Localize('Свободно: —', 'Free: —');
    lblHtFree.Hint := Err;
  end;
end;

procedure TMainForm.ResetHtFullResult;
begin
  if FHtRunning then
    Exit;
  SetLength(FHtSamples, 0);
  FHtTotalBytes := 0;
  FHtZoomL := 0;
  FHtZoomR := 1;
  FHtPanning := False;
  if pbHt <> nil then
    pbHt.Position := 0;
  if lblHtStatus <> nil then
    lblHtStatus.Caption := Localize('Готово', 'Ready');
  if mmHtRes <> nil then
    mmHtRes.Text := '';
  UpdateHtSpeedStatsLabel;
  if pbHtGraph <> nil then
    pbHtGraph.Invalidate;
  if FHtFullGraph <> nil then
    FHtFullGraph.Invalidate;
end;

procedure TMainForm.edtHtPathChange(Sender: TObject);
begin
  // При смене папки или накопителя старый график полного теста неактуален.
  if not FHtRunning then
    ResetHtFullResult;
  UpdateHtFreeSpace;
  UpdateHtDeleteButton;
end;

procedure TMainForm.btnHtPathClick(Sender: TObject);
var
  Dlg: TFileOpenDialog;
begin
  Dlg := TFileOpenDialog.Create(Self);
  try
    Dlg.Options := [fdoPickFolders, fdoPathMustExist, fdoForceFileSystem];
    Dlg.Title := Localize('Выберите папку для линейного теста записи (h2testw-режим)',
      'Select a folder for the linear write test (h2testw-like mode)');
    if Dlg.Execute then
    begin
      edtHtPath.Text := Dlg.FileName;
      UpdateHtFreeSpace;
      UpdateHtDeleteButton;
    end;
  finally
    Dlg.Free;
  end;
end;

function BlendColor(C1, C2: TColor; Pct: Integer): TColor;
var
  R1, G1, B1, R2, G2, B2: Integer;
begin
  if Pct < 0 then Pct := 0;
  if Pct > 100 then Pct := 100;
  R1 := GetRValue(C1); G1 := GetGValue(C1); B1 := GetBValue(C1);
  R2 := GetRValue(C2); G2 := GetGValue(C2); B2 := GetBValue(C2);
  Result := RGB(
    (R1 * Pct + R2 * (100 - Pct)) div 100,
    (G1 * Pct + G2 * (100 - Pct)) div 100,
    (B1 * Pct + B2 * (100 - Pct)) div 100);
end;

procedure TMainForm.UpdateHtModeColors;
var
  ActiveBg, ActiveBorder, ActiveText, IdleBg, IdleBorder, IdleText: TColor;
begin
  if pnlHtMode = nil then
    Exit;
  pnlHtMode.Color := FPal.MainBg;

  // Мягкая подложка активной вкладки + акцентная рамка/полоса.
  ActiveBg := BlendColor(FPal.Accent, FPal.MainBg, 26);
  ActiveBorder := FPal.Accent;
  ActiveText := FPal.Text;
  IdleBg := BlendColor(FPal.SegBg, FPal.MainBg, 72);
  IdleBorder := BlendColor(FPal.SegBg, FPal.MainBg, 45);
  IdleText := FPal.SegText;

  if segHtFull <> nil then
  begin
    segHtFull.SetColors(ActiveBg, ActiveBorder, ActiveText, IdleBg, IdleBorder, IdleText);
    segHtFull.Active := FHtMode = htmFull;
  end;
  if segHtQuick <> nil then
  begin
    segHtQuick.SetColors(ActiveBg, ActiveBorder, ActiveText, IdleBg, IdleBorder, IdleText);
    segHtQuick.Active := FHtMode = htmQuick;
  end;
  pnlHtMode.BringToFront;
end;

procedure TMainForm.segHtModeClick(Sender: TObject);
var
  NewMode: THtTestMode;
begin
  if TComponent(Sender).Tag = 1 then
    NewMode := htmQuick
  else
    NewMode := htmFull;
  if NewMode = FHtMode then
    Exit;
  FHtMode := NewMode;
  gbHTest.Visible := FHtMode = htmFull;
  gbHQuick.Visible := FHtMode = htmQuick;
  UpdateHtModeColors;
  if FHtMode = htmQuick then
  begin
    UpdateQuickInfo;
    pbQuickMap.Invalidate;
  end
  else
  begin
    UpdateHtFreeSpace;
    pbHtGraph.Invalidate;
  end;
end;

procedure TMainForm.UpdateQuickInfo;
var
  Err, Txt: string;
  FreeBytes, PlanBytes: UInt64;
  BlockSize: Cardinal;
begin
  if (lblQuickInfo = nil) or (edtQuickPath = nil) then
    Exit;
  if H2TestGetFreeBytes(Trim(edtQuickPath.Text), FreeBytes, Err) then
  begin
    PlanBytes := QuickCheckPlanBytes(FreeBytes, 0);
    BlockSize := QuickCheckBlockSize(PlanBytes);
    if PlanBytes >= UInt64(QCHECK_CELL_COUNT) * BlockSize then
      Txt := Format(Localize(
        'Свободно: %s · будет проверено: %s · %d участков по %d КБ · временные файлы удаляются автоматически',
        'Free: %s · to check: %s · %d samples of %d KB · temporary files deleted automatically'),
        [FormatBytes(Int64(FreeBytes)), FormatBytes(Int64(PlanBytes)),
         QCHECK_CELL_COUNT, BlockSize div 1024])
    else
      Txt := Localize('Свободно: ', 'Free: ') + FormatBytes(Int64(FreeBytes)) +
        Localize(' · недостаточно места для быстрой проверки',
          ' · not enough space for the quick check');
    lblQuickInfo.Caption := Txt;
    lblQuickInfo.Hint := Txt;
  end
  else
  begin
    lblQuickInfo.Caption := Localize('Свободно: —', 'Free: —');
    lblQuickInfo.Hint := Err;
  end;
end;

procedure TMainForm.edtQuickPathChange(Sender: TObject);
begin
  // При смене папки или накопителя старая карта и результат больше не актуальны.
  if not FQuickRunning then
    ResetQuickResult;
  UpdateQuickInfo;
end;

procedure TMainForm.btnQuickPathClick(Sender: TObject);
var
  Dlg: TFileOpenDialog;
begin
  Dlg := TFileOpenDialog.Create(Self);
  try
    Dlg.Options := [fdoPickFolders, fdoPathMustExist, fdoForceFileSystem];
    Dlg.Title := Localize('Выберите папку для быстрой проверки (аналог ValiDrive)',
      'Select a folder for the quick check (ValiDrive-like)');
    if Dlg.Execute then
    begin
      edtQuickPath.Text := Dlg.FileName;
      UpdateQuickInfo;
    end;
  finally
    Dlg.Free;
  end;
end;

procedure TMainForm.QuickMapPaint(Sender: TObject);
var
  PB: TPaintBox;
  C: TCanvas;
  W, H, Pad, LegendH, GridL, GridT, GridR, GridB: Integer;
  CellW, CellH, UsedW, UsedH, X0, Y0, Col, Row, Idx, X, Y: Integer;
  Sw, LegendTop, LegendX, LegendY: Integer;
  St: TQuickCellStatus;
  Txt: string;
  I: Integer;

  function StatusColor(AStatus: TQuickCellStatus): TColor;
  begin
    case AStatus of
      qcsValidated: Result := RGB(46, 160, 90);
      qcsReadError: Result := RGB(0, 120, 215);
      qcsWriteError: Result := RGB(230, 180, 40);
      qcsNoStorage: Result := RGB(215, 60, 50);
    else
      Result := FPal.SegBg;
    end;
  end;

  function StatusText(AStatus: TQuickCellStatus): string;
  begin
    case AStatus of
      qcsValidated: Result := Localize('Проверено', 'Validated');
      qcsReadError: Result := Localize('Ошибка чтения', 'Read error');
      qcsWriteError: Result := Localize('Ошибка записи', 'Write error');
      qcsNoStorage: Result := Localize('Нет хранения', 'No storage');
    else
      Result := Localize('Ожидание', 'Pending');
    end;
  end;

const
  LegendOrder: array[0..4] of TQuickCellStatus =
    (qcsValidated, qcsReadError, qcsWriteError, qcsNoStorage, qcsPending);

begin
  PB := Sender as TPaintBox;
  C := PB.Canvas;
  W := PB.ClientWidth;
  H := PB.ClientHeight;
  C.Brush.Style := bsSolid;
  C.Brush.Color := FPal.MainBg;
  C.FillRect(Rect(0, 0, W, H));
  C.Pen.Style := psSolid;
  C.Pen.Width := 1;
  C.Pen.Color := FPal.SectionTitle;
  C.Brush.Style := bsClear;
  C.Rectangle(0, 0, W, H);

  Pad := Max(1, Round(8 * FScale));
  LegendH := Max(14, Round(22 * FScale));
  GridL := Pad;
  GridT := Pad;
  GridR := W - Pad;
  GridB := H - Pad - LegendH;
  if (GridR <= GridL + 4) or (GridB <= GridT + 4) then
    Exit;

  CellW := Max(2, (GridR - GridL) div QCHECK_COLS);
  CellH := Max(2, (GridB - GridT) div QCHECK_ROWS);
  UsedW := CellW * QCHECK_COLS;
  UsedH := CellH * QCHECK_ROWS;
  X0 := GridL + (GridR - GridL - UsedW) div 2;
  Y0 := GridT + (GridB - GridT - UsedH) div 2;

  for Row := 0 to QCHECK_ROWS - 1 do
    for Col := 0 to QCHECK_COLS - 1 do
    begin
      Idx := Row * QCHECK_COLS + Col;
      if Idx < Length(FQuickCells) then
        St := FQuickCells[Idx]
      else
        St := qcsPending;
      X := X0 + Col * CellW;
      Y := Y0 + Row * CellH;
      C.Brush.Style := bsSolid;
      C.Brush.Color := StatusColor(St);
      C.FillRect(Rect(X, Y, X + Max(1, CellW - 1), Y + Max(1, CellH - 1)));
    end;

  // Условные обозначения под картой.
  C.Font.Name := 'Segoe UI';
  C.Font.Style := [];
  C.Font.Size := Max(1, Round(8 * FScale));
  C.Font.Color := FPal.Hint;
  C.Brush.Style := bsClear;
  Sw := Max(6, Round(10 * FScale));
  LegendTop := GridB + Max(1, Round(4 * FScale));
  LegendX := GridL;
  for I := 0 to High(LegendOrder) do
  begin
    Txt := StatusText(LegendOrder[I]);
    C.Brush.Style := bsSolid;
    C.Brush.Color := StatusColor(LegendOrder[I]);
    LegendY := LegendTop + Max(0, (C.TextHeight('Ag') - Sw) div 2);
    C.FillRect(Rect(LegendX, LegendY, LegendX + Sw, LegendY + Sw));
    C.Brush.Style := bsClear;
    C.Font.Color := FPal.Hint;
    C.TextOut(LegendX + Sw + Max(2, Round(4 * FScale)), LegendTop, Txt);
    Inc(LegendX, Sw + Max(2, Round(4 * FScale)) + C.TextWidth(Txt) + Max(6, Round(12 * FScale)));
  end;
end;

procedure TMainForm.UpdateQuickFromWorker;
var
  Worker: THtQuickWorker;
  Cells: TArray<TQuickCellStatus>;
  Phase: TQuickCheckPhase;
  Done, Pct: Integer;
begin
  if (FQuickWorker = nil) or not (FQuickWorker is THtQuickWorker) then
    Exit;
  Worker := THtQuickWorker(FQuickWorker);
  if Worker.TakeProgress(Cells, Phase, Done) then
  begin
    FQuickCells := Cells;
    FQuickPhase := Phase;
    FQuickDone := Done;
    if Phase = qcpWrite then
    begin
      Pct := Min(50, (Done * 50) div QCHECK_CELL_COUNT);
      lblQuickStatus.Caption := Format(Localize('Запись: %d из %d',
        'Writing: %d of %d'), [Min(Done, QCHECK_CELL_COUNT), QCHECK_CELL_COUNT]);
    end
    else if Phase = qcpRead then
    begin
      Pct := 50 + Min(50, (Done * 50) div QCHECK_CELL_COUNT);
      lblQuickStatus.Caption := Format(Localize('Чтение: %d из %d',
        'Reading: %d of %d'), [Min(Done, QCHECK_CELL_COUNT), QCHECK_CELL_COUNT]);
    end
    else
    begin
      Pct := 100;
      lblQuickStatus.Caption := Localize('Удаление файлов…', 'Deleting files…');
    end;
    pbQuick.Position := Pct;
    if pbQuickMap <> nil then
      pbQuickMap.Invalidate;
  end;
end;

procedure TMainForm.QuickTimerTick(Sender: TObject);
begin
  if FQuickWorker = nil then
  begin
    FQuickTimer.Enabled := False;
    Exit;
  end;
  UpdateQuickFromWorker;
  if FQuickWorker.Finished then
    FinishQuickTest;
end;

procedure TMainForm.ResetQuickResult;
var
  I: Integer;
begin
  if FQuickRunning then
    Exit;
  FQuickResult := Default(TQuickCheckResult);
  SetLength(FQuickCells, QCHECK_CELL_COUNT);
  for I := 0 to QCHECK_CELL_COUNT - 1 do
    FQuickCells[I] := qcsPending;
  FQuickPhase := qcpWrite;
  FQuickDone := 0;
  if pbQuick <> nil then
    pbQuick.Position := 0;
  if pbQuickMap <> nil then
    pbQuickMap.Invalidate;
  ShowQuickResultText;
end;

procedure TMainForm.ShowQuickResultText;
var
  Txt, DelNote: string;
begin
  if mmQuickRes = nil then
    Exit;
  if Length(FQuickResult.Cells) = 0 then
  begin
    mmQuickRes.Text := Localize(
      'Быстрая проверка (аналог ValiDrive) записывает случайные данные в 576 равномерно распределённых участков в пределах свободного места, проверяет их чтение и автоматически удаляет созданные файлы. Существующие данные не затрагиваются.',
      'The quick check (ValiDrive-like) writes random data to 576 evenly spaced samples within free space, verifies them by reading back and automatically deletes the created files. Existing data is not touched.');
    if (lblQuickStatus <> nil) and (not FQuickRunning) then
      lblQuickStatus.Caption := Localize('Готово', 'Ready');
    Exit;
  end;

  if FQuickResult.DeleteError <> '' then
    DelNote := Localize('Не удалось удалить временные файлы: ',
      'Failed to delete temporary files: ') + FQuickResult.DeleteError
  else
    DelNote := Format(Localize('Временные файлы удалены автоматически: %d.',
      'Temporary files deleted automatically: %d.'), [FQuickResult.FilesDeleted]);

  if FQuickResult.Cancelled then
  begin
    lblQuickStatus.Caption := Localize('Отменено', 'Cancelled');
    Txt := Format(Localize('Проверка отменена. Подтверждено участков: %d из %d.',
      'Quick check cancelled. Validated samples: %d of %d.'),
      [FQuickResult.ValidatedCount, QCHECK_CELL_COUNT]) + sLineBreak + DelNote;
  end
  else if FQuickResult.ErrorMessage <> '' then
  begin
    lblQuickStatus.Caption := Localize('Ошибка', 'Error');
    Txt := Localize('Ошибка: ', 'Error: ') + FQuickResult.ErrorMessage +
      sLineBreak + DelNote;
  end
  else if FQuickResult.ValidatedCount = QCHECK_CELL_COUNT then
  begin
    lblQuickStatus.Caption := Localize('Проверка пройдена', 'Check passed');
    Txt := Format(Localize(
      'OK: проверено %d из %d участков по %d КБ. Хранение подтверждено во всех проверенных местах. Время: %.1f с.',
      'OK: validated %d of %d samples of %d KB. Storage confirmed at every tested location. Time: %.1f s.'),
      [FQuickResult.ValidatedCount, QCHECK_CELL_COUNT,
       FQuickResult.BlockSize div 1024, FQuickResult.ElapsedSec]) +
      sLineBreak + DelNote;
  end
  else
  begin
    lblQuickStatus.Caption := Localize('Есть проблемы', 'Problems found');
    Txt := Format(Localize(
      'Внимание: подтверждено %d из %d участков; ошибок чтения: %d, ошибок записи: %d, без хранения: %d. Время: %.1f с.',
      'Warning: validated %d of %d samples; read errors: %d, write errors: %d, no storage: %d. Time: %.1f s.'),
      [FQuickResult.ValidatedCount, QCHECK_CELL_COUNT, FQuickResult.ReadErrorCount,
       FQuickResult.WriteErrorCount, FQuickResult.NoStorageCount, FQuickResult.ElapsedSec]) +
      sLineBreak + DelNote;
  end;
  mmQuickRes.Text := Txt;
end;

procedure TMainForm.FinishQuickTest;
var
  Worker: THtQuickWorker;
  I: Integer;
begin
  if FQuickWorker = nil then
    Exit;
  FQuickTimer.Enabled := False;
  Worker := THtQuickWorker(FQuickWorker);
  UpdateQuickFromWorker;
  Worker.WaitFor;
  FQuickResult := Worker.TestResult;
  FQuickWorker := nil;
  Worker.Free;

  FQuickRunning := False;
  pbQuick.Position := 100;
  btnQuickStart.Enabled := True;
  btnQuickCancel.Enabled := False;
  btnQuickPath.Enabled := True;
  edtQuickPath.Enabled := True;
  btnHtStart.Enabled := True;
  btnHtPath.Enabled := True;
  edtHtPath.Enabled := True;
  edtHtLimit.Enabled := True;
  chkHtAutoDelete.Enabled := True;
  btnBenchStart.Enabled := True;
  btnRefresh.Enabled := True;
  btnFullScan.Enabled := True;
  lbDrives.Enabled := True;
  UpdateHtDeleteButton;

  if Length(FQuickResult.Cells) = QCHECK_CELL_COUNT then
    FQuickCells := FQuickResult.Cells
  else
  begin
    SetLength(FQuickCells, QCHECK_CELL_COUNT);
    for I := 0 to QCHECK_CELL_COUNT - 1 do
      FQuickCells[I] := qcsPending;
  end;
  pbQuickMap.Invalidate;
  ShowQuickResultText;
  UpdateQuickInfo;
end;

procedure TMainForm.btnQuickStartClick(Sender: TObject);
var
  Folder, Err, Msg: string;
  FreeBytes, PlanBytes: UInt64;
  BlockSize: Cardinal;
  I: Integer;
begin
  if FQuickRunning or FHtRunning then
    Exit;
  Folder := Trim(edtQuickPath.Text);
  if Folder = '' then
  begin
    MessageDlg(Localize('Укажите папку для быстрой проверки на выбранном накопителе.',
      'Specify a folder for the quick check on the selected drive.'),
      mtWarning, [mbOK], 0);
    Exit;
  end;
  if not H2TestGetFreeBytes(Folder, FreeBytes, Err) then
  begin
    MessageDlg(Localize('Быстрая проверка: ', 'Quick check: ') + Err, mtWarning, [mbOK], 0);
    Exit;
  end;
  PlanBytes := QuickCheckPlanBytes(FreeBytes, 0);
  BlockSize := QuickCheckBlockSize(PlanBytes);
  if (PlanBytes < UInt64(QCHECK_CELL_COUNT) * BlockSize) or
    (BlockSize < QCHECK_MIN_BLOCK_SIZE) then
  begin
    MessageDlg(Localize('Недостаточно свободного места для быстрой проверки.',
      'Not enough free space for the quick check.'), mtWarning, [mbOK], 0);
    Exit;
  end;

  Msg := Format(Localize(
    'Быстрая проверка (аналог ValiDrive) проверит %d равномерно распределённых участков по %d КБ в пределах свободного места (%s).' + sLineBreak +
    'Папка: %s' + sLineBreak + sLineBreak +
    'Временные файлы будут созданы и автоматически удалены после проверки. Существующие данные не затрагиваются.' + sLineBreak +
    'Антивирусы, Защитник Windows, индексация и другие фоновые программы могут влиять на результаты.' + sLineBreak + sLineBreak +
    'Продолжить?',
    'The quick check (ValiDrive-like) will test %d evenly spaced samples of %d KB across free space (%s).' + sLineBreak +
    'Folder: %s' + sLineBreak + sLineBreak +
    'Temporary files will be created and automatically deleted after the check. Existing data is not touched.' + sLineBreak +
    'Antivirus, Windows Defender, indexing and other background programs can affect the results.' + sLineBreak + sLineBreak +
    'Continue?'),
    [QCHECK_CELL_COUNT, BlockSize div 1024, FormatBytes(Int64(PlanBytes)), Folder]);
  if MessageBox(Handle, PChar(Msg),
    PChar(Localize('Быстрая проверка', 'Quick check')),
    MB_YESNO or MB_ICONWARNING or MB_DEFBUTTON2) <> IDYES then
    Exit;

  FQuickResult := Default(TQuickCheckResult);
  SetLength(FQuickCells, QCHECK_CELL_COUNT);
  for I := 0 to QCHECK_CELL_COUNT - 1 do
    FQuickCells[I] := qcsPending;
  FQuickPhase := qcpWrite;
  FQuickDone := 0;
  FQuickRunning := True;
  pbQuick.Position := 0;
  pbQuickMap.Invalidate;
  mmQuickRes.Text := '';
  lblQuickStatus.Caption := Localize('Подготовка…', 'Preparing…');

  btnQuickStart.Enabled := False;
  btnQuickCancel.Enabled := True;
  btnQuickPath.Enabled := False;
  edtQuickPath.Enabled := False;
  btnHtStart.Enabled := False;
  btnHtPath.Enabled := False;
  edtHtPath.Enabled := False;
  edtHtLimit.Enabled := False;
  chkHtAutoDelete.Enabled := False;
  btnHtDelete.Enabled := False;
  btnBenchStart.Enabled := False;
  btnRefresh.Enabled := False;
  btnFullScan.Enabled := False;
  lbDrives.Enabled := False;

  FQuickWorker := THtQuickWorker.Create(Folder, 0);
  THtQuickWorker(FQuickWorker).Start;
  FQuickTimer.Enabled := True;
end;

procedure TMainForm.btnQuickCancelClick(Sender: TObject);
begin
  if (FQuickWorker <> nil) and (FQuickWorker is THtQuickWorker) then
    THtQuickWorker(FQuickWorker).RequestCancel;
  lblQuickStatus.Caption := Localize('Отмена…', 'Cancelling…');
end;

procedure TMainForm.UpdateHtPrecisionItems;
var
  Idx, I: Integer;
begin
  if cbHtPrecision = nil then
    Exit;
  FHtUpdatingPrec := True;
  try
    cbHtPrecision.Items.BeginUpdate;
    try
      cbHtPrecision.Items.Clear;
      if FHtPrecMode = hpmTime then
      begin
        Idx := EnsureRange(FHtPrecTimeIdx, 0, High(HT_TIME_PREC_S));
        for I := 0 to High(HT_TIME_PREC_S) do
          cbHtPrecision.Items.Add(Localize(HT_TIME_LABEL_RU[I], HT_TIME_LABEL_EN[I]));
      end
      else
      begin
        Idx := EnsureRange(FHtPrecSizeIdx, 0, High(HT_SIZE_PREC_MB));
        for I := 0 to High(HT_SIZE_PREC_MB) do
          cbHtPrecision.Items.Add(Localize(HT_SIZE_LABEL_RU[I], HT_SIZE_LABEL_EN[I]));
      end;
    finally
      cbHtPrecision.Items.EndUpdate;
    end;
    cbHtPrecision.ItemIndex := Idx;
  finally
    FHtUpdatingPrec := False;
  end;
end;

procedure TMainForm.UpdateHtGraphPrecision;
begin
  if pbHtGraph <> nil then
    pbHtGraph.Invalidate;
  if FHtFullGraph <> nil then
    FHtFullGraph.Invalidate;
end;

function TMainForm.CalcHtSpeedStats(APhase: TH2TestPhase;
  out AAvg, AMin, AMax: Double): Boolean;
var
  I: Integer;
  LastDone: UInt64;
  LastElapsed: Double;
begin
  Result := False;
  AAvg := 0;
  AMin := 0;
  AMax := 0;
  LastDone := 0;
  LastElapsed := 0;
  for I := 0 to High(FHtSamples) do
    if FHtSamples[I].Phase = APhase then
    begin
      if not Result then
      begin
        AMin := FHtSamples[I].SpeedMBps;
        AMax := FHtSamples[I].SpeedMBps;
        Result := True;
      end
      else
      begin
        if FHtSamples[I].SpeedMBps < AMin then
          AMin := FHtSamples[I].SpeedMBps;
        if FHtSamples[I].SpeedMBps > AMax then
          AMax := FHtSamples[I].SpeedMBps;
      end;
      LastDone := FHtSamples[I].DoneBytes;
      LastElapsed := FHtSamples[I].ElapsedSec;
    end;
  if Result and (LastDone > 0) and (LastElapsed > 0) then
    AAvg := (LastDone / 1e6) / LastElapsed;
end;

procedure TMainForm.UpdateHtSpeedStatsLabel;
var
  Avg, MinV, MaxV: Double;
  PartWrite, PartRead: string;

  function Part(APhase: TH2TestPhase; const ATitle: string): string;
  begin
    if CalcHtSpeedStats(APhase, Avg, MinV, MaxV) then
      Result := Format(Localize('%s: ср %.1f · мин %.1f · макс %.1f МБ/с',
        '%s: avg %.1f · min %.1f · max %.1f MB/s'), [ATitle, Avg, MinV, MaxV])
    else
      Result := ATitle + ': —';
  end;

begin
  if (lblHtSpeedStats = nil) and (FHtFullStats = nil) then
    Exit;
  PartWrite := Part(htpWrite, Localize('Запись', 'Write'));
  PartRead := Part(htpVerify, Localize('Чтение', 'Read'));
  if lblHtSpeedStats <> nil then
  begin
    lblHtSpeedStats.Caption := PartWrite + sLineBreak + PartRead;
    lblHtSpeedStats.Hint := PartWrite + '    ' + PartRead;
  end;
  if FHtFullStats <> nil then
    FHtFullStats.Caption := PartWrite + '    ' + PartRead;
end;

procedure TMainForm.rbHtPrecClick(Sender: TObject);
var
  NewMode: THtPrecisionMode;
begin
  if rbHtPrecSize.Checked then
    NewMode := hpmBytes
  else
    NewMode := hpmTime;
  if NewMode <> FHtPrecMode then
  begin
    FHtPrecMode := NewMode;
    UpdateHtPrecisionItems;
  end;
  UpdateHtGraphPrecision;
end;

procedure TMainForm.cbHtPrecisionChange(Sender: TObject);
begin
  if FHtUpdatingPrec or (cbHtPrecision = nil) or (cbHtPrecision.ItemIndex < 0) then
    Exit;
  if FHtPrecMode = hpmTime then
    FHtPrecTimeIdx := cbHtPrecision.ItemIndex
  else
    FHtPrecSizeIdx := cbHtPrecision.ItemIndex;
  UpdateHtGraphPrecision;
end;

procedure TMainForm.AddHtSample(const ASample: TH2TestSample);
var
  N: Integer;
begin
  N := Length(FHtSamples);
  SetLength(FHtSamples, N + 1);
  FHtSamples[N] := ASample;
end;

procedure TMainForm.UpdateHtFromWorker;
var
  Worker: TH2TestWorker;
  Phase: TH2TestPhase;
  DoneBytes, TotalBytes: UInt64;
  ElapsedSec, SpeedMBps: Double;
  Samples: TArray<TH2TestSample>;
  I, Pct: Integer;
  HasProgress: Boolean;
begin
  if (FHtWorker = nil) or not (FHtWorker is TH2TestWorker) then
    Exit;
  Worker := TH2TestWorker(FHtWorker);
  HasProgress := Worker.TakeProgress(Phase, DoneBytes, TotalBytes, ElapsedSec,
    SpeedMBps, Samples);
  if TotalBytes > 0 then
    FHtTotalBytes := TotalBytes;
  for I := 0 to High(Samples) do
    AddHtSample(Samples[I]);
  if HasProgress then
  begin
    if TotalBytes > 0 then
      Pct := Min(100, Round(DoneBytes / TotalBytes * 100))
    else
      Pct := 0;
    if Phase = htpWrite then
    begin
      pbHt.Position := Min(50, Pct div 2);
      lblHtStatus.Caption := Format(Localize('Запись: %.1f МБ/с · %d%%', 'Write: %.1f MB/s · %d%%'),
        [SpeedMBps, Pct]);
    end
    else
    begin
      pbHt.Position := 50 + Min(50, Pct div 2);
      lblHtStatus.Caption := Format(Localize('Проверка: %.1f МБ/с · %d%%', 'Verify: %.1f MB/s · %d%%'),
        [SpeedMBps, Pct]);
    end;
  end;
  if Length(Samples) > 0 then
  begin
    pbHtGraph.Invalidate;
    if FHtFullGraph <> nil then
      FHtFullGraph.Invalidate;
    UpdateHtSpeedStatsLabel;
  end;
end;

procedure TMainForm.HtTimerTick(Sender: TObject);
begin
  if FHtWorker = nil then
  begin
    FHtTimer.Enabled := False;
    Exit;
  end;
  UpdateHtFromWorker;
  if FHtWorker.Finished then
    FinishHtTest;
end;

procedure TMainForm.FinishHtTest;
var
  Worker: TH2TestWorker;
  Res: TH2TestResult;
  I, Deleted: Integer;
  DelErr, FilesNote, BaseText: string;
  AutoDeleteActive, HaveW, HaveR: Boolean;
  MinW, MaxW, MinR, MaxR, TmpAvg: Double;
begin
  if FHtWorker = nil then
    Exit;
  FHtTimer.Enabled := False;
  Worker := TH2TestWorker(FHtWorker);
  UpdateHtFromWorker;
  Worker.WaitFor;
  Res := Worker.TestResult;
  FHtWorker := nil;
  Worker.Free;

  FHtRunning := False;
  btnHtStart.Enabled := True;
  btnHtCancel.Enabled := False;
  btnBenchStart.Enabled := True;
  btnHtPath.Enabled := True;
  edtHtPath.Enabled := True;
  edtHtLimit.Enabled := True;
  chkHtAutoDelete.Enabled := True;
  btnRefresh.Enabled := True;
  btnFullScan.Enabled := True;
  lbDrives.Enabled := True;
  btnQuickStart.Enabled := True;
  btnQuickPath.Enabled := True;
  edtQuickPath.Enabled := True;

  // Автоудаление касается только файлов, созданных текущим запуском.
  AutoDeleteActive := FHtAutoDeleteRun and (Length(Res.Files) > 0);
  Deleted := 0;
  DelErr := '';
  FilesNote := '';
  if AutoDeleteActive then
  begin
    H2TestDeleteFiles(Res.Files, Deleted, DelErr);
    if DelErr = '' then
      FilesNote := Format(Localize('Файлы удалены автоматически: %d.',
        'Files deleted automatically: %d.'), [Deleted])
    else
      FilesNote := Localize('Не удалось удалить файлы автоматически: ',
        'Failed to delete files automatically: ') + DelErr;
  end;

  for I := 0 to High(Res.Files) do
    if FileExists(Res.Files[I]) then
      AddHtTrackedFile(Res.Files[I]);
  UpdateHtDeleteButton;
  UpdateHtFreeSpace;
  UpdateHtSpeedStatsLabel;
  pbHtGraph.Invalidate;
  if FHtFullGraph <> nil then
    FHtFullGraph.Invalidate;

  if Res.Cancelled then
  begin
    lblHtStatus.Caption := Localize('Отменено', 'Cancelled');
    if AutoDeleteActive then
      mmHtRes.Text := Format(Localize('Тест отменён. Создано файлов: %d. %s',
        'Test cancelled. Files created: %d. %s'), [Length(Res.Files), FilesNote])
    else
      mmHtRes.Text := Format(Localize(
        'Тест отменён. Создано файлов: %d; они оставлены — удалить кнопкой «Удалить тестовые файлы».',
        'Test cancelled. Files created: %d; they are kept — delete them with "Delete test files".'),
        [Length(Res.Files)]);
    sbStatus.SimpleText := Localize('Линейный тест отменён', 'Linear test cancelled');
    Exit;
  end;
  if not Res.Ok then
  begin
    lblHtStatus.Caption := Localize('Ошибка', 'Error');
    if Res.ErrorCount > 0 then
    begin
      BaseText := Format(Localize('Ошибок данных: %d. Первая: %s.', 'Data errors: %d. First: %s.'),
        [Res.ErrorCount, Res.FirstError]);
      if AutoDeleteActive then
        mmHtRes.Text := BaseText + ' ' + FilesNote
      else
        mmHtRes.Text := BaseText + ' ' + Localize('Файлы оставлены.', 'Files kept.');
    end
    else
    begin
      BaseText := Localize('Ошибка: ', 'Error: ') + Res.ErrorMessage + '.';
      if AutoDeleteActive then
        mmHtRes.Text := BaseText + ' ' + FilesNote
      else
        mmHtRes.Text := BaseText + ' ' + Localize('Файлы оставлены.', 'Files kept.');
    end;
    sbStatus.SimpleText := Localize('Линейный тест: ошибка', 'Linear test: error');
    Exit;
  end;

  pbHt.Position := 100;
  lblHtStatus.Caption := Format(Localize('Запись %.1f · Чтение %.1f МБ/с',
    'Write %.1f · Read %.1f MB/s'),
    [Res.WriteSpeedMBps, Res.ReadSpeedMBps]);
  HaveW := CalcHtSpeedStats(htpWrite, TmpAvg, MinW, MaxW);
  HaveR := CalcHtSpeedStats(htpVerify, TmpAvg, MinR, MaxR);
  if not HaveW then
  begin
    MinW := Res.WriteSpeedMBps;
    MaxW := Res.WriteSpeedMBps;
  end;
  if not HaveR then
  begin
    MinR := Res.ReadSpeedMBps;
    MaxR := Res.ReadSpeedMBps;
  end;
  BaseText := Format(Localize(
    'OK: проверено %s; запись %.1f МБ/с (мин %.1f, макс %.1f), чтение %.1f МБ/с (мин %.1f, макс %.1f); файлов: %d.',
    'OK: verified %s; write %.1f MB/s (min %.1f, max %.1f), read %.1f MB/s (min %.1f, max %.1f); files: %d.'),
    [FormatBytes(Int64(Res.VerifiedBytes)), Res.WriteSpeedMBps, MinW, MaxW,
     Res.ReadSpeedMBps, MinR, MaxR, Length(Res.Files)]);
  if AutoDeleteActive then
    mmHtRes.Text := BaseText + ' ' + FilesNote
  else
    mmHtRes.Text := BaseText + ' ' +
      Localize('Файлы оставлены — удалить кнопкой.', 'Files kept — delete with the button.');
  sbStatus.SimpleText := Localize('Линейный тест завершён успешно', 'Linear test completed successfully');
end;

procedure TMainForm.DrawHtGraph(ACanvas: TCanvas; AWidth, AHeight: Integer;
  AScale: Double; AViewL, AViewR: Double);
var
  C: TCanvas;
  PlotL, PlotR, PlotT, PlotB, PlotW, PlotH: Integer;
  I, X, Y: Integer;
  BadgeX, BadgeY, BadgeW, BadgeH: Integer;
  MaxSpeed, Val, ViewL, ViewR, ViewSpan, Frac, PrecValue: Double;
  WriteColor, ReadColor, GridColor, AxisColor: TColor;
  Txt: string;
  R: TRect;
  HasVisibleSample: Boolean;
  WriteSeries, ReadSeries: TArray<TH2TestSample>;

  function SpeedToY(ASpeed: Double): Integer;
  begin
    if MaxSpeed <= 0 then
      MaxSpeed := 1;
    if ASpeed < 0 then
      ASpeed := 0;
    if ASpeed > MaxSpeed then
      ASpeed := MaxSpeed;
    Result := PlotB - Round(ASpeed / MaxSpeed * PlotH);
  end;

  procedure DrawSeries(const ASeries: TArray<TH2TestSample>; AColor: TColor);
  var
    K, PX1, PY1, PX2, PY2: Integer;
    HasPoint: Boolean;
  begin
    C.Pen.Color := AColor;
    C.Pen.Width := Max(1, Round(1.5 * AScale));
    C.Pen.Style := psSolid;
    HasPoint := False;
    for K := 0 to High(ASeries) do
    begin
      if (ASeries[K].Fraction < ViewL) or (ASeries[K].Fraction > ViewR) then
        Continue;
      PX2 := PlotL + Round((Max(ViewL, Min(ViewR, ASeries[K].Fraction)) - ViewL) /
        ViewSpan * PlotW);
      PY2 := SpeedToY(ASeries[K].SpeedMBps);
      if not HasPoint then
      begin
        PX1 := PX2;
        PY1 := PY2;
        HasPoint := True;
      end
      else
      begin
        C.MoveTo(PX1, PY1);
        C.LineTo(PX2, PY2);
        PX1 := PX2;
        PY1 := PY2;
      end;
    end;
    if HasPoint then
    begin
      // Небольшая точка в конце серии, чтобы одиночный замер был виден.
      C.Brush.Color := AColor;
      C.Brush.Style := bsSolid;
      C.Ellipse(PX1 - Round(2 * AScale), PY1 - Round(2 * AScale),
        PX1 + Round(2 * AScale), PY1 + Round(2 * AScale));
      C.Brush.Style := bsClear;
    end;
  end;

begin
  ViewL := AViewL;
  ViewR := AViewR;
  if ViewR <= ViewL + 0.000001 then
  begin
    ViewL := 0;
    ViewR := 1;
  end;
  if ViewL < 0 then
    ViewL := 0;
  if ViewR > 1 then
    ViewR := 1;
  if ViewR <= ViewL then
  begin
    ViewL := 0;
    ViewR := 1;
  end;
  ViewSpan := ViewR - ViewL;

  C := ACanvas;
  R := Rect(0, 0, AWidth, AHeight);
  C.Brush.Style := bsSolid;
  C.Brush.Color := FPal.MainBg;
  C.FillRect(R);
  C.Pen.Style := psSolid;
  C.Pen.Width := 1;
  C.Pen.Color := FPal.SectionTitle;
  C.Brush.Style := bsClear;
  C.Rectangle(R);

  PlotL := Round(56 * AScale);
  PlotR := AWidth - Round(14 * AScale);
  PlotT := Round(22 * AScale);
  PlotB := AHeight - Round(22 * AScale);
  PlotW := Max(1, PlotR - PlotL);
  PlotH := Max(1, PlotB - PlotT);

  WriteColor := FPal.Accent;
  if FThemeLight then
    ReadColor := RGB(0, 145, 100)
  else
    ReadColor := RGB(90, 220, 160);
  GridColor := FPal.SegBg;
  AxisColor := FPal.SectionTitle;

  // Пересчёт подробных замеров под выбранную точность графика.
  if FHtPrecMode = hpmTime then
    PrecValue := HT_TIME_PREC_S[EnsureRange(FHtPrecTimeIdx, 0, High(HT_TIME_PREC_S))]
  else
    PrecValue := HT_SIZE_PREC_MB[EnsureRange(FHtPrecSizeIdx, 0, High(HT_SIZE_PREC_MB))] *
      1024 * 1024;
  WriteSeries := BuildHtGraphSeries(FHtSamples, htpWrite, FHtPrecMode, PrecValue,
    FHtTotalBytes, ViewL, ViewR, Max(PlotW * 2, 2000));
  ReadSeries := BuildHtGraphSeries(FHtSamples, htpVerify, FHtPrecMode, PrecValue,
    FHtTotalBytes, ViewL, ViewR, Max(PlotW * 2, 2000));

  MaxSpeed := 0;
  HasVisibleSample := False;
  for I := 0 to High(WriteSeries) do
    if (WriteSeries[I].Fraction >= ViewL) and (WriteSeries[I].Fraction <= ViewR) then
    begin
      HasVisibleSample := True;
      if WriteSeries[I].SpeedMBps > MaxSpeed then
        MaxSpeed := WriteSeries[I].SpeedMBps;
    end;
  for I := 0 to High(ReadSeries) do
    if (ReadSeries[I].Fraction >= ViewL) and (ReadSeries[I].Fraction <= ViewR) then
    begin
      HasVisibleSample := True;
      if ReadSeries[I].SpeedMBps > MaxSpeed then
        MaxSpeed := ReadSeries[I].SpeedMBps;
    end;
  if MaxSpeed < 1 then
    MaxSpeed := 1;
  MaxSpeed := MaxSpeed * 1.15;

  C.Font.Name := 'Segoe UI';
  C.Font.Style := [];
  C.Font.Size := Max(1, Round(8 * AScale));
  C.Font.Color := FPal.Hint;

  // Горизонтальная сетка и подписи скорости.
  for I := 0 to 4 do
  begin
    Val := MaxSpeed * (4 - I) / 4;
    Y := PlotT + Round(PlotH * I / 4);
    C.Pen.Color := GridColor;
    C.Pen.Width := 1;
    C.MoveTo(PlotL, Y);
    C.LineTo(PlotR, Y);
    if Val >= 10 then
      Txt := Format('%.0f', [Val])
    else
      Txt := Format('%.1f', [Val]);
    C.Font.Color := FPal.Hint;
    C.TextOut(PlotL - Round(8 * AScale) - C.TextWidth(Txt),
      Y - C.TextHeight(Txt) div 2, Txt);
  end;

  // Вертикальная сетка и подписи процента пройденной области.
  for I := 0 to 4 do
  begin
    X := PlotL + Round(PlotW * I / 4);
    C.Pen.Color := GridColor;
    C.Pen.Width := 1;
    C.MoveTo(X, PlotT);
    C.LineTo(X, PlotB);
    Frac := ViewL + ViewSpan * I / 4;
    if ViewSpan >= 0.999 then
    begin
      if I = 0 then
        Txt := '0%'
      else if I = 4 then
        Txt := '100%'
      else
        Txt := IntToStr(I * 25) + '%';
    end
    else if ViewSpan * 100 < 20 then
      Txt := Format('%.1f%%', [Frac * 100])
    else
      Txt := Format('%.0f%%', [Frac * 100]);
    C.Font.Color := FPal.Hint;
    C.TextOut(X - C.TextWidth(Txt) div 2, PlotB + Round(4 * AScale), Txt);
  end;

  // Оси.
  C.Pen.Color := AxisColor;
  C.Pen.Width := 1;
  C.MoveTo(PlotL, PlotT);
  C.LineTo(PlotL, PlotB);
  C.LineTo(PlotR, PlotB);

  if Length(FHtSamples) = 0 then
  begin
    Txt := Localize('График скорости появится после запуска теста',
      'The speed chart will appear after the test starts');
    C.Font.Color := FPal.Hint;
    C.TextOut(PlotL + (PlotW - C.TextWidth(Txt)) div 2,
      PlotT + (PlotH - C.TextHeight(Txt)) div 2, Txt);
  end
  else if not HasVisibleSample then
  begin
    Txt := Localize('Нет данных в выбранном диапазоне', 'No data in the selected range');
    C.Font.Color := FPal.Hint;
    C.TextOut(PlotL + (PlotW - C.TextWidth(Txt)) div 2,
      PlotT + (PlotH - C.TextHeight(Txt)) div 2, Txt);
  end
  else
  begin
    DrawSeries(WriteSeries, WriteColor);
    DrawSeries(ReadSeries, ReadColor);
  end;

  // Легенда.
  R := Rect(PlotR - Round(210 * AScale), Round(4 * AScale), PlotR,
    Round(18 * AScale));
  C.Font.Color := WriteColor;
  C.TextOut(R.Left, R.Top, Localize('— Запись', '— Write'));
  C.Font.Color := ReadColor;
  C.TextOut(R.Left + Round(85 * AScale), R.Top, Localize('— Чтение', '— Read'));
  C.Font.Color := FPal.Hint;
  if ViewSpan < 0.999 then
    Txt := Format(Localize('МБ/с · %.1f–%.1f%%', 'MB/s · %.1f–%.1f%%'), [ViewL * 100, ViewR * 100])
  else
    Txt := Localize('МБ/с', 'MB/s');
  C.TextOut(Round(8 * AScale), Round(6 * AScale), Txt);

  // Плашка во время перетаскивания: сразу видно, что график сдвигается.
  if FHtPanning then
  begin
    Txt := Format(Localize('Перетаскивание: %.1f–%.1f%%', 'Dragging: %.1f–%.1f%%'),
      [ViewL * 100, ViewR * 100]);
    C.Font.Name := 'Segoe UI';
    C.Font.Style := [fsBold];
    C.Font.Size := Max(1, Round(9 * AScale));
    BadgeW := C.TextWidth(Txt) + Round(24 * AScale);
    BadgeH := C.TextHeight(Txt) + Round(12 * AScale);
    BadgeX := PlotL + (PlotW - BadgeW) div 2;
    BadgeY := PlotT + Round(8 * AScale);
    C.Brush.Style := bsSolid;
    C.Brush.Color := FPal.TopBg;
    C.Pen.Color := FPal.Accent;
    C.Pen.Width := Max(1, Round(1.5 * AScale));
    C.RoundRect(BadgeX, BadgeY, BadgeX + BadgeW, BadgeY + BadgeH,
      Round(6 * AScale), Round(6 * AScale));
    C.Brush.Style := bsClear;
    C.Font.Color := FPal.Text;
    C.TextOut(BadgeX + Round(12 * AScale),
      BadgeY + (BadgeH - C.TextHeight(Txt)) div 2, Txt);
    C.Font.Style := [];
    C.Pen.Width := 1;
  end;
end;

procedure TMainForm.HtGraphPaint(Sender: TObject);
var
  PB: TPaintBox;
begin
  PB := Sender as TPaintBox;
  DrawHtGraph(PB.Canvas, PB.ClientWidth, PB.ClientHeight, FScale, 0, 1);
end;

procedure TMainForm.HtGraphClick(Sender: TObject);
begin
  ShowHtFullGraph;
end;

procedure TMainForm.HtGraphMenuOpenClick(Sender: TObject);
begin
  ShowHtFullGraph;
end;

procedure TMainForm.HtGraphMenuSaveClick(Sender: TObject);
begin
  if not FHtRunning then
    SaveHtGraphInteractive;
end;

procedure TMainForm.HtFullGraphPaint(Sender: TObject);
var
  PB: THtGraphView;
  Scale: Double;
begin
  PB := Sender as THtGraphView;
  Scale := Min(PB.ClientWidth / 960.0, PB.ClientHeight / 540.0);
  if Scale < FScale then
    Scale := FScale;
  if Scale < 1 then
    Scale := 1;
  DrawHtGraph(PB.Canvas, PB.ClientWidth, PB.ClientHeight, Scale,
    FHtZoomL, FHtZoomR);
end;

procedure TMainForm.HtFullFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
  begin
    Key := 0;
    if FHtFullForm <> nil then
      FHtFullForm.Close;
  end
  else if (Key = VK_ADD) or ((Key = $BB) and (ssShift in Shift)) then
  begin
    // Клавиша «+» — приблизить по центру текущего диапазона.
    HtFullGraphZoom(0.5, 0.8);
    Key := 0;
  end
  else if (Key = VK_SUBTRACT) or (Key = $BD) or (Key = $6D) then
  begin
    HtFullGraphZoom(0.5, 1.25);
    Key := 0;
  end
  else if (Key = Ord('0')) or (Key = VK_NUMPAD0) then
  begin
    FHtZoomL := 0;
    FHtZoomR := 1;
    FHtPanning := False;
    UpdateHtGraphCursor;
    if FHtFullGraph <> nil then
      FHtFullGraph.Invalidate;
    Key := 0;
  end;
end;

procedure TMainForm.HtFullGraphZoom(AAnchorFrac, AFactor: Double);
var
  Span, NewSpan, NewL, AnchorFrac: Double;
begin
  Span := FHtZoomR - FHtZoomL;
  if Span <= 0.000001 then
  begin
    FHtZoomL := 0;
    FHtZoomR := 1;
    Span := 1;
  end;
  AnchorFrac := FHtZoomL + Max(0.0, Min(1.0, AAnchorFrac)) * Span;
  NewSpan := Span * AFactor;
  if NewSpan < 0.0005 then
    NewSpan := 0.0005;
  if NewSpan > 1 then
    NewSpan := 1;
  NewL := AnchorFrac - (AnchorFrac - FHtZoomL) * (NewSpan / Span);
  if NewL < 0 then
    NewL := 0;
  if NewL > 1 - NewSpan then
    NewL := 1 - NewSpan;
  FHtZoomL := NewL;
  FHtZoomR := NewL + NewSpan;
  UpdateHtGraphCursor;
  if FHtFullGraph <> nil then
    FHtFullGraph.Invalidate;
end;

procedure TMainForm.UpdateHtGraphCursor;
begin
  if FHtFullGraph = nil then
    Exit;
  if FHtPanning or ((FHtZoomR - FHtZoomL) < 0.999) then
    FHtFullGraph.Cursor := crSizeWE
  else
    FHtFullGraph.Cursor := crDefault;
end;

function TMainForm.HtFullGraphZoomAt(AWheelDelta: Integer;
  const AScreenPos: TPoint): Boolean;
var
  PB: THtGraphView;
  Pt: TPoint;
  Scale, Span, CursorFrac: Double;
  PlotL, PlotR, X: Integer;
begin
  Result := False;
  if (AWheelDelta = 0) or (FHtFullGraph = nil) then
    Exit;
  PB := FHtFullGraph;
  // OnMouseWheel передаёт экранные координаты — переводим в клиентские,
  // иначе масштаб всегда привязывался бы к правому краю графика.
  Pt := PB.ScreenToClient(AScreenPos);
  if (Pt.X < 0) or (Pt.Y < 0) or (Pt.X >= PB.ClientWidth) or
     (Pt.Y >= PB.ClientHeight) then
    Exit;
  Scale := Min(PB.ClientWidth / 960.0, PB.ClientHeight / 540.0);
  if Scale < FScale then
    Scale := FScale;
  if Scale < 1 then
    Scale := 1;
  PlotL := Round(56 * Scale);
  PlotR := PB.ClientWidth - Round(14 * Scale);
  X := Pt.X;
  if X < PlotL then
    X := PlotL;
  if X > PlotR then
    X := PlotR;
  Span := FHtZoomR - FHtZoomL;
  if Span <= 0.000001 then
  begin
    FHtZoomL := 0;
    FHtZoomR := 1;
    Span := 1;
  end;
  CursorFrac := FHtZoomL + Max(0.0, Min(1.0, (X - PlotL) / Max(1, PlotR - PlotL))) * Span;
  HtFullGraphZoom((CursorFrac - FHtZoomL) / Span,
    IfThen(AWheelDelta > 0, 0.8, 1.25));
  Result := True;
end;

procedure TMainForm.HtFullGraphMouseWheel(Sender: TObject; Shift: TShiftState;
  WheelDelta: Integer; MousePos: TPoint; var Handled: Boolean);
begin
  // Обработчик висит и на самом графике, и на форме: на Windows 7 колесо
  // приходит окну в фокусе (например, кнопке), а не окну под курсором.
  if HtFullGraphZoomAt(WheelDelta, MousePos) then
    Handled := True;
end;

procedure TMainForm.HtFullGraphMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  Span: Double;
begin
  if Button <> mbLeft then
    Exit;
  // Клик по графику сразу забирает фокус — колесо и клавиатура работают
  // даже на Windows 7, где WM_MOUSEWHEEL идёт в окно с фокусом.
  if Sender is TWinControl then
    TWinControl(Sender).SetFocus;
  Span := FHtZoomR - FHtZoomL;
  if Span >= 0.999 then
    Exit; // сдвигать имеет смысл только увеличенный график
  FHtPanning := True;
  FHtPanStartX := X;
  FHtPanStartL := FHtZoomL;
  FHtPanStartR := FHtZoomR;
  FHtPanNextPaint := 0;
  TControlAccess(Sender as TControl).MouseCapture := True;
  UpdateHtGraphCursor;
  if FHtFullGraph <> nil then
    FHtFullGraph.Invalidate; // сразу показать плашку перетаскивания
end;

procedure TMainForm.HtFullGraphMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  PB: THtGraphView;
  Scale, Span, ShiftFrac, NewL: Double;
  PlotW: Integer;
  NowTick: UInt64;
begin
  if not FHtPanning then
    Exit;
  PB := Sender as THtGraphView;
  if not (ssLeft in Shift) then
  begin
    FHtPanning := False;
    TControlAccess(PB).MouseCapture := False;
    UpdateHtGraphCursor;
    PB.Invalidate;
    Exit;
  end;
  Scale := Min(PB.ClientWidth / 960.0, PB.ClientHeight / 540.0);
  if Scale < FScale then
    Scale := FScale;
  if Scale < 1 then
    Scale := 1;
  PlotW := Max(1, PB.ClientWidth - Round(56 * Scale) - Round(14 * Scale));
  Span := FHtPanStartR - FHtPanStartL;
  if Span <= 0 then
    Exit;
  ShiftFrac := -(X - FHtPanStartX) / PlotW * Span;
  NewL := FHtPanStartL + ShiftFrac;
  if NewL < 0 then
    NewL := 0;
  if NewL > 1 - Span then
    NewL := 1 - Span;
  if NewL <> FHtZoomL then
  begin
    FHtZoomL := NewL;
    FHtZoomR := NewL + Span;
    // Перерисовываем не чаще ~60 раз в секунду, чтобы движение было плавным.
    NowTick := GetTickCount64;
    if NowTick >= FHtPanNextPaint then
    begin
      FHtPanNextPaint := NowTick + 16;
      PB.Invalidate;
    end;
  end;
end;

procedure TMainForm.HtFullGraphMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if not FHtPanning then
    Exit;
  FHtPanning := False;
  TControlAccess(Sender as TControl).MouseCapture := False;
  UpdateHtGraphCursor;
  if Sender is THtGraphView then
    THtGraphView(Sender).Invalidate;
end;

procedure TMainForm.HtFullGraphDblClick(Sender: TObject);
begin
  FHtZoomL := 0;
  FHtZoomR := 1;
  FHtPanning := False;
  if FHtFullGraph <> nil then
  begin
    TControlAccess(FHtFullGraph).MouseCapture := False;
    UpdateHtGraphCursor;
    FHtFullGraph.Invalidate;
  end;
end;

procedure TMainForm.btnHtFullSaveClick(Sender: TObject);
begin
  SaveHtGraphInteractive;
end;

procedure TMainForm.btnHtFullCloseClick(Sender: TObject);
begin
  if FHtFullForm <> nil then
    FHtFullForm.Close;
end;

procedure TMainForm.HtFullFormResize(Sender: TObject);
var
  PanelW, Margin, Gap, ButtonsW, NaturalW, LabelW: Integer;
begin
  if (FHtFullTop = nil) or (FHtFullTitle = nil) or (FHtFullHint = nil) or
     (FHtFullStats = nil) or (FHtFullSave = nil) or (FHtFullClose = nil) then
    Exit;
  PanelW := FHtFullTop.ClientWidth;
  if PanelW <= 0 then
    Exit;

  Margin := PX(20);
  Gap := PX(14);
  // Сначала правая группа кнопок: она всегда прижата к правому краю.
  FHtFullClose.Left := PanelW - FHtFullClose.Width - Margin;
  FHtFullSave.Left := FHtFullClose.Left - FHtFullSave.Width - PX(10);
  ButtonsW := FHtFullClose.Width + PX(10) + FHtFullSave.Width;
  NaturalW := Max(FHtFullTitle.Canvas.TextWidth(FHtFullTitle.Caption),
    FHtFullHint.Canvas.TextWidth(FHtFullHint.Caption)) + PX(2);

  // Если заголовок и подсказка не помещаются слева от кнопок, переносим
  // кнопки на отдельную строку под ними — элементы не перекрывают друг друга.
  if PanelW >= Margin + NaturalW + Gap + ButtonsW + Margin then
  begin
    FHtFullTop.Height := PX(90);
    FHtFullTitle.Top := PX(12);
    FHtFullHint.Top := PX(42);
    FHtFullStats.Top := PX(64);
    FHtFullClose.Top := PX(18);
    FHtFullSave.Top := PX(18);
    LabelW := FHtFullSave.Left - Gap - Margin;
    if LabelW < PX(40) then
      LabelW := PX(40);
    FHtFullTitle.Width := LabelW;
    FHtFullHint.Width := LabelW;
  end
  else
  begin
    FHtFullTop.Height := PX(134);
    FHtFullTitle.Top := PX(10);
    FHtFullHint.Top := PX(36);
    FHtFullStats.Top := PX(106);
    FHtFullClose.Top := PX(68);
    FHtFullSave.Top := PX(68);
    LabelW := PanelW - Margin * 2;
    if LabelW < PX(40) then
      LabelW := PX(40);
    FHtFullTitle.Width := LabelW;
    FHtFullHint.Width := LabelW;
  end;
  FHtFullTitle.Left := Margin;
  FHtFullHint.Left := Margin;
  FHtFullStats.Left := Margin;
  FHtFullStats.Width := PanelW - Margin * 2;
  FHtFullTitle.Visible := True;
  FHtFullHint.Visible := True;
  FHtFullStats.Visible := True;
  if FHtFullForm <> nil then
    FHtFullForm.Realign;
  FHtFullTop.Invalidate;
end;

procedure TMainForm.ShowHtFullGraph;
var
  F: TForm;
  PB: THtGraphView;
begin
  // График можно открыть и во время теста: он обновляется по мере поступления
  // новых замеров, пока открыто модальное окно.
  if FHtFullForm <> nil then
    Exit;
  F := TForm.Create(Self);
  FHtFullForm := F;
  try
    // Обычное изменяемое окно: открывается развёрнутым, но его можно
    // восстановить, уменьшить или растянуть за границы окна.
    F.BorderStyle := bsSizeable;
    F.Color := FPal.MainBg;
    F.Font.Name := 'Segoe UI';
    F.Font.Size := Max(10, Round(10 * FScale));
    F.KeyPreview := True;
    F.Caption := Localize(
      'График проверки объёма — колесо: масштаб, перетаскивание: сдвиг, 2× клик: сброс',
      'Volume check chart — wheel: zoom, drag: pan, double-click: reset');
    F.OnKeyDown := HtFullFormKeyDown;
    F.OnResize := HtFullFormResize;
    F.OnMouseWheel := HtFullGraphMouseWheel;
    F.Constraints.MinWidth := PX(640);
    F.Constraints.MinHeight := PX(420);
    F.Width := PX(1200);
    F.Height := PX(800);
    F.Position := poScreenCenter;
    F.WindowState := wsMaximized;
    FHtZoomL := 0;
    FHtZoomR := 1;
    FHtPanning := False;

    FHtFullTop := TPanel.Create(F);
    FHtFullTop.Parent := F;
    FHtFullTop.Align := alTop;
    FHtFullTop.Height := PX(72);
    FHtFullTop.BevelOuter := bvNone;
    FHtFullTop.StyleElements := [];
    FHtFullTop.Color := FPal.TopBg;

    FHtFullTitle := TLabel.Create(F);
    FHtFullTitle.Parent := FHtFullTop;
    FHtFullTitle.Transparent := True;
    FHtFullTitle.StyleElements := [];
    FHtFullTitle.AutoSize := False;
    FHtFullTitle.WordWrap := False;
    FHtFullTitle.EllipsisPosition := epEndEllipsis;
    FHtFullTitle.Layout := tlCenter;
    FHtFullTitle.Font.Name := 'Segoe UI';
    FHtFullTitle.Font.Size := Max(11, Round(12 * FScale));
    FHtFullTitle.Font.Style := [fsBold];
    FHtFullTitle.Font.Color := FPal.Text;
    FHtFullTitle.Caption := Localize('График скорости: линейная запись и проверка объёма',
      'Speed chart: sequential write and volume verification');
    FHtFullTitle.Height := PX(24);
    FHtFullTitle.Left := PX(20);
    FHtFullTitle.Top := PX(12);

    FHtFullHint := TLabel.Create(F);
    FHtFullHint.Parent := FHtFullTop;
    FHtFullHint.Transparent := True;
    FHtFullHint.StyleElements := [];
    FHtFullHint.AutoSize := False;
    FHtFullHint.WordWrap := False;
    FHtFullHint.EllipsisPosition := epEndEllipsis;
    FHtFullHint.Layout := tlCenter;
    FHtFullHint.Font.Name := 'Segoe UI';
    FHtFullHint.Font.Size := Max(9, Round(9 * FScale));
    FHtFullHint.Font.Color := FPal.Hint;
    FHtFullHint.Caption := Localize(
      'Колесо мыши — масштаб · зажмите левую кнопку и тяните — сдвиг · 2× клик — сброс',
      'Mouse wheel — zoom · hold left button and drag — pan · double-click — reset');
    FHtFullHint.Height := PX(20);
    FHtFullHint.Left := PX(20);
    FHtFullHint.Top := PX(42);

    FHtFullStats := TLabel.Create(F);
    FHtFullStats.Parent := FHtFullTop;
    FHtFullStats.Transparent := True;
    FHtFullStats.StyleElements := [];
    FHtFullStats.AutoSize := False;
    FHtFullStats.WordWrap := False;
    FHtFullStats.EllipsisPosition := epEndEllipsis;
    FHtFullStats.Layout := tlCenter;
    FHtFullStats.Font.Name := 'Segoe UI';
    FHtFullStats.Font.Size := Max(9, Round(9 * FScale));
    FHtFullStats.Font.Color := FPal.Text;
    FHtFullStats.Caption := '';
    FHtFullStats.Height := PX(20);
    FHtFullStats.Left := PX(20);
    FHtFullStats.Top := PX(64);

    FHtFullClose := NewButton(FHtFullTop, Localize('Закрыть (Esc)', 'Close (Esc)'),
      0, PX(18), PX(160), PX(34), btnHtFullCloseClick);
    FHtFullClose.Font.Name := 'Segoe UI';
    FHtFullClose.Font.Size := Max(10, Round(10 * FScale));
    FHtFullClose.Anchors := [];

    FHtFullSave := NewButton(FHtFullTop, Localize('Сохранить PNG…', 'Save PNG…'),
      0, PX(18), PX(190), PX(34), btnHtFullSaveClick);
    FHtFullSave.Font.Name := 'Segoe UI';
    FHtFullSave.Font.Size := Max(10, Round(10 * FScale));
    FHtFullSave.Anchors := [];

    PB := THtGraphView.Create(F);
    PB.Parent := F;
    PB.Align := alClient;
    PB.AlignWithMargins := True;
    PB.Margins.SetBounds(PX(16), PX(8), PX(16), PX(16));
    PB.Color := FPal.MainBg;
    PB.OnGraphPaint := HtFullGraphPaint;
    PB.OnMouseDown := HtFullGraphMouseDown;
    PB.OnMouseMove := HtFullGraphMouseMove;
    PB.OnMouseUp := HtFullGraphMouseUp;
    PB.OnDblClick := HtFullGraphDblClick;
    PB.TabStop := True;
    TControlAccess(PB).OnMouseWheel := HtFullGraphMouseWheel;
    FHtFullGraph := PB;
    UpdateHtSpeedStatsLabel;
    HtFullFormResize(F);
    UpdateHtGraphCursor;

    F.ActiveControl := PB;
    F.ShowModal;
  finally
    FHtPanning := False;
    Screen.Cursor := crDefault;
    FHtFullGraph := nil;
    FHtFullTop := nil;
    FHtFullTitle := nil;
    FHtFullHint := nil;
    FHtFullStats := nil;
    FHtFullSave := nil;
    FHtFullClose := nil;
    FHtFullForm := nil;
    F.Free;
  end;
end;

procedure TMainForm.SaveHtGraphInteractive;
var
  Dlg: TSaveDialog;
  FileName: string;
  Bmp: TBitmap;
  Png: TPngImage;
  W, H: Integer;
  Scale: Double;
begin
  if Length(FHtSamples) = 0 then
  begin
    MessageDlg(Localize('График пуст: сначала выполните тест.', 'The chart is empty: run the test first.'),
      mtInformation, [mbOK], 0);
    Exit;
  end;
  Dlg := TSaveDialog.Create(Self);
  try
    Dlg.Title := Localize('Сохранить график', 'Save chart');
    Dlg.Filter := Localize('PNG изображение (*.png)|*.png', 'PNG image (*.png)|*.png');
    Dlg.DefaultExt := 'png';
    Dlg.Options := [ofOverwritePrompt, ofPathMustExist];
    Dlg.FileName := 'ssdchecker_volume_graph_' + FormatDateTime('yyyymmdd_hhnnss', Now) + '.png';
    if not Dlg.Execute then
      Exit;
    FileName := Dlg.FileName;
    if ExtractFileExt(FileName) = '' then
      FileName := FileName + '.png';
  finally
    Dlg.Free;
  end;
  W := 1920;
  H := 1080;
  Scale := Min(W / 960.0, H / 540.0);
  Bmp := TBitmap.Create;
  try
    Bmp.PixelFormat := pf24bit;
    Bmp.SetSize(W, H);
    if FHtFullForm <> nil then
      DrawHtGraph(Bmp.Canvas, W, H, Scale, FHtZoomL, FHtZoomR)
    else
      DrawHtGraph(Bmp.Canvas, W, H, Scale, 0, 1);
    Png := TPngImage.Create;
    try
      Png.Assign(Bmp);
      Png.SaveToFile(FileName);
    finally
      Png.Free;
    end;
    MessageDlg(Localize('График сохранён:', 'Chart saved:') + sLineBreak + FileName,
      mtInformation, [mbOK], 0);
  except
    on E: Exception do
      MessageDlg(Localize('Не удалось сохранить график: ', 'Failed to save the chart: ') + E.Message,
        mtError, [mbOK], 0);
  end;
  Bmp.Free;
end;

procedure TMainForm.btnHtCancelClick(Sender: TObject);
begin
  FHtCancel := True;
  if (FHtWorker <> nil) and (FHtWorker is TH2TestWorker) then
    TH2TestWorker(FHtWorker).RequestCancel;
  lblHtStatus.Caption := Localize('Отмена...', 'Cancelling...');
end;

procedure TMainForm.btnHtStartClick(Sender: TObject);
var
  Folder, Err, Msg: string;
  FreeBytes, PlanBytes: UInt64;
  LimitInt: Integer;
  Cfg: TH2TestConfig;
begin
  if FHtRunning or FQuickRunning then
    Exit;
  Folder := Trim(edtHtPath.Text);
  if Folder = '' then
  begin
    MessageDlg(Localize('Укажите папку для теста на выбранном накопителе.',
      'Specify a folder for the test on the selected drive.'),
      mtWarning, [mbOK], 0);
    Exit;
  end;
  if not H2TestGetFreeBytes(Folder, FreeBytes, Err) then
  begin
    MessageDlg(Localize('Линейный тест: ', 'Linear test: ') + Err, mtWarning, [mbOK], 0);
    Exit;
  end;
  if not TryStrToInt(Trim(edtHtLimit.Text), LimitInt) or (LimitInt < 0) then
  begin
    MessageDlg(Localize('Некорректный лимит размера теста.', 'Invalid test size limit.'),
      mtWarning, [mbOK], 0);
    Exit;
  end;
  PlanBytes := H2TestPlanBytes(FreeBytes, Cardinal(LimitInt), H2TEST_DEFAULT_BLOCK);
  if PlanBytes < H2TEST_DEFAULT_BLOCK then
  begin
    MessageDlg(Localize('Недостаточно свободного места для линейного теста.',
      'Not enough free space for the linear test.'), mtWarning, [mbOK], 0);
    Exit;
  end;

  FHtAutoDeleteRun := chkHtAutoDelete.Checked;
  Msg := Localize('Будет последовательно записано и проверено ',
    'The following will be sequentially written and verified: ') +
    FormatBytes(Int64(PlanBytes)) + Localize(' в папке:', ' in folder:') + sLineBreak +
    Folder + sLineBreak + sLineBreak +
    Localize('Свободно: ', 'Free: ') + FormatBytes(Int64(FreeBytes)) + sLineBreak +
    Localize('Тест создаёт файлы ', 'The test creates files ') + H2TEST_PREFIX + '*.bin' +
    Localize(' и заполняет свободное место.', ' and fills the free space.') + sLineBreak +
    Localize('Таблица разделов и отступ перед разделом не затрагиваются.',
      'The partition table and space before the partition are not touched.') + sLineBreak +
    Localize('Антивирусы, Защитник Windows, индексация и другие фоновые программы могут влиять на скорость и график теста.',
      'Antivirus, Windows Defender, indexing and other background programs can affect the test speed and chart.') +
    sLineBreak;
  if FHtAutoDeleteRun then
    Msg := Msg + Localize(
      'После проверки тестовые файлы будут удалены автоматически.',
      'Test files will be deleted automatically after verification.')
  else
    Msg := Msg + Localize(
      'После проверки файлы останутся; удалить их можно кнопкой «Удалить тестовые файлы».',
      'The files remain after verification; delete them with "Delete test files".');
  Msg := Msg + sLineBreak + sLineBreak + Localize('Продолжить?', 'Continue?');
  if MessageBox(Handle, PChar(Msg),
    PChar(Localize('Линейная запись и проверка', 'Sequential write and verification')),
    MB_YESNO or MB_ICONWARNING or MB_DEFBUTTON2) <> IDYES then
    Exit;

  Cfg := Default(TH2TestConfig);
  Cfg.Folder := Folder;
  Cfg.LimitMB := Cardinal(LimitInt);
  Cfg.BlockSize := H2TEST_DEFAULT_BLOCK;

  FHtCancel := False;
  FHtRunning := True;
  SetLength(FHtSamples, 0);
  FHtTotalBytes := PlanBytes;
  UpdateHtSpeedStatsLabel;
  FHtZoomL := 0;
  FHtZoomR := 1;
  pbHt.Position := 0;
  mmHtRes.Text := '';
  lblHtStatus.Caption := Localize('Подготовка...', 'Preparing...');
  btnHtStart.Enabled := False;
  btnHtCancel.Enabled := True;
  btnHtDelete.Enabled := False;
  btnBenchStart.Enabled := False;
  btnHtPath.Enabled := False;
  edtHtPath.Enabled := False;
  edtHtLimit.Enabled := False;
  chkHtAutoDelete.Enabled := False;
  btnRefresh.Enabled := False;
  btnFullScan.Enabled := False;
  lbDrives.Enabled := False;
  btnQuickStart.Enabled := False;
  btnQuickPath.Enabled := False;
  edtQuickPath.Enabled := False;
  pbHtGraph.Invalidate;

  FHtWorker := TH2TestWorker.Create(Cfg);
  TH2TestWorker(FHtWorker).Start;
  FHtTimer.Enabled := True;
end;

procedure TMainForm.btnHtDeleteClick(Sender: TObject);
var
  All: TArray<string>;
  Scanned: TArray<string>;
  Remaining: TArray<string>;
  I, Deleted: Integer;
  Err, Msg: string;

  procedure AddPath(const APath: string);
  var
    J: Integer;
  begin
    for J := 0 to High(All) do
      if SameText(All[J], APath) then
        Exit;
    SetLength(All, Length(All) + 1);
    All[High(All)] := APath;
  end;

begin
  if FHtRunning then
    Exit;
  SetLength(All, 0);
  Scanned := H2TestFindFiles(Trim(edtHtPath.Text));
  for I := 0 to High(Scanned) do
    AddPath(Scanned[I]);
  for I := 0 to High(FHtTrackedFiles) do
    AddPath(FHtTrackedFiles[I]);

  if Length(All) = 0 then
  begin
    MessageDlg(Localize('Тестовые файлы ' + H2TEST_PREFIX + '*.bin не найдены.',
      'No test files ' + H2TEST_PREFIX + '*.bin found.'),
      mtInformation, [mbOK], 0);
    UpdateHtDeleteButton;
    Exit;
  end;

  Msg := Format(Localize('Удалить тестовые файлы (%d шт.)?', 'Delete test files (%d)?'),
    [Length(All)]) + sLineBreak +
    Localize('Удаляются только файлы ' + H2TEST_PREFIX + '*.bin, созданные тестом.',
      'Only files ' + H2TEST_PREFIX + '*.bin created by the test are deleted.');
  if MessageBox(Handle, PChar(Msg),
    PChar(Localize('Удаление тестовых файлов', 'Delete test files')),
    MB_YESNO or MB_ICONQUESTION or MB_DEFBUTTON2) <> IDYES then
    Exit;

  if not H2TestDeleteFiles(All, Deleted, Err) then
  begin
    lblHtStatus.Caption := Localize('Ошибка удаления', 'Delete error');
    mmHtRes.Text := Format(Localize('Удалено файлов: %d. Ошибка: %s', 'Files deleted: %d. Error: %s'),
      [Deleted, Err]);
  end
  else
  begin
    lblHtStatus.Caption := Localize('Файлы удалены', 'Files deleted');
    mmHtRes.Text := Format(Localize('Удалено тестовых файлов: %d.', 'Test files deleted: %d.'),
      [Deleted]);
  end;

  SetLength(Remaining, 0);
  for I := 0 to High(FHtTrackedFiles) do
    if FileExists(FHtTrackedFiles[I]) then
    begin
      SetLength(Remaining, Length(Remaining) + 1);
      Remaining[High(Remaining)] := FHtTrackedFiles[I];
    end;
  FHtTrackedFiles := Remaining;
  UpdateHtDeleteButton;
  UpdateHtFreeSpace;
  sbStatus.SimpleText := Format(Localize('Удалено тестовых файлов: %d', 'Test files deleted: %d'), [Deleted]);
end;

procedure TMainForm.btnSecureEraseClick(Sender: TObject);
var
  DlgRes: Integer;
  Kind: TSecureEraseKind;
  Input: string;
  Dev: TStorageDevice;
  Err: string;
begin
  if FSnapshot = nil then
    Exit;
  if not FSnapshot.Info.IsNvme then
  begin
    MessageDlg(Localize('Secure Erase в этой версии поддерживается только для NVMe накопителей.',
      'Secure Erase in this version is supported only for NVMe drives.'),
      mtInformation, [mbOK], 0);
    Exit;
  end;
  DlgRes := MessageDlg(Localize(
    'ВНИМАНИЕ! Secure Erase (Format NVM) уничтожит ВСЕ данные на диске:' + sLineBreak +
    FSnapshot.Info.Model + ' (PhysicalDrive' + IntToStr(FSnapshot.Info.Index) + ')' + sLineBreak + sLineBreak +
    'Да = Cryptographic Erase (удаление ключа шифрования)' + sLineBreak +
    'Нет = User Data Erase' + sLineBreak +
    'Отмена = отменить операцию',
    'WARNING! Secure Erase (Format NVM) will destroy ALL data on the drive:' + sLineBreak +
    FSnapshot.Info.Model + ' (PhysicalDrive' + IntToStr(FSnapshot.Info.Index) + ')' + sLineBreak + sLineBreak +
    'Yes = Cryptographic Erase (destroy the encryption key)' + sLineBreak +
    'No = User Data Erase' + sLineBreak +
    'Cancel = cancel the operation'),
    mtWarning, [mbYes, mbNo, mbCancel], 0);
  if DlgRes = mrCancel then
    Exit;
  if DlgRes = mrYes then
    Kind := seCrypto
  else
    Kind := seUserData;

  Input := '';
  if not InputQuery(Localize('Подтверждение Secure Erase', 'Secure Erase confirmation'),
    Localize('Введите слово ERASE заглавными буквами для безвозвратного уничтожения данных:',
      'Type ERASE in capital letters to destroy the data irreversibly:'), Input) then
    Exit;
  if Input <> 'ERASE' then
  begin
    MessageDlg(Localize('Неверное подтверждение. Операция отменена.',
      'Invalid confirmation. Operation cancelled.'), mtWarning, [mbOK], 0);
    Exit;
  end;

  Dev := TStorageDevice.Create(FSnapshot.Info);
  try
    if Dev.NvmeSecureErase(Kind, Err) then
    begin
      lblEraseInfo.Caption := Localize(
        'Команда Secure Erase отправлена. Перезагрузите компьютер или переподключите накопитель.',
        'Secure Erase command sent. Reboot the computer or reconnect the drive.');
      MessageDlg(lblEraseInfo.Caption, mtInformation, [mbOK], 0);
    end
    else
    begin
      lblEraseInfo.Caption := Localize('Ошибка: ', 'Error: ') + Err;
      MessageDlg(Localize('Ошибка Secure Erase: ', 'Secure Erase error: ') + Err, mtError, [mbOK], 0);
    end;
  finally
    Dev.Free;
  end;
end;

procedure TMainForm.SaveReportAs(const AExt: string);
var
  Dlg: TSaveDialog;
  ModelSafe: string;
  I: Integer;
  FileName: string;
begin
  if FSnapshot = nil then
    Exit;
  if not FSnapshot.Flash.Attempted then
  begin
    if not CollectFull(True) then
      Exit;
  end;
  Dlg := TSaveDialog.Create(Self);
  try
    Dlg.Filter := ReportFilterString;
    if AExt = '.json' then
      Dlg.FilterIndex := 2
    else if AExt = '.md' then
      Dlg.FilterIndex := 3
    else
      Dlg.FilterIndex := 1;
    Dlg.DefaultExt := Copy(AExt, 2, 10);
    ModelSafe := FSnapshot.Info.Model;
    for I := 1 to Length(ModelSafe) do
      if not (ModelSafe[I] in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_']) then
        ModelSafe[I] := '_';
    Dlg.FileName := 'SSD_Report_' + ModelSafe + '_' + FormatDateTime('yyyymmdd_hhnn', Now) + AExt;
    Dlg.Title := Localize('Сохранить отчёт SSD Checker', 'Save SSD Checker report');
    if not Dlg.Execute then
      Exit;
    FileName := Dlg.FileName;
    if ExtractFileExt(FileName) = '' then
      FileName := FileName + AExt;
  finally
    Dlg.Free;
  end;
  try
    SaveReport(FSnapshot, FileName);
    lblReportPath.Caption := Localize('Отчёт сохранён: ', 'Report saved: ') + FileName;
    sbStatus.SimpleText := lblReportPath.Caption;
    MessageDlg(Localize('Отчёт сохранён:', 'Report saved:') + sLineBreak + FileName,
      mtInformation, [mbOK], 0);
  except
    on E: Exception do
      MessageDlg(Localize('Не удалось сохранить отчёт: ', 'Failed to save report: ') + E.Message,
        mtError, [mbOK], 0);
  end;
end;

procedure TMainForm.btnSaveHtmlClick(Sender: TObject);
begin
  SaveReportAs('.html');
end;

procedure TMainForm.btnSaveJsonClick(Sender: TObject);
begin
  SaveReportAs('.json');
end;

procedure TMainForm.btnSaveMdClick(Sender: TObject);
begin
  SaveReportAs('.md');
end;

{ ---------------------------------------------------------------------------
  Author link and auto-update
  --------------------------------------------------------------------------- }
procedure TMainForm.lblAuthorLinkClick(Sender: TObject);
begin
  OpenUrl(GITHUB_USER_URL);
  sbStatus.SimpleText := 'GitHub: ' + GITHUB_USER_URL;
end;

procedure TMainForm.btnUpdateClick(Sender: TObject);
begin
  StartUpdateCheck(True);
end;

procedure TMainForm.UpdateAutoCheck;
begin
  if FAutoUpdateChecked then
    Exit;
  FAutoUpdateChecked := True;
  if not FUpdateBusy then
    StartUpdateCheck(False);
end;

procedure TMainForm.FinishUpdateWork;
begin
  FUpdateBusy := False;
  if btnUpdate <> nil then
    btnUpdate.Enabled := True;
  if FUpdateThread <> nil then
  begin
    FUpdateThread.WaitFor;
    FreeAndNil(FUpdateThread);
  end;
end;

procedure TMainForm.StartUpdateCheck(AManual: Boolean);
begin
  if FUpdateBusy then
    Exit;
  if FUpdateThread <> nil then
    FreeAndNil(FUpdateThread);
  FUpdateBusy := True;
  FUpdateManual := AManual;
  btnUpdate.Enabled := False;
  if AManual then
    sbStatus.SimpleText := Localize('Проверка обновлений...', 'Checking for updates...');

  FUpdateThread := TThread.CreateAnonymousThread(
    procedure
    var
      Info: TUpdateInfo;
      Err: string;
      HasNew: Boolean;
    begin
      try
        if FindLatestRelease('SSDChecker/' + APP_VERSION, Info) then
        begin
          HasNew := IsNewerVersion(Info.Version, APP_VERSION);
          Err := '';
          if HasNew then
            TThread.Queue(FUpdateThread,
              procedure
              begin
                HandleUpdateAvailable(Info, AManual);
              end)
          else
            TThread.Queue(FUpdateThread,
              procedure
              begin
                HandleUpdateNone(AManual, '');
              end);
        end
        else
        begin
          Err := Info.Error;
          TThread.Queue(FUpdateThread,
            procedure
            begin
              HandleUpdateNone(AManual, Err);
            end);
        end;
      except
        on E: Exception do
        begin
          Err := E.Message;
          TThread.Queue(FUpdateThread,
            procedure
            begin
              HandleUpdateNone(AManual, Err);
            end);
        end;
      end;
    end);
  FUpdateThread.FreeOnTerminate := False;
  FUpdateThread.Start;
end;

procedure TMainForm.HandleUpdateNone(AManual: Boolean; const AError: string);
var
  Msg: string;
begin
  FinishUpdateWork;
  if AError = '' then
  begin
    if AManual then
    begin
      sbStatus.SimpleText := Localize('Установлена последняя версия SSD Checker',
        'The latest version of SSD Checker is installed');
      Msg := Localize('У вас установлена последняя версия SSD Checker (',
        'You have the latest version of SSD Checker (') + APP_VERSION + ').';
      MessageBox(Handle, PChar(Msg),
        PChar(Localize('Обновление SSD Checker', 'SSD Checker Update')),
        MB_ICONINFORMATION or MB_OK);
    end;
    Exit;
  end;
  if not AManual then
    Exit;
  sbStatus.SimpleText := Localize('Не удалось проверить обновления', 'Failed to check for updates');
  if AError = 'HTTP 404' then
    Msg := Localize('Релизы обновлений пока не опубликованы (HTTP 404).',
      'No update releases have been published yet (HTTP 404).') + sLineBreak + sLineBreak +
      Localize('Страница релизов: ', 'Releases page: ') + APP_RELEASES_URL
  else
    Msg := Localize('Не удалось проверить обновления: ', 'Failed to check for updates: ') +
      AError + sLineBreak + sLineBreak +
      Localize('Проверьте подключение к интернету или откройте страницу релизов:',
        'Check the Internet connection or open the releases page:') +
      sLineBreak + APP_RELEASES_URL;
  MessageBox(Handle, PChar(Msg),
    PChar(Localize('Обновление SSD Checker', 'SSD Checker Update')),
    MB_ICONWARNING or MB_OK);
end;

procedure TMainForm.HandleUpdateAvailable(const AInfo: TUpdateInfo; AManual: Boolean);
var
  Msg: string;
begin
  FinishUpdateWork;
  if AInfo.AssetUrl = '' then
  begin
    Msg := Localize('Доступна новая версия SSD Checker: ', 'A new version of SSD Checker is available: ') +
      AInfo.Version + sLineBreak +
      Localize('Текущая версия: ', 'Current version: ') + APP_VERSION + sLineBreak + sLineBreak +
      Localize('В релизе нет установочного файла для автообновления.',
        'The release has no installer file for automatic update.') + sLineBreak +
      Localize('Открыть страницу релиза в браузере?', 'Open the release page in a browser?');
    if MessageBox(Handle, PChar(Msg),
      PChar(Localize('Обновление SSD Checker', 'SSD Checker Update')),
      MB_ICONINFORMATION or MB_YESNO) = IDYES then
      OpenUrl(AInfo.ReleaseUrl);
    Exit;
  end;
  Msg := Localize('Доступна новая версия SSD Checker: ', 'A new version of SSD Checker is available: ') +
    AInfo.Version + sLineBreak +
    Localize('Текущая версия: ', 'Current version: ') + APP_VERSION + sLineBreak + sLineBreak +
    Localize('Скачать и установить обновление сейчас?', 'Download and install the update now?') + sLineBreak +
    Localize('Программа закроется, установщик обновит файлы и снова запустит SSD Checker.',
      'The application will close, the installer will update files and restart SSD Checker.');
  if MessageBox(Handle, PChar(Msg),
    PChar(Localize('Обновление SSD Checker', 'SSD Checker Update')),
    MB_ICONINFORMATION or MB_YESNO) = IDYES then
    StartUpdateDownload(AInfo)
  else
    sbStatus.SimpleText := Localize('Обновление отложено: доступна версия ',
      'Update postponed: version available ') + AInfo.Version;
end;

procedure TMainForm.StartUpdateDownload(const AInfo: TUpdateInfo);
var
  TempDir, DestPath, SafeVer: string;
  I: Integer;
begin
  if FUpdateBusy then
    Exit;
  FUpdateBusy := True;
  btnUpdate.Enabled := False;
  SafeVer := AInfo.Version;
  for I := 1 to Length(SafeVer) do
    if not (SafeVer[I] in ['A'..'Z', 'a'..'z', '0'..'9', '.', '_', '-']) then
      SafeVer[I] := '_';
  TempDir := GetEnvironmentVariable('TEMP');
  if (TempDir = '') or not DirectoryExists(TempDir) then
    TempDir := GetEnvironmentVariable('TMP');
  if (TempDir = '') or not DirectoryExists(TempDir) then
    TempDir := ExtractFilePath(ParamStr(0));
  DestPath := IncludeTrailingPathDelimiter(TempDir) + 'SSDChecker-Setup-' + SafeVer + '.exe';
  sbStatus.SimpleText := Localize('Загрузка обновления ', 'Downloading update ') + AInfo.Version + '...';

  FUpdateThread := TThread.CreateAnonymousThread(
    procedure
    var
      Err: string;
    begin
      try
        if DownloadUpdate(AInfo, 'SSDChecker/' + APP_VERSION, DestPath, Err) then
          TThread.Queue(FUpdateThread,
            procedure
            begin
              HandleUpdateDownloaded(DestPath, AInfo.Version);
            end)
        else
          TThread.Queue(FUpdateThread,
            procedure
            begin
              HandleUpdateDownloadFailed(Err);
            end);
      except
        on E: Exception do
        begin
          Err := E.Message;
          TThread.Queue(FUpdateThread,
            procedure
            begin
              HandleUpdateDownloadFailed(Err);
            end);
        end;
      end;
    end);
  FUpdateThread.FreeOnTerminate := False;
  FUpdateThread.Start;
end;

procedure TMainForm.HandleUpdateDownloaded(const AInstallerPath, AVersion: string);
var
  Err, Msg: string;
begin
  FinishUpdateWork;
  if not LaunchInstaller(AInstallerPath, Err) then
  begin
    sbStatus.SimpleText := Localize('Не удалось запустить установщик обновления',
      'Failed to launch the update installer');
    Msg := Localize('Не удалось запустить установщик обновления: ', 'Failed to launch the update installer: ') +
      Err + sLineBreak + sLineBreak +
      Localize('Установщик сохранён: ', 'Installer saved: ') + AInstallerPath + sLineBreak +
      Localize('Запустите его вручную.', 'Run it manually.');
    MessageBox(Handle, PChar(Msg),
      PChar(Localize('Обновление SSD Checker', 'SSD Checker Update')),
      MB_ICONERROR or MB_OK);
    Exit;
  end;
  sbStatus.SimpleText := Localize('Запуск установщика обновления ', 'Launching update installer ') +
    AVersion + '...';
  Close;
end;

procedure TMainForm.HandleUpdateDownloadFailed(const AError: string);
var
  Msg: string;
begin
  FinishUpdateWork;
  sbStatus.SimpleText := Localize('Ошибка загрузки обновления', 'Update download error');
  Msg := Localize('Не удалось загрузить обновление: ', 'Failed to download the update: ') + AError +
    sLineBreak + sLineBreak +
    Localize('Попробуйте позже или скачайте установщик со страницы релизов:',
      'Try again later or download the installer from the releases page:') + sLineBreak +
    APP_RELEASES_URL;
  MessageBox(Handle, PChar(Msg),
    PChar(Localize('Обновление SSD Checker', 'SSD Checker Update')),
    MB_ICONERROR or MB_OK);
end;

end.
