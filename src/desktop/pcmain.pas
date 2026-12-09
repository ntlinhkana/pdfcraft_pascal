unit pcmain;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Types, Controls, Graphics, Forms, StdCtrls, ExtCtrls,
  ComCtrls, Dialogs, Menus, ActnList, LCLType, LMessages, fpjson, pcbase, pcdocument, pcsession,
  pccommands, pccontrol, pcview, pcgrid, pcdialogs, pcsettings, pcedits, pcchrome, pcbookmarktree, pcreviewpanel, pcfind,
  pctoolbaredit, pcworkbenchstate, pcfillpanel, pcinlineedit, pceditpanel, pccombineview;

type
  TDesktopAction = (daOpen, daNew, daSave, daSaveAs, daClose, daReopen, daReveal,
    daUndo, daRedo, daCopy, daFind, daFindNext, daFindPrevious, daPalette, daTools,
    daInspector, daRead, daFull, daDark, daContinuous, daSingle, daTwoUp, daFitPage,
    daFitWidth, daZoomIn, daZoomOut, daViewRotate, daPrevious, daNext, daOrganize,
    daRotatePages, daDeletePages, daMoveEarlier, daMoveLater, daInsertBlank, daInsertPdf,
    daCombine, daExtract, daSplit, daPageLabel, daProperties, daProtect, daUnlock,
    daUnprotect, daSelect, daHand, daNote, daHighlight, daUnderline, daStrikeout,
    daSquare, daCircle, daLine, daInk, daTextBox, daReply, daEditComment,
    daDeleteComment, daEditForm, daClearForm, daLayer, daAttachment, daOpenAttachment,
    daExportPng, daExportText, daOcr, daOcrFolder, daFromText, daFromImage, daFromClipboard,
    daAddText, daEditText, daAddImage, daAddLink, daCrop, daFlatten, daDecorate, daTypedSignature,
    daAddBookmark, daEditBookmark, daDeleteBookmark, daAddAttachment, daDeleteAttachment,
    daLanguage, daA11y, daSanitize, daReduce, daCompare, daPrint, daSignCertificate, daVerifySignatures,
    daFormCreate, daFormImport, daFormExport, daAccessibleText, daQuit, daRenameTab,
    daReloadFile, daCloseAll, daRevisions, daReversePages, daDuplicatePages, daReplacePages,
    daEditContent, daChooseArtwork, daRedactArea, daRedactSearch, daRedactClear, daRedactExport,
    daTwoUpContinuous, daTwoUpCover, daTwoUpContinuousCover, daFitHeight,
    daFormProperties, daFormDelete, daFormTabOrder, daCommentStatus, daCommentCheck,
    daCommentLock, daCommentHistory, daCommentImport, daCommentExport, daCommentExportSelected,
    daCommentAuthor, daFillInitials, daFillText, daFillDate, daFillCheck, daFillCross,
    daFillDot, daFillLine, daFillLock, daFillPreferences, daFillMove, daPrintArea, daPreviousView,
    daNextView, daEnhanceScan, daScrollSpeed, daA11yAlt, daFindReplace, daShortcuts, daSecurityInfo, daEditToolbar,
    daPreferences, daFreehandHighlight, daPresentation, daEnhanceCamera, daNumberPages);
  TChromeButtonArray = array of TChromeButton;
  TToolMode = (tmAll, tmRead, tmEdit, tmConvert, tmSign);
  TDesktopScreenMode = (smWindowed, smFullMenu, smPresentation);
  TInspectorSection = (isPages, isBookmarks, isComments, isFields, isLayers, isAttachments);

  TFindPanelState = record
    Query, Replacement: string;
    Page, Start: Integer;
    Open, Replacing, MatchCase, WholeWords: Boolean;
  end;

  TDocumentView = class
  public
    Session: TPdfSession;
    Page, Rotation, ThumbSize, FormCount: Integer;
    Layout: TViewLayout;
    Zoom: Double;
    BookmarkFilter: string;
    Find: TFindPanelState;
    InitialNavigation: string;
    WindowTitle: string;
    Expanded: array of Boolean;
    BackViews, ForwardViews: TIntArray;
    HighlightFields, RightBinding, OpensFullScreen, OpensRead: Boolean;
    ReloadNoticeShown: Boolean;
    PendingFillLock, FormNoticeDismissed: Boolean;
    RecoveryVersion, TitleVersion: Integer;
    procedure RefreshWindowTitle(Initial: TJSONObject);
  end;

  TMainWindow = class(TForm)
  private
    FWorkspace: TPdfWorkspace;
    FCommands: TPdfCommands;
    FControl: TControlServer;
    FControlTimer: TTimer;
    FPointerWindow: PtrUInt;
    FPointerFlags, FPointerUp: LongWord;
    FPointerPosition: TPoint;
    FQuitRequested: Boolean;
    FSettings: TDesktopSettings;
    FFillDraft: TJSONObject;
    FFillPanel: TFillSignPanel;
    FFillSessionId: string;
    FFillVersion, FFillPage: Integer;
    FFillSelection: string;
    FViews: TList;
    FView: TDocumentView;
    FActions: array[TDesktopAction] of TAction;
    FActionList: TActionList;
    FMenu: TPopupMenu;
    FTabPopup: TPopupMenu;
    FMenuGroups: array of TPopupMenu;
    FMenuButtons: array of TChromeButton;
    FCompactMenu: TChromeButton;
    FCaptionButtons: array[0..2] of TChromeButton;
    FLayoutMenu, FPageMenu, FArtworkMenu, FReviewMenu: TPopupMenu;
    FHeader, FBar, FFindBar, FReplaceBar, FOrganizerBar, FBody, FContentArea, FTools, FInspector: TPanel;
    FStatusBand, FInspectorRail, FInspectorPages, FInspectorHeader, FRailNavigation, FRailContent: TPanel;
    FRailScroll: TScrollBox;
    FRailWheelRemainder: Integer;
    FReader, FFormBand, FCommandsTray, FBarSeparator, FHome, FHomeGreeting, FStartCard, FHomeCard,
      FRecentPanel, FRecentHeader: TPanel;
    FCombineView: TCombineView;
    FQuickTools: TQuickToolbar;
    FInlineText: TInlineTextEditor;
    FInlineTextSessionId: string;
    FEditPanel: TEditPdfPanel;
    FToolsSplit, FInspectorSplit: TSplitter;
    FPreferredTools, FPreferredInspector: Integer;
    FFindCount, FPageCount, FToolsTitle, FInspectorTitle, FRecentEmpty, FCommentCount: TLabel;
    FStatus, FFormNotice, FHomeHint, FStartHint: TLabel;
    FTabs: TDocumentStrip;
    FThemeButton, FHomeButton, FPaletteButton, FInfoButton, FSaveButton, FSaveAsButton, FPrintButton: TChromeButton;
    FSecurityButton, FUnlockButton, FNoticeIcon, FHideSecuredButton: TChromeButton;
    FHighlightButton, FToolsBack: TChromeButton;
    FFindCaseButton, FFindWordButton, FReplaceOne, FReplaceAll: TChromeButton;
    FHomeCards: array[0..5] of TChromeButton;
    FStartButtons: array[0..3] of TChromeButton;
    FModeButtons: array[TToolMode] of TChromeButton;
    FInspectorButtons: array[TInspectorSection] of TChromeButton;
    FToolMode: TToolMode;
    FToolGroup: Integer;
    FAllToolsExpanded: Boolean;
    FTheme: TChromeTheme;
    FViewer: TPageView;
    FGrid, FThumbs: TPageGrid;
    FInspectorActive, FPageTab, FOutlineTab, FCommentTab, FFormTab, FLayerTab, FAttachmentTab: TPanel;
    FBookmarkTree: TBookmarkTree;
    FOutlineEmpty: TLabel;
    FBuildingBookmarks, FBookmarksCurrent, FInspectorChosen: Boolean;
    FOutlineSession, FOutlineQuery: string;
    FCommentList: TReviewList;
    FCommentScan: TCommentScan;
    FCommentStamp: string;
    FToolList, FFields, FLayers, FAttachments, FRecentList: TListBox;
    FRecentFiles: TStringList;
    FPageBox, FZoomBox, FFind, FReplaceText, FOutlineFind, FCommentFind: TEdit;
    FUpdateTimer, FAutoSave, FWatchTimer: TTimer;
    FFindWorker: TPdfFindWorker;
    FMatches: TTextMatches;
    FBookmarks: TBookmarks;
    FFormItems: TFormFields;
    FLayerItems: TPdfLayers;
    FAttachmentItems: TStringArray;
    FQuery, FClosed, FLastError, FStatusMessage: string;
    FStatusUntil: QWord;
    FFindAt, FSnapshotVersion, FPopupIndex: Integer;
    FFindResumePage, FFindResumeStart: Integer;
    FFindCachedPages: Integer;
    FFindInputAt, FFindStartedAt, FFindFirstAt: QWord;
    FFindFollowing, FFindPending: Boolean;
    FInitialized, FChanging, FNeedsInspector, FDark, FOrganizing, FReading, FCombining: Boolean;
    FCombinePrior: TPdfSession;
    FScreenMode: TDesktopScreenMode;
    FPresentationFill: Boolean;
    FToolBeforePresentation: string;
    FToolsShown, FInspectorShown, FFindShown, FReplaceShown: Boolean;
    FNormalBounds: TRect;
    FNormalState: TWindowState;
    FDefaultLayout: TViewLayout;
    procedure BuildActions;
    procedure BuildLayout;
    procedure SetTheme;
    procedure EnsureCombineView;
    procedure EnsureToolPanels;
    procedure ChangeVisibility;
    procedure ResizeCommands(Sender: TObject);
    procedure ApplyPanelDocking;
    procedure FitSidePanels(Sender: TObject);
    procedure RememberPanelWidth(Sender: TObject);
    procedure FitNavigationRail(Sender: TObject);
    procedure RevealRailControl(Sender: TObject);
    procedure ScrollNavigationRail(Sender: TObject; Shift: TShiftState; WheelDelta: Integer;
      MousePos: TPoint; var Handled: Boolean);
    procedure LayoutNotice(Sender: TObject);
    procedure LayoutToolbar(Sender: TObject);
    procedure LoadToolbar;
    procedure SaveToolbar(Sender: TObject);
    procedure ShowPreferences;
    procedure ApplyThemePreference;
    procedure ApplyDocumentPreferences(Changes: TJSONObject);
    procedure ToggleScreenMode(Mode: TDesktopScreenMode);
    procedure ApplyViewerDisplay(View: TDocumentView);
    function DefaultDocumentZoom: Double;
    function SystemTitleBar: Boolean;
    procedure UpdateDocumentNotice;
    procedure HideSecuredNotice(Sender: TObject);
    procedure RefreshRecent;
    procedure RememberFileView(View: TDocumentView);
    procedure ShowMenu(Sender: TObject);
    procedure ShowShortcuts(Sender: TObject);
    procedure CaptionCommand(Sender: TObject);
    procedure ShowPageLayouts(Sender: TObject);
    procedure OpenFromTab(Sender: TObject);
    procedure CloseFromTab(Sender: TObject; Index: Integer);
    procedure ShowHome(Sender: TObject);
    procedure ChooseMode(Sender: TObject);
    procedure GoBackTools(Sender: TObject);
    procedure SelectHomeTool(Sender: TObject);
    procedure ResizeHomeTools(Sender: TObject);
    procedure ResizeHomeStart(Sender: TObject);
    procedure ChooseInspector(Sender: TObject);
    procedure ShowInspector(Section: TInspectorSection; Toggle: Boolean = False);
    procedure PopulateTools;
    procedure BeginInlineText(Page, Number: Integer);
    procedure InlineTextCommit(Sender: TObject; const Context: TTextEditContext; const Value: string);
    procedure InlineTextEnded(Sender: TObject);
    procedure EditPanelCommand(Sender: TObject; const Command: string);
    procedure RefreshFillPanel;
    procedure ViewerFillSelection(Sender: TObject);
    procedure FillToolChosen(Sender: TObject; const Kind: string);
    procedure FillItemCommand(Sender: TObject; const Operation: string; Values: TJSONObject);
    procedure PaintTool(Control: TWinControl; Index: Integer; Bounds: TRect; State: TOwnerDrawState);
    procedure PaintRecent(Control: TWinControl; Index: Integer; Bounds: TRect; State: TOwnerDrawState);
    procedure ToolMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure HideFind(Sender: TObject);
    procedure ToggleFieldHighlight(Sender: TObject);
    procedure DismissFormNotice(Sender: TObject);
    procedure OpenRecent(Sender: TObject);
    procedure RecordRecent(const Path: string);
    procedure DropFiles(Sender: TObject; const FileNames: array of string);
    procedure ShowCombineWorkspace;
    procedure CloseCombineWorkspace(Sender: TObject);
    procedure CombineOpenDocuments(Sender: TObject);
    function CombinePassword(Sender: TObject; const FileName, Problem: string;
      out Password: string): Boolean;
    procedure CombineResult(Sender: TObject; const Data: TBytes; const ACaption: string);
    procedure RunAction(Sender: TObject);
    procedure DispatchAction(CommandAction: TDesktopAction);
    function Command(const ToolName: string; Values: TJSONObject): TJSONData;
    procedure Apply(const ToolName: string; Values: TJSONObject = nil);
    function AddView(Session: TPdfSession; Layout: TViewLayout; UseDocumentLayout: Boolean = True): TDocumentView;
    procedure ApplyDocumentOpening(View: TDocumentView);
    function FindView(Session: TPdfSession): TDocumentView;
    procedure RememberView;
    procedure SyncView;
    procedure RefreshTabs;
    procedure UpdateCommands;
    procedure RefreshInspector;
    procedure RefreshComments;
    procedure PollComments;
    procedure JumpToComment(Sender: TObject);
    procedure CommentFindChanged(Sender: TObject);
    procedure ShowReviewMenu(Sender: TObject);
    procedure TabChange(Sender: TObject);
    procedure TabMouse(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure ClosePopup(Sender: TObject);
    procedure RevealPopup(Sender: TObject);
    procedure RenamePopup(Sender: TObject);
    procedure ToolChosen(Sender: TObject);
    procedure PageChanged(Sender: TObject; Page: Integer);
    procedure ViewerNavigate(Sender: TObject; Page: Integer);
    procedure RecordNavigation(Page: Integer);
    procedure StepViewHistory(Forward: Boolean);
    procedure GridPageDrop(Sender: TObject; const Pages: TIntArray; BeforePage: Integer);
    procedure PageKey(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure UpdateStatus(const Detail: string = '');
    procedure ShowError(const Detail: string);
    procedure ConfirmDocumentWebLink(const Address: string);
    procedure ActivateFormButton(Session: TPdfSession; Page: Integer; const FieldName: string; X, Y: Double);
    procedure DelayInspector(Sender: TObject);
    procedure ViewerError(Sender: TObject; const Error: string);
    function ViewerActivate(Sender: TObject; Page: Integer; X, Y: Double): Boolean;
    procedure ViewerMarkup(Sender: TObject; Page: Integer; const A, B: TPoint; const Path: array of TPoint);
    procedure ViewerArtwork(Sender: TObject; const Operation: string; const Bounds: TPdfRect);
    procedure ViewerArtworkMenu(Sender: TObject; const Point: TPoint);
    procedure ViewerEditText(Sender: TObject; Page, Number: Integer);
    procedure EditExistingText(Page: Integer; const Item: TTextObject);
    procedure ArtworkMenuAction(Sender: TObject);
    procedure ChooseArtwork;
    procedure RedactionAction(CommandAction: TDesktopAction);
    procedure FindChanged(Sender: TObject);
    procedure StartFind(Follow: Boolean; ResumePage: Integer = 0; ResumeStart: Integer = 0);
    procedure UpdateReplaceButtons;
    procedure ReplaceFound(Sender: TObject);
    procedure FindOption(Sender: TObject);
    procedure FindReady(var Message: TLMessage); message FindReadyMessage;
    procedure FindKey(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure StepMatch(Delta: Integer);
    procedure OutlineChanged(Sender: TObject);
    procedure OpenBookmark(Sender: TObject);
    procedure BookmarkExpansion(Sender: TObject; Node: TTreeNode);
    procedure EditFieldEvent(Sender: TObject);
    procedure ToggleLayerEvent(Sender: TObject);
    procedure AttachmentEvent(Sender: TObject);
    procedure SmallerThumbnails(Sender: TObject);
    procedure LargerThumbnails(Sender: TObject);
    function PickFile(Multi: Boolean; out Files: TStringArray): Boolean;
    function PickSourceFiles(Multi: Boolean; out Files: TStringArray; const Prompt, Filter: string): Boolean;
    function PickSave(const SuggestedName, Filter, Extension: string; out Target: string): Boolean;
    function WaitForSaveValidation(Poll: TValidationPoll): Boolean;
    procedure OpenPath(const Path: string; Layout: TViewLayout; AskPassword: Boolean = True;
      UseDocumentLayout: Boolean = True);
    procedure OpenPaths(const Paths: TStringArray; Layout: TViewLayout; UseDocumentLayout: Boolean = True);
    function SaveView(View: TDocumentView; SaveAs: Boolean): Boolean;
    function ConfirmClose(View: TDocumentView): Boolean;
    procedure CloseView(Index: Integer);
    procedure CloseAllViews;
    procedure RenameView(View: TDocumentView);
    procedure ReloadView(View: TDocumentView; Automatic: Boolean);
    procedure ShowRevisions;
    procedure RevealView(Index: Integer);
    procedure QueryClose(Sender: TObject; var CanClose: Boolean);
    function PagesToEdit: TIntArray;
    function PageJson(const Pages: TIntArray): TJSONArray;
    procedure RotateSelection(Degrees: Integer);
    procedure MutatePages(CommandAction: TDesktopAction);
    procedure CompareFiles;
    procedure Extract;
    procedure Split;
    procedure EditField(Page: Integer; const FieldInfo: TFormField);
    procedure EditComment(CommandAction: TDesktopAction);
    procedure ExchangeComments(CommandAction: TDesktopAction);
    procedure EditProtection;
    procedure AddSelectionMarkup(const Mode: string);
    procedure SaveAttachment(OpenAfter: Boolean);
    procedure RecognizeScan(Folder: Boolean);
    procedure EnhanceScan;
    procedure EnhanceCamera;
    procedure EditContent(CommandAction: TDesktopAction);
    procedure EditStructure(CommandAction: TDesktopAction);
    procedure PrintActive(Page: Integer; const Area: TPdfRect);
    procedure PrintAreaDialog;
    procedure EditFormDefinition(CommandAction: TDesktopAction);
    procedure EditSignature(CommandAction: TDesktopAction; const FieldName: string = '');
    procedure BeginFillAction(CommandAction: TDesktopAction);
    procedure PlaceFill(Page: Integer; const Point: TPoint);
    function EditBox(const Title: string; var Box: TPdfRect): Boolean;
    function PickAny(const Filter: string; out Target: string): Boolean;
    procedure AutoSaveTick(Sender: TObject);
    procedure WatchFileTick(Sender: TObject);
    procedure RestoreRecoveries;
    procedure SaveSettings;
    procedure OverlayStatus;
    function ActiveSession: TPdfSession;
    function ViewAt(Index: Integer): TDocumentView;
    function AllowAction(CommandAction: TDesktopAction): Boolean;
    procedure PollControl(Sender: TObject);
    procedure ControlReady(var Message: TLMessage); message ControlReadyMessage;
    procedure QueuedAction(Value: PtrInt);
    procedure QueuedChromeClick(Value: PtrInt);
    function ControlRequest(const Method: string; Params: TJSONObject): TJSONData;
    function ControlState: TJSONObject;
    function ControlInspect(Params: TJSONObject): TJSONArray;
    function ControlControl(Params: TJSONObject; Focus: Boolean): TWinControl;
    function ControlCapture: TJSONObject;
    function ControlForm: TCustomForm;
    procedure ControlPointer(const Method: string; Params: TJSONObject);
    procedure ControlKey(Params: TJSONObject);
  protected
    procedure CreateParams(var Params: TCreateParams); override;
    procedure CreateWnd; override;
    procedure WndProc(var Message: TLMessage); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    constructor Create(TheOwner: TComponent); override;
    destructor Destroy; override;
    procedure DestroyWnd; override;
    procedure Start(const Files: TStringArray; TwoPaged, LayoutGiven, DefaultGiven: Boolean;
      Layout, DefaultLayout: TViewLayout);
    procedure StartControl(Port: Word; const TokenFile: string);
  end;

function ParseLayout(const Value: string): TViewLayout;

implementation

uses Windows, Math, StrUtils, LCLProc, Registry, Clipbrd, ShellApi, LCLIntf, Win32Int, Base64, pcpages, pcocr, pcocrview,
  pcwindowframe, pcprinting, pcextradialogs, pcforms, pcicons, pcgeometry, pcredactview, pcinitialview, pcprintview, pcsource,
  pcpreferences,
  pcfillmarks, pcfilldialog, pcscanclean, pcscancleanview, pcmpedittext, pccameraview, pcnumberpages,
  pcocroptions;

type
  TArtworkMenuAction = (amMove, amRotate, amRotateAngle, amFlipHorizontal, amFlipVertical,
    amReplace, amCrop, amRemoveCrop, amUngroup, amExport, amTop, amUp, amDown, amBottom, amDelete);

const
  ActionLabels: array[TDesktopAction] of string = (
    'Open PDF…', 'New blank PDF', 'Save', 'Save as…', 'Close tab', 'Reopen closed tab',
    'Reveal in Explorer', 'Undo', 'Redo', 'Copy text', 'Find text', 'Next match',
    'Previous match', 'Command palette', 'Tools panel', 'Inspector panel', 'Read mode',
    'Full screen with menu bar', 'Dark theme', 'Continuous', 'Single page', 'Two-page view', 'Fit page',
    'Fit width', 'Zoom in', 'Zoom out', 'Rotate view', 'Previous page', 'Next page',
    'Organize pages', 'Rotate pages', 'Delete pages', 'Move pages earlier', 'Move pages later',
    'Insert blank page', 'Insert from PDF…', 'Combine files…', 'Extract pages…', 'Split document…',
    'Set page label…', 'Document properties…', 'Protect with passwords…', 'Unlock owner permissions…',
    'Remove protection', 'Select text', 'Hand tool', 'Add note', 'Highlight text',
    'Underline text', 'Strike out text', 'Draw rectangle', 'Draw ellipse', 'Draw line',
    'Draw ink', 'Add text box', 'Reply…', 'Edit comment…', 'Delete comment', 'Edit field…',
    'Clear form', 'Show or hide layer', 'Save attachment…', 'Save and open attachment…',
    'Export page image…', 'Export document text…', 'Recognize and verify text…',
    'Recognize a folder of PDFs…', 'Create PDF from text…', 'Create PDF from an image…',
    'Create PDF from clipboard text', 'Add page text…', 'Edit existing text…', 'Place image…',
    'Create link…', 'Crop pages…', 'Flatten annotations…', 'Page decorations…',
    'Place signature…', 'Add bookmark…', 'Edit bookmark…', 'Delete bookmark',
    'Embed attachment…', 'Remove attachment', 'Set document language…', 'Check accessibility properties…',
    'Remove metadata and actions…', 'Reduce file size', 'Compare PDFs…', 'Print…',
    'Sign with certificate…', 'Verify digital signatures…', 'Create form field…', 'Import form data…',
    'Export form data…', 'Read page text…', 'Exit', 'Rename file…', 'Reload from disk',
    'Close all tabs', 'Saved revisions…', 'Reverse pages', 'Duplicate pages', 'Replace pages…',
    'Edit text and images', 'Choose artwork…', 'Mark area for redaction', 'Find text to redact…',
    'Clear redaction marks', 'Export redacted copy…', 'Two-page continuous', 'Two pages with cover',
    'Two-page continuous with cover', 'Fit height', 'Field properties…', 'Delete field', 'Set tab order…',
    'Set comment status…', 'Mark or unmark comment', 'Lock or unlock comment', 'Review history…',
    'Import comments…', 'Export comments…', 'Export selected comments…', 'Comment author…',
    'Place initials…', 'Type form text…', 'Place date', 'Place checkmark', 'Place cross', 'Place dot',
    'Place line', 'Lock Fill & Sign items', 'Fill & Sign settings…', 'Move or resize placed item…', 'Print selected area',
    'Previous view', 'Next view', 'Enhance scanned file…', 'Scroll speed…', 'Add alternate text…', 'Find and replace',
    'Keyboard shortcuts…', 'Security settings', 'Edit toolbar', 'Preferences', 'Freehand-Highlight',
    'Full screen mode', 'Enhance camera image…', 'Number pages…');

  HomeTools: array[0..18] of TDesktopAction = (
    daExportText, daTypedSignature, daEditContent, daNew, daCombine, daOrganize,
    daNote, daOcr, daProtect, daRedactArea, daReduce, daFormCreate, daSignCertificate,
    daCompare, daA11y, daProperties, daExportPng, daPrint, daRead);
  ReaderTools: array[0..17] of TDesktopAction = (
    daFind, daFitPage, daFitWidth, daContinuous, daSingle, daTwoUp, daViewRotate,
    daHand, daSelect, daAccessibleText, daRead, daFull, daPrint, daPrintArea, daTwoUpContinuous,
    daTwoUpCover, daTwoUpContinuousCover, daFitHeight);
  EditorTools: array[0..24] of TDesktopAction = (
    daEditContent, daChooseArtwork, daEditText, daFindReplace, daAddText, daAddImage, daAddLink, daDecorate, daOrganize, daCrop,
    daRotatePages, daDeletePages, daInsertBlank, daInsertPdf, daNote, daHighlight,
    daUnderline, daStrikeout, daLine, daSquare, daCircle, daInk, daTextBox, daLayer, daSanitize);
  ConvertTools: array[0..13] of TDesktopAction = (
    daNew, daFromImage, daFromText, daFromClipboard, daCombine, daExtract,
    daSplit, daOcr, daOcrFolder, daEnhanceScan, daEnhanceCamera, daExportPng, daExportText, daReduce);
  SignTools: array[0..16] of TDesktopAction = (
    daTypedSignature, daFillInitials, daFillText, daFillDate, daFillCheck, daFillCross, daFillDot, daFillLine,
    daFillMove, daFillLock, daFillPreferences, daSignCertificate, daVerifySignatures, daEditForm,
    daFormCreate, daFormImport, daFormExport);
  ModeLabels: array[TToolMode] of string = ('All tools', 'Read', 'Edit', 'Convert', 'E-Sign');
  ModeStarts: array[TToolMode] of Integer = (111, 200, 261, 312, 397);
  ModeWidths: array[TToolMode] of Integer = (78, 57, 52, 72, 62);
  SectionLabels: array[TInspectorSection] of string = ('Pages', 'Bookmarks', 'Comments',
    'Fields', 'Layers', 'Attachments');
  SectionGlyphs: array[TInspectorSection] of Word = (IconPages, IconBookmark, IconComment,
    IconField, IconLayer, IconAttachment);

  FirstToolsWidth = 272;
  FirstInspectorWidth = 340;
  HomeCards: array[0..5] of TDesktopAction = (daOrganize, daNote, daFormCreate, daEditContent, daProtect, daOpen);
  HomeCardDetails: array[0..5] of string = ('Page grid · Rotate · Extract',
    'Notes · Highlight text · Ink', 'Create fields · Fill forms',
    'Edit text · Place an image', 'Set passwords · Remove hidden information', '');
  ActionIds: array[TDesktopAction] of string = (
    'file.open', 'file.new', 'file.save', 'file.save-as', 'file.close', 'file.reopen-closed',
    'file.reveal', 'edit.undo', 'edit.redo', 'edit.copy', 'view.find', 'view.find-next',
    'view.find-previous', 'ui.palette', 'ui.tools', 'ui.inspector', 'view.read',
    'view.fullscreen', 'view.dark', 'view.continuous', 'view.single', 'view.two-up',
    'view.fit-page', 'view.fit-width', 'view.zoom-in', 'view.zoom-out', 'view.rotate',
    'view.previous', 'view.next', 'page.organize', 'page.rotate', 'page.delete',
    'page.move-earlier', 'page.move-later', 'page.insert-blank', 'page.insert-file',
    'doc.combine', 'page.extract', 'doc.split', 'page.label', 'doc.properties',
    'doc.protect', 'doc.unlock', 'doc.unprotect', 'view.select', 'view.hand',
    'comment.note', 'comment.highlight', 'comment.underline', 'comment.strikeout',
    'comment.square', 'comment.circle', 'comment.line', 'comment.ink', 'comment.freetext',
    'comment.reply', 'comment.edit', 'comment.delete', 'form.fill', 'form.clear',
    'layer.toggle', 'attachment.save', 'attachment.open', 'export.png', 'export.text',
    'ocr.recognize', 'ocr.batch', 'file.create-text', 'file.create-image', 'file.create-clipboard',
    'content.add-text', 'text.edit', 'content.add-image', 'content.add-link', 'page.crop',
    'page.flatten-annotations', 'doc.decorate', 'sign.place-typed', 'bookmark.add', 'bookmark.edit',
    'bookmark.delete', 'attachment.add', 'attachment.delete', 'doc.language', 'accessibility.check',
    'doc.sanitize', 'doc.reduce', 'doc.compare', 'doc.print', 'sign.document', 'sign.validate',
    'form.create', 'form.import', 'form.export', 'view.accessible-text', 'file.quit',
    'file.rename', 'file.reload', 'file.close-all', 'file.revisions',
    'page.reverse', 'page.duplicate', 'page.replace', 'edit.edit_text', 'edit.choose-artwork',
    'redact.mark-area', 'redact.find', 'redact.clear', 'redact.export-copy',
    'view.two-up-continuous', 'view.two-up-cover', 'view.two-up-continuous-cover', 'view.fit-height',
    'form.properties', 'form.delete', 'form.tab-order', 'comment.status', 'comment.checkmark',
    'comment.lock', 'comment.history', 'comment.import', 'comment.export', 'comment.export-selected',
    'comment.author', 'sign.fill.initials', 'sign.fill.text', 'sign.fill.date', 'sign.fill.check',
    'sign.fill.cross', 'sign.fill.dot', 'sign.fill.line', 'sign.fill.lock', 'sign.fill.preferences', 'sign.fill.move',
    'doc.print-area', 'view.previous_view', 'view.next_view', 'ocr.enhance', 'view.scroll_speed', 'a11y.alt_text',
    'edit.replace', 'help.shortcuts', 'doc.security-settings', 'ui.edit-toolbar', 'ui.preferences',
    'comment.freehand_highlight', 'view.full_screen', 'ocr.enhance_camera', 'page.number');
  LayoutNames: array[TViewLayout] of string = ('continuous', 'single', 'two-up', 'two-up-continuous',
    'two-up-cover', 'two-up-continuous-cover');
  ScrollSpeedNames: array[TScrollSpeed] of string = ('Slow', 'Normal', 'Fast');

function ParseScrollSpeed(const Value: string): TScrollSpeed;
begin
  for Result := Low(TScrollSpeed) to High(TScrollSpeed) do
    if SameText(Value, ScrollSpeedNames[Result]) then Exit;
  raise EPdf.Create('Choose Slow, Normal, or Fast');
end;

function ParseLayout(const Value: string): TViewLayout;
begin
  case LowerCase(StringReplace(Value, '_', '-', [rfReplaceAll])) of
    'continuous': Result := vlContinuous;
    'single', 'single-page': Result := vlSingle;
    'two-up', 'two-page', 'two-paged', 'two-paged-noncontinuous': Result := vlTwoUp;
    'two-up-continuous', 'two-paged-continuous': Result := vlTwoUpContinuous;
    'two-up-cover': Result := vlTwoUpCover;
    'two-up-continuous-cover': Result := vlTwoUpContinuousCover;
    else raise EPdf.Create('Choose a supported page layout');
  end;
end;

function MakeMenuItem(Menu: TMenu; Parent: TMenuItem; const Caption: string): TMenuItem;
begin
  Result := TMenuItem.Create(Menu);
  Result.Caption := Caption;
  Parent.Add(Result);
end;

function AddPanel(Owner: TComponent; Parent: TWinControl; Alignment: TAlign;
  Extent: Integer; Framed: Boolean = False): TPanel;
begin
  if Framed then Result := TChromeFrame.Create(Owner)
  else Result := TPanel.Create(Owner);
  Result.Parent := Parent;
  Result.Align := Alignment;
  Result.BevelOuter := bvNone;
  Result.ParentBackground := False;
  Result.Caption := '';
  if Alignment in [alTop, alBottom] then Result.Height := Extent else Result.Width := Extent;
end;

function AddLabel(Owner: TComponent; Parent: TWinControl; const Caption: string;
  X, Y: Integer; Bold: Boolean = False): TLabel;
begin
  Result := TLabel.Create(Owner);
  Result.Parent := Parent;
  Result.Caption := Caption;
  Result.Left := X;
  Result.Top := Y;
  Result.Transparent := True;
  if Bold then Result.Font.Style := [fsBold];
end;

procedure SafeAccessibleName(Control: TControl; const Value: string);
begin
  if AccessibilityReady(Control) then Control.AccessibleName := Value;
end;

procedure SafeAccessibleDescription(Control: TControl; const Value: string);
begin
  if AccessibilityReady(Control) then Control.AccessibleDescription := Value;
end;

procedure SafeAccessibleRole(Control: TControl; Value: TLazAccessibilityRole);
begin
  if AccessibilityReady(Control) then Control.AccessibleRole := Value;
end;

function AddList(Owner: TComponent; Parent: TWinControl; const ToolName: string): TListBox;
begin
  Result := TListBox.Create(Owner);
  Result.Parent := Parent;
  Result.Align := alClient;
  Result.BorderStyle := bsNone;
  SafeAccessibleName(Result, ToolName);
  Result.BorderSpacing.Around := 5;
  Result.ItemHeight := 24;
end;

function ButtonAt(Owner: TComponent; Parent: TWinControl; const ACaption: string;
  X, Y, W: Integer; Click: TNotifyEvent; Glyph: Word = 0; IconOnly: Boolean = False): TChromeButton;
begin
  Result := TChromeButton.Create(Owner);
  Result.Parent := Parent;
  Result.Caption := ACaption;
  SafeAccessibleName(Result, ACaption);
  Result.SetBounds(X, Y, W, 32);
  Result.Glyph := Glyph;
  Result.IconOnly := IconOnly;
  Result.Hint := ACaption;
  Result.ShowHint := IconOnly;
  Result.OnClick := Click;
end;

function FormWidgetOnScreen(const FieldInfo: TFormField): Boolean;
const
  Hidden = $02;
  NoView = $20;
begin
  Result := (FieldInfo.AnnotationFlags and (1 or Hidden or NoView)) = 0;
end;

function ToolLabel(Action: TDesktopAction; Mode: TToolMode): string; forward;
function ToolGlyph(Action: TDesktopAction): Word; forward;
function ToolTone(Action: TDesktopAction; Dark: Boolean): TColor; forward;
function PaletteSection(CommandAction: TDesktopAction): string; forward;

constructor TMainWindow.Create(TheOwner: TComponent);
begin
  inherited CreateNew(TheOwner);
  Name := 'PdfCraftPasWindow';
  Caption := 'PdfCraft-Pas';
  Font.Name := WorkbenchFontName;
  Font.Height := -14;
  KeyPreview := True;
  Width := EnsureRange(MulDiv(Screen.WorkAreaWidth, 96, Screen.PixelsPerInch) - 40, 820, 1440);
  Height := EnsureRange(MulDiv(Screen.WorkAreaHeight, 96, Screen.PixelsPerInch) - 40, 520, 920);
  Constraints.MinWidth := 820;
  Constraints.MinHeight := 520;
  Position := poScreenCenter;
  AllowDropFiles := True;
  OnDropFiles := @DropFiles;
  FWorkspace := TPdfWorkspace.Create;
  FCommands := TPdfCommands.Create(FWorkspace);
  FCommands.WaitForSaveValidation := @WaitForSaveValidation;
  FViews := TList.Create;
  FRecentFiles := TStringList.Create;
  FSettings := TDesktopSettings.Create;
  FToolsShown := FSettings.Data.Get('tools_open', True);
  FInspectorShown := FSettings.Data.Get('inspector_open', True);
  ApplyThemePreference;
  FDefaultLayout := TViewLayout(EnsureRange(FSettings.Data.Get('layout', 0), 0, Ord(High(TViewLayout))));
  FFindAt := -1;
  FToolGroup := -1;
  FPopupIndex := -1;
  FSnapshotVersion := -1;
  BuildActions;
  BuildLayout;
  LoadToolbar;
  FPreferredTools := ScaleFormTo96(FTools.Width);
  FPreferredInspector := ScaleFormTo96(FInspector.Width);
  FBody.OnResize := @FitSidePanels;
  FInspectorRail.OnResize := @FitNavigationRail;
  FToolsSplit.OnMoved := @RememberPanelWidth;
  FInspectorSplit.OnMoved := @RememberPanelWidth;
  ApplyPanelDocking;
  FitNavigationRail(Self);
  SetTheme;
  OnCloseQuery := @QueryClose;
end;

destructor TMainWindow.Destroy;
var
  I: Integer;
begin
  if FAutoSave <> nil then FAutoSave.Enabled := False;
  if FWatchTimer <> nil then FWatchTimer.Enabled := False;
  if FUpdateTimer <> nil then FUpdateTimer.Enabled := False;
  if FControlTimer <> nil then FControlTimer.Enabled := False;
  FreeAndNil(FFindWorker);
  FreeAndNil(FControl);
  FCommentScan.Free;
  FFillDraft.Free;
  FreeAndNil(FInlineText);
  FreeAndNil(FEditPanel);
  FreeAndNil(FCombineView);
  FreeAndNil(FViewer);
  FreeAndNil(FGrid);
  FreeAndNil(FThumbs);
  if FViews <> nil then
  begin
    for I := 0 to FViews.Count - 1 do TObject(FViews[I]).Free;
    FViews.Free;
  end;
  FreeAndNil(FSettings);
  FRecentFiles.Free;
  FCommands.Free;
  FWorkspace.Free;
  inherited Destroy;
end;

procedure TMainWindow.CreateParams(var Params: TCreateParams);
begin
  inherited CreateParams(Params);
  if (BorderStyle = bsSizeable) and not SystemTitleBar then Params.Style := Params.Style and not WS_CAPTION;
end;

procedure TMainWindow.EnsureCombineView;
begin
  if FCombineView <> nil then Exit;
  FCombineView := TCombineView.Create(Self);
  FCombineView.Parent := FContentArea;
  FCombineView.Align := alClient;
  FCombineView.Visible := False;
  FCombineView.OnPickFiles := @PickFile;
  FCombineView.OnPassword := @CombinePassword;
  FCombineView.OnResult := @CombineResult;
  FCombineView.OnOpenDocuments := @CombineOpenDocuments;
  FCombineView.OnClose := @CloseCombineWorkspace;
  FCombineView.UseTheme(FTheme, FDark);
end;

procedure TMainWindow.EnsureToolPanels;
begin
  PopulateTools;
end;

procedure TMainWindow.CreateWnd;
begin
  inherited CreateWnd;
  EnsureToolPanels;
  EnsureCombineView;
  ResizeCommands(FBar);
  ResizeHomeStart(FStartCard);
  ResizeHomeTools(FHomeCard);
  if not SystemTitleBar then IntegrateCaption(Self);
  if FFindWorker <> nil then FFindWorker.NotifyWindow(Handle);
  if FControl <> nil then FControl.NotifyWindow(Handle);
  if FInitialized then SetTheme;
end;

function TMainWindow.SystemTitleBar: Boolean;
begin
  Result := (FSettings <> nil) and FSettings.Data.Get('system_title_bar', False);
end;

procedure TMainWindow.WndProc(var Message: TLMessage);
var
  WasDark: Boolean;
begin
  inherited WndProc(Message);
  if (Message.Msg = WM_SETTINGCHANGE) and FInitialized and (FSettings <> nil) and
    (FSettings.Data.Get('theme', 'system') = 'system') then
  begin
    WasDark := FDark;
    ApplyThemePreference;
    if FDark <> WasDark then SetTheme;
  end;
end;

procedure TMainWindow.DestroyWnd;
begin
  if FFindWorker <> nil then FFindWorker.NotifyWindow(0);
  if FControl <> nil then FControl.NotifyWindow(0);
  inherited DestroyWnd;
end;

procedure TMainWindow.BuildActions;
var
  CommandAction, A: TDesktopAction;
  FileGroup, EditGroup, Group, Sub: TMenuItem;
  I: Integer;

  function NewGroup(const Title: string): TMenuItem;
  begin
    Result := MakeMenuItem(FMenu, FMenu.Items, Title);
  end;

  procedure Put(Parent: TMenuItem; const Items: array of TDesktopAction);
  var
    Item: TDesktopAction;
  begin
    for Item in Items do MakeMenuItem(FMenu, Parent, '').Action := FActions[Item];
  end;

  procedure CopyItems(Source, Dest: TMenuItem; Popup: TPopupMenu);
  var
    I: Integer;
    CopyItem: TMenuItem;
  begin
    for I := 0 to Source.Count - 1 do
    begin
      CopyItem := MakeMenuItem(Popup, Dest, Source[I].Caption);
      CopyItem.Action := Source[I].Action;
      CopyItem.OnClick := Source[I].OnClick;
      if Source[I].Count > 0 then CopyItems(Source[I], CopyItem, Popup);
    end;
  end;

  procedure Key(A: TDesktopAction; Code: Word; Shift: TShiftState);
  begin
    FActions[A].ShortCut := ShortCut(Code, Shift);
  end;
begin
  FActionList := TActionList.Create(Self);
  for CommandAction := Low(TDesktopAction) to High(TDesktopAction) do
  begin
    FActions[CommandAction] := TAction.Create(Self);
    FActions[CommandAction].ActionList := FActionList;
    FActions[CommandAction].Caption := ActionLabels[CommandAction];
    FActions[CommandAction].Tag := Ord(CommandAction);
    FActions[CommandAction].OnExecute := @RunAction;
  end;
  Key(daOpen, VK_O, [ssCtrl]);
  Key(daNew, VK_N, [ssCtrl]);
  Key(daSave, VK_S, [ssCtrl]);
  Key(daSaveAs, VK_S, [ssCtrl, ssShift]);
  Key(daClose, VK_W, [ssCtrl]);
  Key(daReopen, VK_T, [ssCtrl, ssShift]);
  Key(daUndo, VK_Z, [ssCtrl]);
  Key(daRedo, VK_Y, [ssCtrl]);
  Key(daCopy, VK_C, [ssCtrl]);
  Key(daFind, VK_F, [ssCtrl]);
  Key(daFindReplace, VK_H, [ssCtrl, ssShift]);
  Key(daFindNext, VK_G, [ssCtrl]);
  Key(daFindPrevious, VK_G, [ssCtrl, ssShift]);
  Key(daPalette, VK_K, [ssCtrl]);
  Key(daTools, VK_F4, []);
  Key(daInspector, VK_F4, [ssShift]);
  Key(daFull, VK_F11, []);
  Key(daPresentation, VK_L, [ssCtrl]);
  Key(daProperties, VK_D, [ssCtrl]);
  Key(daPrint, VK_P, [ssCtrl]);
  Key(daPreviousView, VK_OEM_4, [ssCtrl]);
  Key(daNextView, VK_OEM_6, [ssCtrl]);
  FMenu := TPopupMenu.Create(Self);
  FileGroup := NewGroup('&File');
  Put(FileGroup, [daOpen, daCombine, daCompare, daNew, daFromText, daFromImage, daFromClipboard, daSave, daSaveAs,
    daClose, daCloseAll, daReopen, daReveal, daRenameTab, daReloadFile, daRevisions,
    daProperties, daPrint, daPrintArea, daPreferences, daQuit]);
  EditGroup := NewGroup('&Edit');
  Put(EditGroup, [daUndo, daRedo, daCopy, daFind, daFindReplace, daFindNext, daFindPrevious, daPalette,
    daEditContent, daChooseArtwork, daAddText, daEditText, daAddImage, daAddLink, daDecorate]);
  Group := NewGroup('&View');
  Put(Group, [daContinuous, daSingle, daTwoUp, daTwoUpContinuous, daTwoUpCover, daTwoUpContinuousCover,
    daFitPage, daFitWidth, daFitHeight, daZoomIn, daZoomOut,
    daViewRotate, daPrevious, daNext, daPreviousView, daNextView, daRead, daAccessibleText,
    daPresentation, daFull, daDark,
    daScrollSpeed, daTools, daInspector, daEditToolbar]);
  Sub := MakeMenuItem(FMenu, EditGroup, '&Pages');
  Put(Sub, [daOrganize, daRotatePages, daDeletePages, daMoveEarlier, daMoveLater,
    daDuplicatePages, daReversePages, daReplacePages, daInsertBlank, daInsertPdf,
    daCombine, daExtract, daSplit, daNumberPages, daPageLabel, daCrop,
    daAddBookmark, daEditBookmark, daDeleteBookmark]);
  Sub := MakeMenuItem(FMenu, EditGroup, '&Review');
  Put(Sub, [daSelect, daHand, daNote, daHighlight, daFreehandHighlight, daUnderline, daStrikeout, daSquare,
    daCircle, daLine, daInk, daTextBox, daReply, daEditComment, daDeleteComment, daFlatten,
    daCommentStatus, daCommentCheck, daCommentLock, daCommentHistory, daCommentImport, daCommentExport,
    daCommentExportSelected, daCommentAuthor]);
  Put(NewGroup('&Sign'), SignTools);
  Sub := MakeMenuItem(FMenu, FileGroup, '&Document');
  Put(Sub, [daProtect, daUnlock, daUnprotect, daEditForm, daClearForm,
    daFormCreate, daFormImport, daFormExport, daLayer,
    daAttachment, daOpenAttachment, daAddAttachment, daDeleteAttachment,
    daLanguage, daA11y, daA11yAlt, daSanitize, daReduce, daCompare, daExportPng, daExportText]);
  Sub := MakeMenuItem(FMenu, FileGroup, '&Scan');
  Put(Sub, [daOcr, daOcrFolder, daEnhanceScan, daEnhanceCamera]);
  Group := NewGroup('&Window');
  Put(Group, [daReopen, daClose, daCloseAll, daReveal, daTools, daInspector, daFull]);
  Group := NewGroup('&Help');
  Put(Group, [daShortcuts, daPalette]);
  SetLength(FMenuGroups, FMenu.Items.Count);
  for I := 0 to High(FMenuGroups) do
  begin
    FMenuGroups[I] := TPopupMenu.Create(Self);
    CopyItems(FMenu.Items[I], FMenuGroups[I].Items, FMenuGroups[I]);
  end;
  FTabPopup := TPopupMenu.Create(Self);
  MakeMenuItem(FTabPopup, FTabPopup.Items, 'Close tab').OnClick := @ClosePopup;
  MakeMenuItem(FTabPopup, FTabPopup.Items, '').Action := FActions[daReopen];
  MakeMenuItem(FTabPopup, FTabPopup.Items, 'Reveal in Explorer').OnClick := @RevealPopup;
  MakeMenuItem(FTabPopup, FTabPopup.Items, 'Rename file…').OnClick := @RenamePopup;
  FLayoutMenu := TPopupMenu.Create(Self);
  for A in [daContinuous, daSingle, daTwoUp, daTwoUpContinuous, daTwoUpCover, daTwoUpContinuousCover,
    daFitPage, daFitWidth, daFitHeight, daRead, daFull] do
    MakeMenuItem(FLayoutMenu, FLayoutMenu.Items, '').Action := FActions[A];
  FPageMenu := TPopupMenu.Create(Self);
  FReviewMenu := TPopupMenu.Create(Self);
  for A in [daCommentStatus, daCommentCheck, daCommentLock, daCommentHistory,
    daCommentImport, daCommentExport, daCommentExportSelected, daCommentAuthor] do
    MakeMenuItem(FReviewMenu, FReviewMenu.Items, '').Action := FActions[A];
  for A in [daRotatePages, daDeletePages, daDuplicatePages, daReversePages, daReplacePages,
    daExtract, daInsertBlank, daInsertPdf, daNumberPages, daCrop] do
    MakeMenuItem(FPageMenu, FPageMenu.Items, '').Action := FActions[A];
end;

procedure TMainWindow.BuildLayout;
var
  Panel, Buttons: TPanel;
  Button: TChromeButton;
  Mode: TToolMode;
  Section: TInspectorSection;
  X, I: Integer;

  procedure AddCaptionButton(Index: Integer; const Title, Symbol: string);
  var
    B: TChromeButton;
  begin
    B := TCaptionButton.Create(Self);
    B.Parent := FHeader;
    B.Caption := Symbol;
    B.Width := 46;
    B.OnClick := @CaptionCommand;
    if Index = 1 then B.Name := 'MaximizeButton';
    SafeAccessibleName(B, Title);
    B.Hint := Title;
    B.ShowHint := True;
    B.Tag := Index;
    B.Align := alRight;
    B.Left := 0;
    B.Font.Name := 'Segoe MDL2 Assets';
    B.Font.Height := -12;
    FCaptionButtons[Index] := B;
  end;

  function ActionButton(Parent: TWinControl; A: TDesktopAction; W: Integer;
    const ShortName: string = ''; Glyph: Word = 0; IconOnly: Boolean = False): TChromeButton;
  begin
    Result := ButtonAt(Self, Parent, ActionLabels[A], X, 5, W, nil, Glyph, IconOnly);
    Result.Action := FActions[A];
    if Parent = FRailNavigation then Result.OnEnter := @RevealRailControl;
    if ShortName <> '' then
    begin
      Result.Caption := ShortName;
      if not IconOnly then SafeAccessibleName(Result, ShortName);
    end;
    Result.Hint := ActionLabels[A];
    Result.ShowHint := True;
    Inc(X, W + 3);
  end;

  function PanelWidth(const Key: string; DefaultWidth, Minimum, Maximum: Integer): Integer;
  var
    Saved: Integer;
  begin
    Saved := FSettings.Data.Get(Key, 0);
    if Saved > 0 then
      DefaultWidth := MulDiv(Saved, 96, Max(1, FSettings.Data.Get('panel_ppi', Screen.PixelsPerInch)));
    Result := EnsureRange(DefaultWidth, Minimum, Maximum);
  end;

  function InspectorPage(const Title: string): TPanel;
  begin
    Result := AddPanel(Self, FInspectorPages, alClient, 0);
    SafeAccessibleName(Result, Title + ' panel');
    Result.Visible := False;
  end;

  procedure InspectorActions(Parent: TWinControl; const Actions: array of TDesktopAction);
  var
    A: TDesktopAction;
  begin
    Panel := AddPanel(Self, Parent, alBottom, 42);
    X := 6;
    for A in Actions do
      case A of
        daLayer: ActionButton(Panel, A, 141, 'Toggle visibility', IconLayer);
        daAttachment: ActionButton(Panel, A, 76, 'Save…');
        daOpenAttachment: ActionButton(Panel, A, 112, 'Save and open…');
        daDeleteComment: ActionButton(Panel, A, 80, 'Delete');
        daEditComment: ActionButton(Panel, A, 72, 'Edit…');
        daReply: ActionButton(Panel, A, 81, 'Reply…');
        daEditForm: ActionButton(Panel, A, 59, 'Fill…');
        daClearForm: ActionButton(Panel, A, 64, 'Clear');
        daFormProperties: ActionButton(Panel, A, 109, 'Properties…');
        daFormDelete: ActionButton(Panel, A, 72, 'Delete');
        else ActionButton(Panel, A, 106);
      end;
  end;

  procedure RailAction(A: TDesktopAction; Y: Integer; Glyph: Word);
  begin
    X := 8;
    Button := ActionButton(FRailNavigation, A, 36, '', Glyph, True);
    Button.Top := Y;
    Button.Height := 28;
  end;

begin
  DisableAlign;
  try
    FStatusBand := AddPanel(Self, Self, alBottom, 23);
    FStatusBand.Top := ClientHeight;
    FStatus := AddLabel(Self, FStatusBand, 'Ready', 13, 3);
    FStatus.Font.Height := -12;
    SafeAccessibleName(FStatus, 'Document status');

    FHeader := TCaptionBand.Create(Self);
    FHeader.Parent := Self;
    FHeader.Caption := '';
    FHeader.BevelOuter := bvNone;
    FHeader.ParentBackground := False;
    FHeader.Align := alTop;
    FHeader.Height := 38;
    FHeader.Top := 0;
    FHomeButton := ButtonAt(Self, FHeader, 'Home', 5, 4, 38, @ShowHome, IconHome, True);
    FHomeButton.Align := alLeft;
    FHomeButton.BorderSpacing.Around := 4;
    AddCaptionButton(0, 'Minimize window', UTF8String(''));
    AddCaptionButton(1, 'Maximize or restore window', UTF8String(''));
    AddCaptionButton(2, 'Close window', UTF8String(''));
    X := 0;
    FThemeButton := ActionButton(FHeader, daDark, 38, '', IconMoon, True);
    FThemeButton.Align := alRight;
    FThemeButton.Left := 0;
    FThemeButton.BorderSpacing.Around := 4;
    Button := ActionButton(FHeader, daPreferences, 38, '', IconSettings, True);
    Button.Align := alRight;
    Button.Left := 0;
    Button.BorderSpacing.Around := 4;
    FTabs := TDocumentStrip.Create(Self);
    FTabs.Parent := FHeader;
    FTabs.Align := alClient;
    FTabs.OnChange := @TabChange;
    FTabs.OnMouseUp := @TabMouse;
    FTabs.OnOpen := @OpenFromTab;
    FTabs.OnClose := @CloseFromTab;

    FBar := AddPanel(Self, Self, alTop, 42);
    FBar.Top := 44;
    FCompactMenu := ButtonAt(Self, FBar, 'Menu', 4, 4, 80, @ShowMenu, IconPanel);
    SetLength(FMenuButtons, Length(FMenuGroups));
    for I := 0 to High(FMenuGroups) do
    begin
      Button := ButtonAt(Self, FBar, StripHotkey(FMenu.Items[I].Caption), 0, 2, 55, @ShowMenu);
      Button.Tag := I;
      SafeAccessibleRole(Button, larMenuItem);
      FMenuButtons[I] := Button;
    end;
    FBarSeparator := AddPanel(Self, FBar, alNone, 1);
    FBarSeparator.SetBounds(102, 14, 1, 24);
    for Mode := Low(TToolMode) to High(TToolMode) do
    begin
      FModeButtons[Mode] := ButtonAt(Self, FBar, ModeLabels[Mode], ModeStarts[Mode], 4,
        ModeWidths[Mode], @ChooseMode);
      FModeButtons[Mode].Height := 38;
      FModeButtons[Mode].Style := cbMode;
      FModeButtons[Mode].Tag := Ord(Mode);
    end;
    FCommandsTray := AddPanel(Self, FBar, alNone, 0);
    X := 0;
    FPaletteButton := ActionButton(FCommandsTray, daPalette, 295, 'Find tools and commands', IconSearch);
    FPaletteButton.Style := cbOutline;
    FPaletteButton.ShortcutText := 'Ctrl+K';
    FInfoButton := ActionButton(FCommandsTray, daProperties, 33, '', pcchrome.IconInfo, True);
    FSaveButton := ActionButton(FCommandsTray, daSave, 33, '', IconSave, True);
    FSaveAsButton := ActionButton(FCommandsTray, daSaveAs, 89);
    FPrintButton := ActionButton(FCommandsTray, daPrint, 33, '', IconPrint, True);
    FBar.OnResize := @ResizeCommands;

    FFindBar := AddPanel(Self, Self, alTop, 43);
    FFindBar.Top := 96;
    AddLabel(Self, FFindBar, 'Find in document', 14, 13, True);
    FFind := TEdit.Create(Self);
    FFind.Parent := FFindBar;
    FFind.SetBounds(137, 8, 253, 28);
    SafeAccessibleName(FFind, 'Find in document');
    FFind.TextHint := 'Search this document';
    FFind.OnChange := @FindChanged;
    FFind.OnKeyDown := @FindKey;
    X := 397;
    ActionButton(FFindBar, daFindPrevious, 34, '', IconChevronUp, True);
    ActionButton(FFindBar, daFindNext, 34, '', IconChevronDown, True);
    ButtonAt(Self, FFindBar, 'Close find', X, 5, 34, @HideFind, IconClose, True);
    Inc(X, 42);
    FFindCaseButton := ButtonAt(Self, FFindBar, 'Match case', X, 6, 104, @FindOption);
    FFindCaseButton.Style := cbOutline;
    Inc(X, 111);
    FFindWordButton := ButtonAt(Self, FFindBar, 'Whole words', X, 6, 112, @FindOption);
    FFindWordButton.Style := cbOutline;
    FFindCount := AddLabel(Self, FFindBar, '', X + 123, 13);
    SafeAccessibleName(FFindCount, 'Search results');

    FReplaceBar := AddPanel(Self, Self, alTop, 43);
    FReplaceBar.Top := 139;
    AddLabel(Self, FReplaceBar, 'Replace with', 14, 13, True);
    FReplaceText := TEdit.Create(Self);
    FReplaceText.Parent := FReplaceBar;
    FReplaceText.SetBounds(137, 8, 253, 28);
    SafeAccessibleName(FReplaceText, 'Replace with');
    FReplaceText.OnKeyDown := @FindKey;
    FReplaceOne := ButtonAt(Self, FReplaceBar, 'Replace match', 397, 5, 125, @ReplaceFound);
    FReplaceOne.Style := cbOutline;
    FReplaceAll := ButtonAt(Self, FReplaceBar, 'Replace all', 530, 5, 111, @ReplaceFound);
    FReplaceAll.Style := cbOutline;

    FBody := AddPanel(Self, Self, alClient, 0);
    FTools := AddPanel(Self, FBody, alLeft, PanelWidth('tools_width', FirstToolsWidth, 150, 460));
    FTools.Constraints.MinWidth := 150;
    FTools.Constraints.MaxWidth := 460;
    FTools.Left := 0;
    Panel := AddPanel(Self, FTools, alTop, 50);
    FToolsBack := ButtonAt(Self, Panel, 'Back to all tools', 6, 6, 30, @GoBackTools);
    FToolsBack.Caption := '‹';
    FToolsBack.Font.Height := -24;
    FToolsBack.Visible := False;
    FToolsTitle := AddLabel(Self, Panel, 'All tools', 16, 12, True);
    FToolsTitle.Font.Height := -17;
    X := Panel.Width - 39;
    Button := ActionButton(Panel, daTools, 32, 'Close tools panel', IconClose, True);
    Button.Align := alRight;
    Button.BorderSpacing.Around := 7;
    FToolList := AddList(Self, FTools, 'Tools');
    FToolList.Style := lbOwnerDrawFixed;
    FToolList.ItemHeight := 30;
    FToolList.OnDrawItem := @PaintTool;
    FToolList.OnMouseUp := @ToolMouseUp;
    FToolList.OnKeyDown := @PageKey;
    FFillPanel := nil;
    FEditPanel := nil;
    FFillVersion := -1;

    FToolsSplit := TSplitter.Create(Self);
    FToolsSplit.Parent := FBody;
    FToolsSplit.Left := FTools.Width;
    FToolsSplit.Align := alLeft;
    FToolsSplit.Width := 2;
    FToolsSplit.MinSize := 150;
    SafeAccessibleName(FToolsSplit, 'Resize tools panel');

    FInspectorRail := AddPanel(Self, FBody, alRight, 52);
    FInspectorRail.Left := FBody.Width;
    FRailScroll := TScrollBox.Create(Self);
    FRailScroll.Parent := FInspectorRail;
    FRailScroll.Align := alClient;
    FRailScroll.BorderStyle := bsNone;
    FRailScroll.HorzScrollBar.Visible := False;
    SafeAccessibleName(FRailScroll, 'Navigation rail');
    FRailScroll.OnMouseWheel := @ScrollNavigationRail;
    FRailContent := AddPanel(Self, FRailScroll, alTop, 0);
    for Section := Low(TInspectorSection) to High(TInspectorSection) do
    begin
      FInspectorButtons[Section] := ButtonAt(Self, FRailContent, SectionLabels[Section],
        7, 9 + Ord(Section) * 41, 38, @ChooseInspector, SectionGlyphs[Section], True);
      FInspectorButtons[Section].Height := 36;
      FInspectorButtons[Section].Tag := Ord(Section);
      FInspectorButtons[Section].OnEnter := @RevealRailControl;
    end;
    FRailNavigation := AddPanel(Self, FRailContent, alBottom, 336);
    X := 4;
    Button := ActionButton(FRailNavigation, daPreviousView, 20);
    Button.SetBounds(4, 2, 20, 26);
    Button.Caption := '‹';
    Button := ActionButton(FRailNavigation, daNextView, 20);
    Button.SetBounds(27, 2, 20, 26);
    Button.Caption := '›';
    FPageBox := TEdit.Create(Self);
    FPageBox.Parent := FRailNavigation;
    FPageBox.Alignment := taCenter;
    FPageBox.SetBounds(7, 37, 38, 24);
    SafeAccessibleName(FPageBox, 'Go to page number or label');
    FPageBox.OnKeyDown := @PageKey;
    FPageBox.OnEnter := @RevealRailControl;
    FPageCount := AddLabel(Self, FRailNavigation, '', 6, 37);
    FPageCount.AutoSize := False;
    FPageCount.SetBounds(6, 65, 40, 17);
    FPageCount.Alignment := taCenter;
    FPageCount.Font.Height := -11;
    RailAction(daPrevious, 89, IconChevronUp);
    RailAction(daNext, 125, IconChevronDown);
    FZoomBox := TEdit.Create(Self);
    FZoomBox.Parent := FRailNavigation;
    FZoomBox.SetBounds(4, 152, 44, 25);
    FZoomBox.BorderStyle := bsNone;
    FZoomBox.Alignment := taCenter;
    FZoomBox.Font.Height := -12;
    SafeAccessibleName(FZoomBox, 'Zoom percentage');
    FZoomBox.OnKeyDown := @PageKey;
    FZoomBox.OnEnter := @RevealRailControl;
    Button := ButtonAt(Self, FRailNavigation, 'Page display', 8, 182, 36, @ShowPageLayouts,
      IconLayout, True);
    Button.Height := 28;
    Button.OnEnter := @RevealRailControl;
    RailAction(daViewRotate, 216, IconRotate);
    RailAction(daZoomIn, 254, IconZoomIn);
    RailAction(daZoomOut, 291, IconZoomOut);

    FContentArea := AddPanel(Self, FBody, alClient, 0);
    FInspector := AddPanel(Self, FContentArea, alRight, PanelWidth('inspector_width', FirstInspectorWidth, 180, 520));
    FInspector.Constraints.MinWidth := 180;
    FInspector.Constraints.MaxWidth := 520;
    FInspector.Left := FContentArea.ClientWidth;
    FInspectorSplit := TSplitter.Create(Self);
    FInspectorSplit.Parent := FContentArea;
    FInspectorSplit.Left := FInspector.Left - 4;
    FInspectorSplit.Align := alRight;
    FInspectorSplit.Width := 2;
    FInspectorSplit.MinSize := 180;
    SafeAccessibleName(FInspectorSplit, 'Resize inspector panel');
    FInspectorHeader := AddPanel(Self, FInspector, alTop, 46);
    FInspectorTitle := AddLabel(Self, FInspectorHeader, 'Pages', 15, 13, True);
    FInspectorTitle.Font.Height := -17;
    FCommentCount := AddLabel(Self, FInspectorHeader, '', 115, 13);
    SafeAccessibleName(FCommentCount, 'Number of comment threads');
    FCommentCount.Visible := False;
    X := FInspectorHeader.Width - 39;
    Button := ActionButton(FInspectorHeader, daInspector, 32, 'Close inspector panel', IconClose, True);
    Button.Align := alRight;
    Button.BorderSpacing.Around := 7;
    FInspectorPages := AddPanel(Self, FInspector, alClient, 0);

    FPageTab := InspectorPage('Pages');
    Buttons := AddPanel(Self, FPageTab, alTop, 36);
    AddLabel(Self, Buttons, 'Thumbnail size', 13, 9);
    ButtonAt(Self, Buttons, 'Smaller thumbnails', 124, 1, 34, @SmallerThumbnails, IconZoomOut, True);
    ButtonAt(Self, Buttons, 'Larger thumbnails', 163, 1, 34, @LargerThumbnails, IconZoomIn, True);
    FThumbs := TPageGrid.Create(Self);
    FThumbs.Parent := FPageTab;
    FThumbs.Align := alClient;
    FThumbs.BorderStyle := bsNone;
    FThumbs.SingleColumn := True;
    FThumbs.OnPage := @PageChanged;
    FThumbs.PopupMenu := FPageMenu;

    FOutlineTab := InspectorPage('Bookmarks');
    FOutlineFind := TEdit.Create(Self);
    FOutlineFind.Parent := FOutlineTab;
    FOutlineFind.Align := alTop;
    FOutlineFind.BorderSpacing.Around := 10;
    FOutlineFind.TextHint := 'Search bookmarks';
    FOutlineFind.BorderSpacing.Bottom := 6;
    SafeAccessibleName(FOutlineFind, 'Search bookmarks');
    FOutlineFind.OnChange := @OutlineChanged;
    FOutlineFind.OnKeyDown := @FindKey;
    FBookmarkTree := TBookmarkTree.Create(Self);
    FBookmarkTree.Parent := FOutlineTab;
    FBookmarkTree.Align := alClient;
    FBookmarkTree.ReadOnly := True;
    FBookmarkTree.BorderStyle := bsNone;
    SafeAccessibleName(FBookmarkTree, 'Document bookmarks');
    FBookmarkTree.OnActivateRow := @OpenBookmark;
    SafeAccessibleRole(FBookmarkTree, larTreeView);
    FBookmarkTree.OnExpanded := @BookmarkExpansion;
    FBookmarkTree.OnCollapsed := @BookmarkExpansion;
    FBookmarkTree.OnKeyDown := @PageKey;
    FOutlineEmpty := AddLabel(Self, FOutlineTab, '', 12, 12);
    FOutlineEmpty.Align := alTop;
    FOutlineEmpty.BorderSpacing.Around := 12;
    FOutlineEmpty.WordWrap := True;
    FOutlineEmpty.Visible := False;
    FOutlineFind.Top := 0;

    FCommentTab := InspectorPage('Comments');
    InspectorActions(FCommentTab, [daReply, daEditComment, daDeleteComment]);
    Panel := AddPanel(Self, FCommentTab, alTop, 40);
    Button := ButtonAt(Self, Panel, '…', 0, 0, 32, @ShowReviewMenu);
    Button.Align := alRight;
    Button.BorderSpacing.Around := 5;
    SafeAccessibleName(Button, 'More comment actions');
    Button.Hint := 'More comment actions';
    Button.ShowHint := True;
    FCommentFind := TEdit.Create(Self);
    FCommentFind.Parent := Panel;
    FCommentFind.Align := alClient;
    FCommentFind.BorderSpacing.Around := 6;
    FCommentFind.TextHint := 'Search comments';
    SafeAccessibleName(FCommentFind, 'Search comments');
    FCommentFind.OnChange := @CommentFindChanged;
    FCommentFind.OnKeyDown := @FindKey;
    FCommentList := TReviewList.Create(Self);
    FCommentList.Parent := FCommentTab;
    SafeAccessibleName(FCommentList, 'Document comment threads');
    SafeAccessibleDescription(FCommentList, 'Select a comment to go to its page.');
    FCommentList.Align := alClient;
    FCommentList.BorderSpacing.Left := 8;
    FCommentList.BorderSpacing.Right := 8;
    FCommentList.OnClick := @JumpToComment;
    FCommentList.OnKeyDown := @PageKey;
    FCommentList.PopupMenu := FReviewMenu;

    FFormTab := InspectorPage('Fields');
    InspectorActions(FFormTab, [daEditForm, daClearForm, daFormProperties, daFormDelete]);
    FFields := AddList(Self, FFormTab, 'Form fields on this page');
    FFields.OnDblClick := @EditFieldEvent;
    FFields.OnClick := @DelayInspector;
    FFields.OnKeyDown := @PageKey;

    FLayerTab := InspectorPage('Layers');
    InspectorActions(FLayerTab, [daLayer]);
    FLayers := AddList(Self, FLayerTab, 'Optional content layers');
    FLayers.OnDblClick := @ToggleLayerEvent;
    FLayers.OnClick := @DelayInspector;
    FLayers.OnKeyDown := @PageKey;

    FAttachmentTab := InspectorPage('Attachments');
    InspectorActions(FAttachmentTab, [daAttachment, daOpenAttachment]);
    FAttachments := AddList(Self, FAttachmentTab, 'Document attachments');
    FAttachments.OnDblClick := @AttachmentEvent;
    FAttachments.OnClick := @DelayInspector;
    FAttachments.OnKeyDown := @PageKey;
    FInspectorActive := FPageTab;
    FPageTab.Visible := True;

    FReader := AddPanel(Self, FContentArea, alClient, 0);
    FFormBand := AddPanel(Self, FReader, alTop, 47);
    FFormBand.Top := 0;
    FNoticeIcon := ButtonAt(Self, FFormBand, 'Form fields', 6, 1, 27, @ToggleFieldHighlight, IconField, True);
    FFormNotice := AddLabel(Self, FFormBand, '', 37, 8);
    FFormNotice.AutoSize := False;
    FFormNotice.WordWrap := True;
    FFormNotice.Anchors := [akLeft, akTop, akRight];
    FFormNotice.Width := Max(50, FFormBand.ClientWidth - 80);
    FFormNotice.Height := 38;
    X := 10;
    FUnlockButton := ActionButton(FFormBand, daUnlock, 84, 'Unlock…');
    FUnlockButton.Style := cbOutline;
    FSecurityButton := ActionButton(FFormBand, daSecurityInfo, 140);
    FSecurityButton.Style := cbOutline;
    FHideSecuredButton := ButtonAt(Self, FFormBand, 'Don''t show again', 0, 6, 143, @HideSecuredNotice);
    FHideSecuredButton.Style := cbPrimary;
    Button := ButtonAt(Self, FFormBand, 'Dismiss document notice', 145, 6, 30, @DismissFormNotice, IconClose, True);
    Button.Align := alRight;
    Button.BorderSpacing.Around := 6;
    FHighlightButton := ButtonAt(Self, FFormBand, 'Highlight fields', 0, 6, 130, @ToggleFieldHighlight);
    FHighlightButton.Left := X;
    FHighlightButton.Style := cbPill;
    FHighlightButton.BorderSpacing.Around := 7;
    FFormBand.OnResize := @LayoutNotice;
    FFormBand.Visible := False;
    FOrganizerBar := AddPanel(Self, FReader, alTop, 42);
    FOrganizerBar.Top := 48;
    X := 8;
    ActionButton(FOrganizerBar, daMoveEarlier, 62, 'Earlier');
    ActionButton(FOrganizerBar, daMoveLater, 55, 'Later');
    ActionButton(FOrganizerBar, daRotatePages, 67, 'Rotate');
    ActionButton(FOrganizerBar, daDeletePages, 62, 'Delete');
    ActionButton(FOrganizerBar, daInsertBlank, 86, 'Insert blank');
    ActionButton(FOrganizerBar, daInsertPdf, 83, 'Insert PDF');
    ActionButton(FOrganizerBar, daExtract, 65, 'Extract');
    ActionButton(FOrganizerBar, daSplit, 57, 'Split');

    FViewer := TPageView.Create(Self);
    FViewer.ScrollSpeed := TScrollSpeed(EnsureRange(FSettings.Data.Get('scroll_speed', Ord(ssNormal)),
      Ord(Low(TScrollSpeed)), Ord(High(TScrollSpeed))));
    FViewer.ScrollAnimation := TScrollAnimation(EnsureRange(FSettings.Data.Get('scroll_animation', Ord(saSystem)),
      Ord(Low(TScrollAnimation)), Ord(High(TScrollAnimation))));
    FViewer.PageGaps := FSettings.Data.Get('page_gaps', True);
    FViewer.Parent := FReader;
    SafeAccessibleName(FViewer, 'PDF page view');
    SafeAccessibleDescription(FViewer, 'Use Page Up and Page Down to move between pages.');
    FViewer.Align := alClient;
    FViewer.Font.Assign(Font);
    FViewer.OnPage := @PageChanged;
    FViewer.OnNavigate := @ViewerNavigate;
    FViewer.OnActivate := @ViewerActivate;
    FViewer.OnMarkup := @ViewerMarkup;
    FViewer.OnArtwork := @ViewerArtwork;
    FViewer.OnFillSelection := @ViewerFillSelection;
    FViewer.OnArtworkMenu := @ViewerArtworkMenu;
    FViewer.OnEditText := @ViewerEditText;
    FArtworkMenu := TPopupMenu.Create(Self);
    FViewer.OnError := @ViewerError;

    FQuickTools := TQuickToolbar.Create(Self);
    FQuickTools.Parent := FReader;
    SafeAccessibleName(FQuickTools, 'Quick tools');
    FQuickTools.OnChanged := @SaveToolbar;
    FReader.OnResize := @LayoutToolbar;
    FInlineText := TInlineTextEditor.Create(Self);
    FInlineText.Parent := FReader;
    SafeAccessibleName(FInlineText, 'Edit page text');
    FInlineText.Align := alBottom;
    FInlineText.OnCommit := @InlineTextCommit;
    FInlineText.OnEnd := @InlineTextEnded;
    FInlineText.Visible := False;
    FInlineText.UseTheme(FTheme);

    FGrid := TPageGrid.Create(Self);
    FGrid.Parent := FReader;
    SafeAccessibleName(FGrid, 'Page thumbnails');
    SafeAccessibleDescription(FGrid, 'Use arrows to move. Hold Shift to select a range, or use Control and Space to toggle a page.');
    FGrid.Align := alClient;
    FGrid.BorderStyle := bsNone;
    FGrid.OnPage := @PageChanged;
    FGrid.OnDrop := @GridPageDrop;
    FGrid.PopupMenu := FPageMenu;
    SafeAccessibleName(FGrid, 'Organize pages grid');
    FGrid.Visible := False;

    FHome := AddPanel(Self, FReader, alClient, 0);
    SafeAccessibleName(FHome, 'Home');
    FHome.BorderSpacing.Left := 41;
    FHome.BorderSpacing.Right := 40;
    FHome.BorderSpacing.Top := 32;
    FHomeGreeting := AddPanel(Self, FHome, alTop, 80);
    AddLabel(Self, FHomeGreeting, 'Welcome to PdfCraft-Pas', 0, 0, True).Font.Height := -28;
    FHomeHint := AddLabel(Self, FHomeGreeting, 'Drop PDF, image or Office files here to open them.', 0, 39);
    FStartCard := AddPanel(Self, FHome, alTop, 125, True);
    FStartCard.Top := 80;
    FStartCard.BorderSpacing.Bottom := 32;
    AddLabel(Self, FStartCard, 'Start with a file', 19, 14, True).Font.Height := -17;
    FStartHint := AddLabel(Self, FStartCard, 'Images open as new PDFs. Office import uses LibreOffice.', 19, 42);
    X := 19;
    Button := ActionButton(FStartCard, daOpen, 109, 'Open file', IconOpen);
    Button.SetBounds(19, 76, 109, 32);
    Button.Style := cbPrimary;
    FStartButtons[0] := Button;
    X := 141;
    Button := ActionButton(FStartCard, daNew, 154, 'New blank PDF', IconCreate);
    Button.Top := 76;
    Button.Height := 32;
    Button.Style := cbPill;
    FStartButtons[1] := Button;
    X := 307;
    Button := ActionButton(FStartCard, daCombine, 164, 'Combine files', IconPages);
    Button.Top := 76;
    Button.Height := 32;
    Button.Style := cbPill;
    FStartButtons[2] := Button;
    Button := ActionButton(FStartCard, daCompare, 148, 'Compare files', IconCompare);
    Button.Top := 76;
    Button.Height := 32;
    Button.Style := cbPill;
    FStartButtons[3] := Button;
    FStartCard.OnResize := @ResizeHomeStart;
    FHomeCard := AddPanel(Self, FHome, alTop, 326, True);
    FHomeCard.Top := 237;
    AddLabel(Self, FHomeCard, 'Recommended tools', 20, 18, True).Font.Height := -17;
    for I := 0 to High(FHomeCards) do
    begin
      X := I * 180 + 16;
      if HomeCards[I] = daOpen then
        FHomeCards[I] := ButtonAt(Self, FHomeCard, 'Open file', X, 50, 170, @OpenFromTab, IconOpen)
      else
        FHomeCards[I] := ButtonAt(Self, FHomeCard, ToolLabel(HomeCards[I], tmAll), X, 50, 170,
          @SelectHomeTool, ToolGlyph(HomeCards[I]));
      FHomeCards[I].Style := cbCard;
      if HomeCards[I] = daOpen then FHomeCards[I].Style := cbTile;
      FHomeCards[I].Detail := HomeCardDetails[I];
      FHomeCards[I].Tag := Ord(HomeCards[I]);
    end;
    FHomeCard.OnResize := @ResizeHomeTools;
    FRecentPanel := AddPanel(Self, FHome, alClient, 0);
    FRecentHeader := AddPanel(Self, FRecentPanel, alTop, 54);
    AddLabel(Self, FRecentHeader, 'Recent files', 0, 34, True).Font.Height := -18;
    FRecentList := AddList(Self, FRecentPanel, 'Recent files');
    FRecentList.Style := lbOwnerDrawFixed;
    FRecentList.ItemHeight := 47;
    FRecentList.BorderSpacing.Around := 0;
    FRecentList.OnDrawItem := @PaintRecent;
    FRecentList.OnDblClick := @OpenRecent;
    FRecentList.OnKeyDown := @PageKey;
    FRecentEmpty := AddLabel(Self, FRecentPanel, 'No recent files', 0, 64);

    FUpdateTimer := TTimer.Create(Self);
    FUpdateTimer.Interval := 90;
    FUpdateTimer.OnTimer := @DelayInspector;
    FUpdateTimer.Enabled := True;
    FAutoSave := TTimer.Create(Self);
    FAutoSave.Interval := 60000;
    FAutoSave.OnTimer := @AutoSaveTick;
    FAutoSave.Enabled := True;
    FWatchTimer := TTimer.Create(Self);
    FWatchTimer.Interval := 2000;
    FWatchTimer.OnTimer := @WatchFileTick;
    FWatchTimer.Enabled := True;
  finally
    EnableAlign;
  end;
end;

procedure TMainWindow.RememberPanelWidth(Sender: TObject);
begin
  if Sender = FToolsSplit then FPreferredTools := ScaleFormTo96(FTools.Width)
  else FPreferredInspector := ScaleFormTo96(FInspector.Width);
end;

procedure TMainWindow.ApplyPanelDocking;
var
  ToolsSide, RailSide: TAlign;
  ToolsEdge: Integer;

  procedure DockPanel(Panel: TPanel; Divider: TSplitter; Side: TAlign; Edge: Integer);
  begin
    Panel.Align := Side;
    Divider.Align := Side;
    if Side = alLeft then
    begin
      Panel.Left := Edge;
      Divider.Left := Edge + Panel.Width;
    end
    else
    begin
      Panel.Left := Edge - Panel.Width;
      Divider.Left := Panel.Left - Divider.Width;
    end;
  end;

begin
  ToolsSide := alLeft;
  if FSettings.Data.Get('tools_side', 0) = 1 then ToolsSide := alRight;
  RailSide := alRight;
  if FSettings.Data.Get('rail_side', 1) = 0 then RailSide := alLeft;
  FBody.DisableAlign;
  FContentArea.DisableAlign;
  try
    FInspectorRail.Align := RailSide;
    if RailSide = alLeft then FInspectorRail.Left := 0
    else FInspectorRail.Left := FBody.ClientWidth - FInspectorRail.Width;
    if ToolsSide = alLeft then
    begin
      ToolsEdge := 0;
      if ToolsSide = RailSide then Inc(ToolsEdge, FInspectorRail.Width);
    end
    else
    begin
      ToolsEdge := FBody.ClientWidth;
      if ToolsSide = RailSide then Dec(ToolsEdge, FInspectorRail.Width);
    end;
    DockPanel(FTools, FToolsSplit, ToolsSide, ToolsEdge);
    if RailSide = alLeft then DockPanel(FInspector, FInspectorSplit, RailSide, 0)
    else DockPanel(FInspector, FInspectorSplit, RailSide, FContentArea.ClientWidth);
  finally
    FContentArea.EnableAlign;
    FBody.EnableAlign;
  end;
end;

procedure TMainWindow.FitSidePanels(Sender: TObject);
var
  Available, ToolsWidth, InspectorWidth: Integer;
begin
  if (FPreferredTools <= 0) or (FPreferredInspector <= 0) then Exit;
  ToolsWidth := FPreferredTools;
  InspectorWidth := FPreferredInspector;
  // Keep a readable document column whenever either rail is open. The pure
  // sizing rule also clamps a panel restored from an oversized old profile.
  if FTools.Visible or FInspector.Visible then
  begin
    Available := ScaleFormTo96(FBody.ClientWidth - FInspectorRail.Width);
    FitWorkbenchPanels(Available, ToolsWidth, InspectorWidth, 182, 200, 360,
      FTools.Visible, FInspector.Visible, ToolsWidth, InspectorWidth);
  end;
  FTools.Width := Scale96ToForm(ToolsWidth);
  FInspector.Width := Scale96ToForm(InspectorWidth);
end;

procedure TMainWindow.FitNavigationRail(Sender: TObject);
var
  MinimumHeight, WidthAtDpi: Integer;
begin
  MinimumHeight := FInspectorButtons[High(TInspectorSection)].BoundsRect.Bottom +
    Scale96ToForm(8) + FRailNavigation.Height;
  WidthAtDpi := Scale96ToForm(52);
  if FInspectorRail.ClientHeight < MinimumHeight then
    Inc(WidthAtDpi, Win32Int.GetSystemMetricsForDpi(SM_CXVSCROLL, PixelsPerInch));
  FInspectorRail.Width := WidthAtDpi;
  FRailContent.Height := Max(FInspectorRail.ClientHeight, MinimumHeight);
  FRailScroll.VertScrollBar.Position := EnsureRange(FRailScroll.VertScrollBar.Position,
    0, Max(0, FRailScroll.VertScrollBar.Range - FRailScroll.VertScrollBar.Page));
end;

procedure TMainWindow.RevealRailControl(Sender: TObject);
begin
  FRailScroll.ScrollInView(TControl(Sender));
end;

procedure TMainWindow.ScrollNavigationRail(Sender: TObject; Shift: TShiftState;
  WheelDelta: Integer; MousePos: TPoint; var Handled: Boolean);
var
  Steps: Integer;
begin
  Handled := True;
  if not FRailScroll.VertScrollBar.Visible then
  begin
    FRailWheelRemainder := 0;
    Exit;
  end;
  Inc(FRailWheelRemainder, WheelDelta);
  Steps := FRailWheelRemainder div WHEEL_DELTA;
  FRailWheelRemainder := FRailWheelRemainder mod WHEEL_DELTA;
  if Steps <> 0 then FRailScroll.VertScrollBar.Position :=
    FRailScroll.VertScrollBar.Position - Steps * Scale96ToForm(41);
end;

procedure TMainWindow.LayoutNotice(Sender: TObject);
var
  TextArea: TRect;
  X, Y, Gap, RowHeight, Available: Integer;
  Value: UnicodeString;
  B: TChromeButton;
begin
  if (FHighlightButton = nil) or (FFormNotice.Caption = '') then Exit;
  Gap := Scale96ToForm(6);
  Available := FFormBand.ClientWidth - Scale96ToForm(42);
  FFormNotice.Width := Max(Scale96ToForm(36), Available - FFormNotice.Left);
  Canvas.Font.Assign(FFormNotice.Font);
  Value := UTF8Decode(FFormNotice.Caption);
  TextArea := Types.Rect(0, 0, FFormNotice.Width, 0);
  Windows.DrawTextW(Canvas.Handle, PWideChar(Value), Length(Value), TextArea,
    DT_CALCRECT or DT_WORDBREAK or DT_NOPREFIX);
  FFormNotice.Height := Max(Scale96ToForm(20), TextArea.Height);
  RowHeight := Scale96ToForm(32);
  Y := FFormNotice.Top + FFormNotice.Height + Gap;
  X := Scale96ToForm(10);
  for B in TChromeButtonArray.Create(FHideSecuredButton, FUnlockButton, FSecurityButton, FHighlightButton) do
    if B.Visible then
    begin
      if (X > Scale96ToForm(10)) and (X + B.Width > FFormBand.ClientWidth - Gap) then
      begin
        X := Scale96ToForm(10);
        Inc(Y, RowHeight + Gap);
      end;
      B.SetBounds(X, Y, B.Width, RowHeight);
      Inc(X, B.Width + Gap);
    end;
  FFormBand.Height := Max(Scale96ToForm(72), Y + RowHeight + Gap);
  LayoutToolbar(Self);
end;

procedure TMainWindow.ResizeCommands(Sender: TObject);
var
  I, X, Tray, TrayStart, SearchWidth, MenuWidth: Integer;
  Mode: TToolMode;
  Wide: Boolean;
begin
  if (FPrintButton = nil) or (Length(FMenuButtons) = 0) then Exit;
  X := Scale96ToForm(4);
  MenuWidth := 0;
  Canvas.Font.Assign(Font);
  for I := 0 to High(FMenuButtons) do
  begin
    FMenuButtons[I].Width := Canvas.TextWidth(FMenuButtons[I].Caption) + Scale96ToForm(18);
    Inc(MenuWidth, FMenuButtons[I].Width);
  end;
  Wide := FBar.ClientWidth >= MenuWidth + Scale96ToForm(530);
  FCompactMenu.Visible := not Wide;
  for I := 0 to High(FMenuButtons) do
  begin
    FMenuButtons[I].Visible := Wide;
    if Wide then
    begin
      FMenuButtons[I].SetBounds(X, Scale96ToForm(2), FMenuButtons[I].Width, Scale96ToForm(36));
      Inc(X, FMenuButtons[I].Width);
    end;
  end;
  if not Wide then Inc(X, FCompactMenu.Width);
  FBarSeparator.Left := X;
  Inc(X, Scale96ToForm(8));
  for Mode := Low(TToolMode) to High(TToolMode) do
  begin
    FModeButtons[Mode].Visible := Mode <> tmRead;
    if Mode = tmRead then Continue;
    FModeButtons[Mode].SetBounds(X, 0, Scale96ToForm(ModeWidths[Mode]), FBar.ClientHeight);
    Inc(X, FModeButtons[Mode].Width);
  end;
  Tray := FBar.ClientWidth - X - Scale96ToForm(12);
  TrayStart := X + Scale96ToForm(12);
  if Tray >= Scale96ToForm(510) then
  begin
    Inc(TrayStart, Scale96ToForm(24));
    Dec(Tray, Scale96ToForm(24));
  end;
  FSaveAsButton.Visible := Tray >= Scale96ToForm(300);
  SearchWidth := Tray - Scale96ToForm(130);
  if FSaveAsButton.Visible then Dec(SearchWidth, Scale96ToForm(90));
  FPaletteButton.IconOnly := SearchWidth < Scale96ToForm(200);
  if FPaletteButton.IconOnly then
  begin
    FPaletteButton.Style := cbPlain;
    SearchWidth := Scale96ToForm(34);
  end
  else
  begin
    FPaletteButton.Style := cbOutline;
    SearchWidth := Min(Canvas.TextWidth(FPaletteButton.Caption) + Canvas.TextWidth(FPaletteButton.ShortcutText) +
      Scale96ToForm(56), SearchWidth);
  end;
  X := 0;
  FPaletteButton.SetBounds(X, Scale96ToForm(4), SearchWidth, Scale96ToForm(34));
  X := SearchWidth + Scale96ToForm(6);
  FInfoButton.Left := X;
  FSaveButton.Left := X + FInfoButton.Width + Scale96ToForm(4);
  X := FSaveButton.Left + FSaveButton.Width + Scale96ToForm(4);
  if FSaveAsButton.Visible then
  begin
    FSaveAsButton.Left := X;
    Inc(X, FSaveAsButton.Width + Scale96ToForm(4));
  end;
  FPrintButton.Left := X;
  FCommandsTray.SetBounds(TrayStart, 0, X + FPrintButton.Width, FBar.ClientHeight);
end;

procedure TMainWindow.LayoutToolbar(Sender: TObject);
var
  X, Y: Integer;
begin
  if (FQuickTools = nil) or not FQuickTools.Visible then Exit;
  X := Scale96ToForm(11);
  Y := Scale96ToForm(10);
  if FFormBand.Visible then Inc(Y, FFormBand.Height);
  FQuickTools.PositionAt(X, Y, Max(0, FReader.ClientHeight - Y - Scale96ToForm(6)),
    FReader.ClientWidth - X);
end;

procedure TMainWindow.LoadToolbar;
var
  Commands: TToolbarCommands;
  Fixed, Pinned: TIntArray;
  A: TDesktopAction;
  Seen: array[TDesktopAction] of Boolean;
  Entry, Saved: TJSONData;
  I, Id: Integer;
begin
  SetLength(Commands, Ord(High(TDesktopAction)) + 1);
  for A := Low(TDesktopAction) to High(TDesktopAction) do
  begin
    if A = daEditToolbar then Continue;
    Id := Ord(A);
    Commands[Id].Action := FActions[A];
    Commands[Id].Id := ActionIds[A];
    Commands[Id].LabelText := ActionLabels[A];
    Commands[Id].Section := PaletteSection(A);
    if FActions[A].ShortCut <> 0 then Commands[Id].Shortcut := ShortCutToText(FActions[A].ShortCut);
    Commands[Id].Glyph := ToolGlyph(A);
  end;
  Fixed := TIntArray.Create(Ord(daSelect), Ord(daHand), Ord(daCrop), Ord(daNote),
    Ord(daHighlight), Ord(daInk), Ord(daTypedSignature));
  Commands[Ord(daNote)].Alternatives := TIntArray.Create(Ord(daNote), Ord(daTextBox));
  Commands[Ord(daHighlight)].Alternatives := TIntArray.Create(Ord(daHighlight), Ord(daFreehandHighlight),
    Ord(daUnderline), Ord(daStrikeout));
  Commands[Ord(daInk)].Alternatives := TIntArray.Create(Ord(daInk), Ord(daLine), Ord(daSquare), Ord(daCircle));
  Commands[Ord(daTypedSignature)].Alternatives := TIntArray.Create(Ord(daTypedSignature), Ord(daFillInitials),
    Ord(daFillText), Ord(daFillDate), Ord(daFillCheck), Ord(daFillCross), Ord(daFillDot), Ord(daFillLine));
  FillChar(Seen, SizeOf(Seen), 0);
  for Id in Fixed do Seen[TDesktopAction(Id)] := Length(Commands[Id].Alternatives) = 0;
  Pinned := nil;
  Saved := FSettings.Data.Find('toolbar_tools');
  if (Saved <> nil) and (Saved.JSONType = jtArray) then
    for I := 0 to Saved.Count - 1 do
    begin
      Entry := Saved.Items[I];
      if Entry.JSONType <> jtString then Continue;
      for Id := 0 to High(Commands) do
        if (Commands[Id].Action <> nil) and (Commands[Id].Id = Entry.AsString) then
        begin
          if Seen[TDesktopAction(Id)] then Break;
          Seen[TDesktopAction(Id)] := True;
          Insert(Id, Pinned, Length(Pinned));
          Break;
        end;
    end;
  FQuickTools.Initialize(Commands, Fixed, Pinned);
end;

procedure TMainWindow.SaveToolbar(Sender: TObject);
var
  Id: Integer;
  Tools: TJSONArray;
begin
  Tools := TJSONArray.Create;
  for Id in FQuickTools.Pinned do Tools.Add(ActionIds[TDesktopAction(Id)]);
  FSettings.Data.Arrays['toolbar_tools'] := Tools;
  try
    FSettings.Save;
  except
    on E: Exception do ViewerError(Self, E.Message);
  end;
end;

procedure TMainWindow.ApplyThemePreference;
begin
  case FSettings.Data.Get('theme', 'system') of
    'dark': FDark := True;
    'light': FDark := False;
    else
      with TRegistry.Create(KEY_READ) do
      try
        RootKey := HKEY_CURRENT_USER;
        FDark := OpenKeyReadOnly('Software\Microsoft\Windows\CurrentVersion\Themes\Personalize') and
          ValueExists('AppsUseLightTheme') and (ReadInteger('AppsUseLightTheme') = 0);
      finally
        Free;
      end;
  end;
end;

procedure TMainWindow.ShowPreferences;
var
  Current, Defaults, Changes: TJSONObject;
  I: Integer;
begin
  Defaults := DefaultDesktopPreferences;
  Current := TJSONObject(FSettings.Data.Clone);
  Changes := nil;
  try
    Current.Booleans['tools_open'] := FToolsShown;
    Current.Booleans['inspector_open'] := FInspectorShown;
    Current.Integers['layout'] := Ord(FDefaultLayout);
    Current.Integers['scroll_speed'] := Ord(FViewer.ScrollSpeed);
    if not EditPreferences(Self, FTheme, Current, Defaults, Changes) then Exit;
    if Changes.Count = 0 then Exit;
    for I := 0 to Changes.Count - 1 do
      FSettings.Data.Elements[Changes.Names[I]] := Changes.Items[I].Clone;
    FToolsShown := FSettings.Data.Get('tools_open', True);
    FInspectorShown := FSettings.Data.Get('inspector_open', True);
    if (Changes.Find('tools_side') <> nil) or (Changes.Find('rail_side') <> nil) then ApplyPanelDocking;
    ApplyDocumentPreferences(Changes);
    if (Changes.Find('fill_date_format') <> nil) or (Changes.Find('fill_date_language') <> nil) then
      FFillPanel.ReloadDateSettings(FSettings.Data);
    ApplyThemePreference;
    if (Changes.Find('system_title_bar') <> nil) and HandleAllocated then RecreateWnd(Self);
    SetTheme;
    RefreshRecent;
    UpdateDocumentNotice;
    ChangeVisibility;
    SaveSettings;
  finally
    Changes.Free;
    Current.Free;
    Defaults.Free;
  end;
end;

function TMainWindow.DefaultDocumentZoom: Double;
begin
  case FSettings.Data.Get('default_zoom', 0) of
    1: Result := 0;
    2: Result := -2;
    3: Result := 1;
    4: Result := EnsureRange(FSettings.Data.Get('custom_zoom', 100), 5, 3200) / 100;
    else Result := -1;
  end;
end;

procedure TMainWindow.ApplyDocumentPreferences(Changes: TJSONObject);
var
  I: Integer;
  SetLayout, SetZoom: Boolean;
begin
  FDefaultLayout := TViewLayout(EnsureRange(FSettings.Data.Get('layout', Ord(FDefaultLayout)),
    Ord(Low(TViewLayout)), Ord(High(TViewLayout))));
  FViewer.ScrollSpeed := TScrollSpeed(EnsureRange(FSettings.Data.Get('scroll_speed', Ord(FViewer.ScrollSpeed)),
    Ord(Low(TScrollSpeed)), Ord(High(TScrollSpeed))));
  FViewer.ScrollAnimation := TScrollAnimation(EnsureRange(FSettings.Data.Get('scroll_animation', Ord(saSystem)),
    Ord(Low(TScrollAnimation)), Ord(High(TScrollAnimation))));
  FViewer.PageGaps := FSettings.Data.Get('page_gaps', True);
  SetLayout := (Changes.Find('layout') <> nil) or Changes.Get('always_default_view', False);
  SetZoom := (Changes.Find('default_zoom') <> nil) or Changes.Get('always_default_view', False) or
    ((Changes.Find('custom_zoom') <> nil) and (FSettings.Data.Get('default_zoom', 0) = 4));
  for I := 0 to FViews.Count - 1 do
  begin
    if SetLayout then ViewAt(I).Layout := FDefaultLayout;
    if SetZoom then ViewAt(I).Zoom := DefaultDocumentZoom;
    if Changes.Find('highlight_fields') <> nil then
      ViewAt(I).HighlightFields := Changes.Booleans['highlight_fields'];
  end;
  if FView = nil then Exit;
  if FScreenMode <> smPresentation then
  begin
    if SetLayout then FViewer.Layout := FView.Layout;
    if SetZoom then FViewer.Zoom := FView.Zoom;
  end;
  FViewer.HighlightFields := FView.HighlightFields;
end;

procedure TMainWindow.ApplyViewerDisplay(View: TDocumentView);
var
  Fill: Boolean;
  Layout: TViewLayout;
  Zoom: Double;
begin
  Fill := (FScreenMode = smPresentation) and FPresentationFill;
  FViewer.PresentationFill := Fill;
  if View = nil then Exit;
  Layout := View.Layout;
  Zoom := View.Zoom;
  if Fill then
  begin
    case Layout of
      vlContinuous: Layout := vlSingle;
      vlTwoUpContinuous: Layout := vlTwoUp;
      vlTwoUpContinuousCover: Layout := vlTwoUpCover;
    end;
    Zoom := -1;
  end;
  FViewer.Layout := Layout;
  FViewer.Zoom := Zoom;
end;

procedure TMainWindow.ToggleScreenMode(Mode: TDesktopScreenMode);
var
  Prior: TDesktopScreenMode;
  FullBounds: TRect;
  WasChanging, KeepAnchor: Boolean;
  Anchor: Double;
begin
  Prior := FScreenMode;
  if Mode = Prior then Mode := smWindowed;
  RememberView;
  if Mode = smPresentation then
  begin
    FPresentationFill := FSettings.Data.Get('full_screen_fill', True);
    FToolBeforePresentation := FViewer.Mode;
    FViewer.Mode := 'select';
    FViewer.ClearSelection;
  end
  else if Prior = smPresentation then FViewer.Mode := FToolBeforePresentation;
  if Prior = smPresentation then
  begin
    if FView <> nil then FView.Page := FViewer.Page;
    Anchor := FViewer.PageScrollFraction;
  end;
  KeepAnchor := ((Mode = smPresentation) or (Prior = smPresentation)) and not FPresentationFill;
  if Prior <> smPresentation then Anchor := FViewer.PageScrollFraction;
  FScreenMode := Mode;
  WasChanging := FChanging;
  FChanging := True;
  try
    if Prior = smWindowed then
    begin
      FNormalState := WindowState;
      if WindowState = wsNormal then FNormalBounds := BoundsRect
      else FNormalBounds := Types.Bounds(RestoredLeft, RestoredTop, RestoredWidth, RestoredHeight);
      FullBounds := Monitor.BoundsRect;
      WindowState := wsNormal;
      BorderStyle := bsNone;
      BoundsRect := FullBounds;
    end
    else if Mode = smWindowed then
    begin
      BorderStyle := bsSizeable;
      BoundsRect := FNormalBounds;
      WindowState := FNormalState;
    end;
    ChangeVisibility;
    if (Mode = smPresentation) or (Prior = smPresentation) then
    begin
      ApplyViewerDisplay(FView);
      if KeepAnchor then FViewer.PageScrollFraction := Anchor
      else if FView <> nil then FViewer.Page := FView.Page;
    end;
  finally
    FChanging := WasChanging;
  end;
  if (Mode = smPresentation) and not FFindShown and FViewer.CanFocus then FViewer.SetFocus;
end;

procedure TMainWindow.UpdateDocumentNotice;
var
  Session: TPdfSession;
begin
  Session := ActiveSession;
  if (Session = nil) or (FView = nil) then Exit;
  FSecurityButton.Visible := FSettings.Data.Get('show_secured_notice', True) and
    Session.Doc.Access.Encrypted and not Session.Doc.Access.Owner and
    not ([pcModify, pcAssemble] <= Session.Doc.Access.Allowed);
  FUnlockButton.Visible := FSecurityButton.Visible;
  FHideSecuredButton.Visible := FSecurityButton.Visible;
  FHighlightButton.Visible := FView.FormCount > 0;
  if FView.FormCount = 0 then FFormNotice.Caption := ''
  else if FView.FormCount = 1 then FFormNotice.Caption := 'This document contains 1 interactive form field.'
  else FFormNotice.Caption := Format('This document contains %d interactive form fields.', [FView.FormCount]);
  if FSecurityButton.Visible then
  begin
    FNoticeIcon.Glyph := IconLock;
    SafeAccessibleName(FNoticeIcon, 'Security settings');
    FNoticeIcon.Action := FActions[daSecurityInfo];
    FFormNotice.Caption := Trim(FFormNotice.Caption +
      ' This document is secured. Some changes are restricted by its security settings.');
  end
  else
  begin
    FNoticeIcon.Action := nil;
    FNoticeIcon.Glyph := IconField;
    SafeAccessibleName(FNoticeIcon, 'Form fields');
    FNoticeIcon.OnClick := @ToggleFieldHighlight;
  end;
  LayoutNotice(Self);
end;

procedure TMainWindow.HideSecuredNotice(Sender: TObject);
begin
  FSettings.Data.Booleans['show_secured_notice'] := False;
  UpdateDocumentNotice;
  ChangeVisibility;
  SaveSettings;
end;

procedure TMainWindow.SetTheme;
var
  I: Integer;
  C: TComponent;
begin
  FTheme := WorkbenchTheme(FDark);
  Color := FTheme.Surface;
  for I := 0 to ComponentCount - 1 do
  begin
    C := Components[I];
    if C is TPanel then
    begin
      TPanel(C).ParentColor := False;
      TPanel(C).Color := FTheme.Surface;
    end;
    if C is TLabel then TLabel(C).Font.Color := FTheme.Text;
    if C is TChromeButton then TChromeButton(C).UseTheme(FTheme);
    if C is TListBox then
    begin
      TListBox(C).Color := FTheme.Surface;
      TListBox(C).Font.Color := FTheme.Text;
    end;
    if C is TTreeView then
    begin
      TTreeView(C).Color := FTheme.Surface;
      TTreeView(C).Font.Color := FTheme.Text;
    end;
    if C is TEdit then
    begin
      TEdit(C).Color := FTheme.Surface;
      TEdit(C).Font.Color := FTheme.Text;
    end;
    if (C is TListBox) or (C is TTreeView) or (C is TEdit) then
      SetNativeTheme(TWinControl(C), FDark);
  end;
  FHeader.Color := FTheme.TabBand;
  FBarSeparator.Color := FTheme.Border;
  FStatusBand.Color := FTheme.TabBand;
  FStatus.Font.Color := FTheme.Muted;
  FPageCount.Font.Color := FTheme.Muted;
  FZoomBox.Font.Color := FTheme.Muted;
  FRecentEmpty.Font.Color := FTheme.Muted;
  FHomeHint.Font.Color := FTheme.Muted;
  FStartHint.Font.Color := FTheme.Muted;
  FBody.Color := FTheme.Workspace;
  FReader.Color := FTheme.Workspace;
  FFormBand.Color := FTheme.Selected;
  FHome.Color := FTheme.Workspace;
  FHomeGreeting.Color := FTheme.Workspace;
  FRecentPanel.Color := FTheme.Workspace;
  FRecentHeader.Color := FTheme.Workspace;
  FRecentList.Color := FTheme.Workspace;
  FCommentList.UseTheme(FTheme);
  FCommentCount.Font.Color := FTheme.Muted;
  for I := 0 to High(FHomeCards) do
    FHomeCards[I].GlyphTone := ToolTone(HomeCards[I], FDark);
  FToolsSplit.Color := FTheme.Border;
  FInspectorSplit.Color := FTheme.Border;
  SetNativeTheme(FRailScroll, FDark);
  FBookmarkTree.UseTheme(FTheme);
  FTabs.UseTheme(FTheme);
  FViewer.UseTheme(FTheme.Workspace, clWhite, FTheme.Border, FTheme.Text, FTheme.Accent);
  FGrid.UseTheme(FTheme.Workspace, FTheme.Text, FTheme.Selected, FTheme.Accent);
  FThumbs.UseTheme(FTheme.Surface, FTheme.Text, FTheme.Selected, FTheme.Accent);
  FActions[daDark].Checked := FDark;
  if FDark then FThemeButton.Glyph := IconSun else FThemeButton.Glyph := IconMoon;
  SetNativeTheme(FViewer, FDark);
  SetTitleTheme(Self, FDark);
  FQuickTools.ApplyTheme(FTheme);
  if FFillPanel <> nil then FFillPanel.ApplyTheme(FTheme);
  FInlineText.UseTheme(FTheme);
  if FEditPanel <> nil then FEditPanel.ApplyTheme(FTheme);
  if FCombineView <> nil then FCombineView.UseTheme(FTheme, FDark);
  TChromeFrame(FHomeCard).UseFrame(FTheme.Workspace, FTheme.Border);
  TChromeFrame(FStartCard).UseFrame(FTheme.Workspace, FTheme.Border);
  Invalidate;
end;

procedure TMainWindow.ChangeVisibility;
var
  HasDocument, ShowChrome: Boolean;
  I: Integer;
  S: TPdfSession;
begin
  S := ActiveSession;
  HasDocument := S <> nil;
  ShowChrome := not FReading and (FScreenMode <> smPresentation);
  DisableAlign;
  try
    FHeader.Visible := ShowChrome;
    for I := 0 to High(FCaptionButtons) do
      FCaptionButtons[I].Visible := (FScreenMode = smWindowed) and not SystemTitleBar;
    FTools.Visible := FToolsShown and ShowChrome and not FCombining;
    FToolsSplit.Visible := FTools.Visible;
    FInspector.Visible := HasDocument and FInspectorShown and ShowChrome and not FCombining;
    FInspectorSplit.Visible := FInspector.Visible;
    FInspectorRail.Visible := HasDocument and ShowChrome and not FCombining;
    if FCombineView <> nil then FCombineView.Visible := FCombining and ShowChrome;
    FBar.Visible := ShowChrome;
    FStatusBand.Visible := ((FLastError <> '') or (FStatusUntil > GetTickCount64) or
      (FViewer.Mode = 'fill-sign') or (FViewer.Mode = 'print area')) and ShowChrome;
    FFindBar.Visible := HasDocument and FFindShown;
    FReplaceBar.Visible := FFindBar.Visible and FReplaceShown and AllowAction(daFindReplace);
    UpdateReplaceButtons;
    FOrganizerBar.Visible := HasDocument and FOrganizing and ShowChrome and not FCombining;
    FGrid.Visible := FOrganizerBar.Visible;
    FViewer.Visible := HasDocument and not FGrid.Visible and not FCombining;
    FFormBand.Visible := HasDocument and not FOrganizing and ShowChrome and not FCombining and (FView <> nil) and
      ((FView.FormCount > 0) or FSecurityButton.Visible) and not FView.FormNoticeDismissed;
    FHome.Visible := not HasDocument and not FCombining;
    if FCombining and (FCombineView <> nil) then FCombineView.BringToFront;
    FQuickTools.Visible := HasDocument and not FOrganizing and ShowChrome and not FCombining and (FScreenMode = smWindowed);
    if FQuickTools.Visible then
    begin
      LayoutToolbar(Self);
      FQuickTools.BringToFront;
    end
    else FQuickTools.CloseEditor(nil);
    FHomeButton.Selected := not HasDocument;
    FitSidePanels(Self);
  finally
    EnableAlign;
  end;
end;

procedure TMainWindow.ShowShortcuts(Sender: TObject);
var
  A: TDesktopAction;
  Lines: TStringList;
begin
  Lines := TStringList.Create;
  try
    for A := Low(A) to High(A) do
      if FActions[A].ShortCut <> 0 then
        Lines.Add(ShortCutToText(FActions[A].ShortCut) + '   ' + FActions[A].Caption);
    ShowPlainText(Self, 'Keyboard shortcuts', Lines.Text);
  finally
    Lines.Free;
  end;
end;

procedure TMainWindow.ShowMenu(Sender: TObject);
var
  P: TPoint;
  C: TControl;
begin
  C := TControl(Sender);
  P := C.ClientToScreen(Types.Point(0, C.Height + 2));
  if C = FCompactMenu then FMenu.PopUp(P.X, P.Y)
  else FMenuGroups[C.Tag].PopUp(P.X, P.Y);
end;

procedure TMainWindow.CaptionCommand(Sender: TObject);
begin
  case TControl(Sender).Tag of
    0: WindowState := wsMinimized;
    1: if WindowState = wsMaximized then WindowState := wsNormal else WindowState := wsMaximized;
    2: Close;
  end;
end;

procedure TMainWindow.ShowPageLayouts(Sender: TObject);
var
  P: TPoint;
begin
  P := TControl(Sender).ClientToScreen(Types.Point(0, 0));
  FLayoutMenu.PopUp(P.X - 155, P.Y - 109);
end;

procedure TMainWindow.OpenFromTab(Sender: TObject);
begin
  DispatchAction(daOpen);
end;

procedure TMainWindow.CloseFromTab(Sender: TObject; Index: Integer);
begin
  CloseView(Index);
end;

procedure TMainWindow.ShowHome(Sender: TObject);
begin
  if FCombining then
  begin
    CloseCombineWorkspace(Self);
    Exit;
  end;
  FWorkspace.Active := nil;
  FOrganizing := False;
  SyncView;
end;

procedure TMainWindow.ChooseMode(Sender: TObject);
begin
  FToolMode := TToolMode(TChromeButton(Sender).Tag);
  FToolGroup := -1;
  FToolsShown := True;
  PopulateTools;
  ChangeVisibility;
  UpdateCommands;
end;

procedure TMainWindow.GoBackTools(Sender: TObject);
begin
  FToolGroup := -1;
  PopulateTools;
end;

procedure TMainWindow.SelectHomeTool(Sender: TObject);
begin
  FToolMode := tmAll;
  FToolGroup := TChromeButton(Sender).Tag;
  FToolsShown := True;
  PopulateTools;
  ChangeVisibility;
  if FFillPanel.Visible then
  begin
    RefreshFillPanel;
    FFillPanel.FocusText;
  end
  else if FEditPanel.Visible then FEditPanel.FocusFirst
  else if FToolList.CanFocus then FToolList.SetFocus;
end;

procedure TMainWindow.ResizeHomeTools(Sender: TObject);
const
  CardGap = 16;
  CardHeight = 115;
var
  Cols, CardWidth, ItemWidth, I, Rows: Integer;
begin
  if (FHomeCard = nil) or (FHomeCards[High(FHomeCards)] = nil) then Exit;
  Cols := EnsureRange((ScaleFormTo96(FHomeCard.ClientWidth) - 40 + CardGap) div 175, 1, 5);
  Rows := (Length(FHomeCards) + Cols - 1) div Cols;
  CardWidth := EnsureRange((ScaleFormTo96(FHomeCard.ClientWidth) - 40 - (Cols - 1) * CardGap) div Cols, 65, 211);
  for I := 0 to High(FHomeCards) do
  begin
    ItemWidth := CardWidth;
    if HomeCards[I] = daOpen then ItemWidth := Min(ItemWidth, 189);
    FHomeCards[I].SetBounds(Scale96ToForm(20 + (I mod Cols) * (CardWidth + CardGap)),
      Scale96ToForm(58 + (I div Cols) * (CardHeight + CardGap)), Scale96ToForm(ItemWidth), Scale96ToForm(CardHeight));
  end;
  FHomeCard.Height := Scale96ToForm(80 + Rows * CardHeight + (Rows - 1) * CardGap);
end;

procedure TMainWindow.ResizeHomeStart(Sender: TObject);
var
  I, X, Y: Integer;
  Button: TChromeButton;
begin
  if FStartButtons[High(FStartButtons)] = nil then Exit;
  X := Scale96ToForm(19);
  Y := Scale96ToForm(76);
  for I := 0 to High(FStartButtons) do
  begin
    Button := FStartButtons[I];
    if (X > Scale96ToForm(19)) and (X + Button.Width > FStartCard.ClientWidth - Scale96ToForm(19)) then
    begin
      X := Scale96ToForm(19);
      Inc(Y, Scale96ToForm(40));
    end;
    Button.Left := X;
    Button.Top := Y;
    Inc(X, Button.Width + Scale96ToForm(12));
  end;
  FStartCard.Height := Y + Scale96ToForm(49);
end;

procedure TMainWindow.ChooseInspector(Sender: TObject);
begin
  FInspectorChosen := True;
  ShowInspector(TInspectorSection(TChromeButton(Sender).Tag), True);
end;

procedure TMainWindow.ShowInspector(Section: TInspectorSection; Toggle: Boolean);
var
  Panel: TPanel;
begin
  case Section of
    isPages: Panel := FPageTab;
    isBookmarks: Panel := FOutlineTab;
    isComments: Panel := FCommentTab;
    isFields: Panel := FFormTab;
    isLayers: Panel := FLayerTab;
    isAttachments: Panel := FAttachmentTab;
  end;
  if (FInspectorActive = Panel) and Toggle then FInspectorShown := not FInspectorShown
  else
  begin
    FInspectorActive.Visible := False;
    FInspectorActive := Panel;
    Panel.Visible := True;
    FInspectorTitle.Caption := SectionLabels[Section];
    FInspectorShown := True;
  end;
  FCommentCount.Visible := FInspectorActive = FCommentTab;
  FNeedsInspector := True;
  ChangeVisibility;
  UpdateCommands;
end;

function ToolLabel(Action: TDesktopAction; Mode: TToolMode): string;
begin
  if Mode = tmAll then
    case Action of
      daExportText: Exit('Export a PDF');
      daTypedSignature: Exit('Fill & Sign');
      daEditContent: Exit('Edit a PDF');
      daNew: Exit('Create a PDF');
      daNote: Exit('Add comments');
      daOcr: Exit('Scan & OCR');
      daProtect: Exit('Protect a PDF');
      daRedactArea: Exit('Redact a PDF');
      daReduce: Exit('Compress a PDF');
      daFormCreate: Exit('Prepare a form');
      daSignCertificate: Exit('Use a certificate');
      daA11y: Exit('Check accessibility');
      daCompare: Exit('Compare files');
      daCombine: Exit('Combine files');
    end;
  Result := ActionLabels[Action];
end;

function ToolGlyph(Action: TDesktopAction): Word;
begin
  case Action of
    daOpen: Result := IconOpen;
    daNew, daFromText, daFromClipboard: Result := IconCreate;
    daExportText, daExportPng: Result := IconExport;
    daTypedSignature, daFillInitials, daFillText, daFillDate, daFillCheck, daFillCross,
    daFillDot, daFillLine, daFillMove, daFillLock: Result := IconSignature;
    daFillPreferences, daEditToolbar, daPreferences: Result := IconSettings;
    daInk: Result := IconPen;
    daAddText, daEditText, daEditContent, daDecorate: Result := IconEdit;
    daFromImage, daCombine, daSplit, daExtract: Result := IconPages;
    daOrganize, daCrop: Result := IconGrid;
    daNote, daTextBox: Result := IconComment;
    daOcr, daOcrFolder, daEnhanceScan, daEnhanceCamera: Result := IconScan;
    daProtect, daUnlock, daSanitize: Result := IconLock;
    daRedactArea, daRedactSearch, daRedactClear, daRedactExport: Result := IconStamp;
    daReduce: Result := IconCompress;
    daFormCreate, daEditForm: Result := IconField;
    daSignCertificate, daVerifySignatures: Result := IconCertificate;
    daFind: Result := IconSearch;
    daLayer: Result := IconLayer;
    daPrint, daPrintArea: Result := IconPrint;
    daProperties: Result := pcchrome.IconInfo;
    daHand: Result := IconHand;
    daSelect: Result := IconCursor;
    daViewRotate, daRotatePages: Result := IconRotate;
    daHighlight, daFreehandHighlight, daUnderline, daStrikeout: Result := IconHighlight;
    daAddLink: Result := IconLink;
    daCompare: Result := IconCompare;
    daA11y, daAccessibleText: Result := IconAccessibility;
    daFitWidth, daFitPage, daFitHeight: Result := IconFit;
    daRead, daFull, daPresentation: Result := IconFull;
    else Result := IconDocument;
  end;
end;

function ToolTone(Action: TDesktopAction; Dark: Boolean): TColor;
begin
  case Action of
    daTypedSignature, daFillInitials, daFillText, daFillDate, daFillCheck, daFillCross,
    daFillDot, daFillLine, daFillMove, daFillLock, daFillPreferences, daFormCreate, daA11y, daPrint:
      if Dark then Result := RGBToColor(186, 135, 255) else Result := RGBToColor(123, 65, 216);
    daEditText, daEditContent, daAddText, daCompare:
      if Dark then Result := RGBToColor(245, 118, 182) else Result := RGBToColor(203, 32, 128);
    daNew, daReduce, daFromImage:
      if Dark then Result := RGBToColor(250, 119, 119) else Result := RGBToColor(218, 48, 54);
    daOrganize, daOcr, daOcrFolder, daEnhanceScan, daEnhanceCamera:
      if Dark then Result := RGBToColor(87, 202, 127) else Result := RGBToColor(26, 137, 78);
    daNote, daHighlight, daFreehandHighlight, daTextBox:
      if Dark then Result := RGBToColor(255, 175, 78) else Result := RGBToColor(183, 100, 16);
    daSignCertificate, daVerifySignatures:
      if Dark then Result := RGBToColor(61, 193, 205) else Result := RGBToColor(0, 134, 149);
    else
      if Dark then Result := RGBToColor(134, 178, 255) else Result := RGBToColor(35, 96, 221);
  end;
end;

function PaletteSection(CommandAction: TDesktopAction): string;
var
  Id: string;
begin
  Id := ActionIds[CommandAction];
  case Copy(Id, 1, Pos('.', Id) - 1) of
    'file': Result := 'File';
    'edit', 'content', 'text': Result := 'Edit a PDF';
    'view', 'ui': Result := 'View';
    'page': Result := 'Pages';
    'bookmark': Result := 'Bookmarks';
    'comment': Result := 'Comments';
    'attachment': Result := 'Attachments';
    'layer': Result := 'Layers';
    'ocr': Result := 'Scan & OCR';
    'form': Result := 'Forms';
    'sign': Result := 'Signatures';
    'export': Result := 'Export';
    'accessibility', 'a11y': Result := 'Accessibility';
    'redact': Result := 'Redaction';
    else Result := 'Document';
  end;
end;

procedure TMainWindow.PopulateTools;
var
  Mode: TToolMode;
  I, Count: Integer;
  S: TPdfSession;
  FillVisible, EditVisible: Boolean;
  procedure Add(const Actions: array of TDesktopAction);
  var
    A: TDesktopAction;
  begin
    for A in Actions do FToolList.Items.AddObject(ActionLabels[A], TObject(PtrInt(Ord(A) + 1)));
  end;
begin
  FToolsTitle.Caption := ModeLabels[FToolMode];
  FToolsBack.Visible := FToolGroup >= 0;
  if FToolsBack.Visible then
  begin
    FToolsTitle.Left := 42;
    FToolsTitle.Caption := ToolLabel(TDesktopAction(FToolGroup), tmAll);
  end
  else FToolsTitle.Left := 16;
  FillVisible := False;
  if FFillPanel <> nil then
  begin
    FillVisible := FToolGroup = Ord(daTypedSignature);
    FFillPanel.Visible := FillVisible;
  end;
  EditVisible := False;
  if FEditPanel <> nil then
  begin
    EditVisible := FToolGroup = Ord(daEditContent);
    FEditPanel.Visible := EditVisible;
  end;
  FToolList.Visible := not FillVisible and not EditVisible;
  if (FEditPanel <> nil) and FEditPanel.Visible then
  begin
    S := ActiveSession;
    FEditPanel.SetAvailability(S <> nil, (S <> nil) and (pcModify in S.Doc.Access.Allowed),
      (S <> nil) and (pcCopy in S.Doc.Access.Allowed));
  end;
  FToolList.Items.BeginUpdate;
  try
    FToolList.Clear;
    if FToolGroup >= 0 then
      case TDesktopAction(FToolGroup) of
        daExportText: Add([daExportText, daExportPng]);
        daTypedSignature: Add([daTypedSignature, daFillInitials, daFillText, daFillDate,
          daFillCheck, daFillCross, daFillDot, daFillLine, daFillMove, daFillLock,
          daFillPreferences, daEditForm, daClearForm]);
        daEditContent: Add([daEditContent, daChooseArtwork, daEditText, daAddText, daAddImage, daAddLink, daDecorate, daCrop]);
        daNew: Add([daNew, daFromImage, daFromText, daFromClipboard]);
        daCombine: Add([daCombine, daInsertPdf]);
        daOrganize: Add([daOrganize, daRotatePages, daDeletePages, daMoveEarlier, daMoveLater,
          daDuplicatePages, daReversePages, daReplacePages, daInsertBlank, daInsertPdf,
          daExtract, daSplit, daNumberPages, daPageLabel, daCrop]);
        daNote: Add([daNote, daHighlight, daUnderline, daStrikeout, daTextBox, daInk, daLine,
          daSquare, daCircle, daReply, daEditComment, daDeleteComment, daFlatten]);
        daOcr: Add([daOcr, daOcrFolder, daEnhanceScan, daEnhanceCamera]);
        daProtect: Add([daProtect, daUnlock, daUnprotect, daSanitize]);
        daRedactArea: Add([daRedactArea, daRedactSearch, daRedactClear, daRedactExport]);
        daReduce: Add([daReduce, daSanitize]);
        daFormCreate: Add([daFormCreate, daFormProperties, daFormDelete, daFormTabOrder,
          daEditForm, daClearForm, daFormImport, daFormExport]);
        daSignCertificate: Add([daSignCertificate, daVerifySignatures]);
        daA11y: Add([daA11y, daLanguage, daAccessibleText, daProperties]);
        else Add([TDesktopAction(FToolGroup)]);
      end
    else
      case FToolMode of
        tmAll:
          begin
            if FAllToolsExpanded then Count := Length(HomeTools) else Count := 12;
            for I := 0 to Count - 1 do
              FToolList.Items.AddObject(ToolLabel(HomeTools[I], tmAll), TObject(PtrInt(-Ord(HomeTools[I]) - 1)));
            if FAllToolsExpanded then FToolList.Items.Add('View less')
            else FToolList.Items.Add('View more');
          end;
        tmRead: Add(ReaderTools);
        tmEdit: Add(EditorTools);
        tmConvert: Add(ConvertTools);
        tmSign: Add(SignTools);
      end;
  finally
    FToolList.Items.EndUpdate;
  end;
  for Mode := Low(TToolMode) to High(TToolMode) do FModeButtons[Mode].Selected := Mode = FToolMode;
end;

procedure TMainWindow.PaintTool(Control: TWinControl; Index: Integer; Bounds: TRect;
  State: LCLType.TOwnerDrawState);
var
  C: TCanvas;
  A: TDesktopAction;
  Glyph: Word;
  Tone, Back, Fore: TColor;
  Key: PtrInt;
begin
  if (Index < 0) or (Index >= FToolList.Count) then Exit;
  C := FToolList.Canvas;
  C.Font.Assign(FToolList.Font);
  C.Brush.Color := FTheme.Surface;
  C.FillRect(Bounds);
  Key := PtrInt(FToolList.Items.Objects[Index]);
  if Key = 0 then
  begin
    Inc(Bounds.Left, 11);
    if LCLType.odSelected in State then C.DrawFocusRect(Bounds);
    DrawChromeText(C, Bounds, FToolList.Items[Index], FTheme.Accent);
    Exit;
  end;
  A := TDesktopAction(Abs(Key) - 1);
  Tone := ToolTone(A, FDark);
  Back := FTheme.Selected;
  Fore := FTheme.Text;
  Glyph := ToolGlyph(A);
  if (Key > 0) and (ActiveSession <> nil) and not FActions[A].Enabled then
  begin
    Tone := FTheme.Disabled;
    Fore := Tone;
  end;
  InflateRect(Bounds, -3, -2);
  if LCLType.odSelected in State then
  begin
    if LCLType.odFocused in State then ChromeCard(C, Bounds, Back, FTheme.Accent)
    else ChromeCard(C, Bounds, Back, Back);
  end;
  DrawChromeIcon(C, Types.Rect(Bounds.Left + Scale96ToForm(8), Bounds.Top,
    Bounds.Left + Scale96ToForm(30), Bounds.Bottom), Glyph, Tone, Scale96ToForm(18));
  Inc(Bounds.Left, Scale96ToForm(36));
  Dec(Bounds.Right, 6);
  DrawChromeText(C, Bounds, FToolList.Items[Index], Fore);
end;

procedure TMainWindow.PaintRecent(Control: TWinControl; Index: Integer; Bounds: TRect;
  State: LCLType.TOwnerDrawState);
var
  C: TCanvas;
  Filename: string;
  R: TRect;
begin
  if (Index < 0) or (Index >= FRecentList.Count) then Exit;
  C := FRecentList.Canvas;
  C.Brush.Color := FTheme.Workspace;
  C.FillRect(Bounds);
  if LCLType.odSelected in State then
    ChromeCard(C, Bounds, FTheme.Selected, FTheme.Accent);
  C.Font.Assign(FRecentList.Font);
  Filename := FRecentList.Items[Index];
  DrawChromeIcon(C, Types.Rect(Bounds.Left + 7, Bounds.Top, Bounds.Left + 34, Bounds.Bottom),
    IconDocument, FTheme.Accent, 18);
  R := Types.Rect(Bounds.Left + 42, Bounds.Top + 3, Bounds.Right - 10, Bounds.Top + 26);
  C.Font.Style := [fsBold];
  DrawChromeText(C, R, ExtractFileName(Filename), FTheme.Text);
  R.Top := R.Bottom - 2;
  R.Bottom := Bounds.Bottom - 3;
  C.Font.Style := [];
  C.Font.Height := -12;
  DrawChromeText(C, R, ExtractFileDir(Filename), FTheme.Muted);
end;

procedure TMainWindow.ToolMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if (Button = mbLeft) and (FToolList.ItemAtPos(Types.Point(X, Y), True) >= 0) then ToolChosen(Sender);
end;

procedure TMainWindow.HideFind(Sender: TObject);
begin
  FFindShown := False;
  FReplaceShown := False;
  FindChanged(Self);
  ChangeVisibility;
  if FViewer.CanFocus then FViewer.SetFocus;
end;

procedure TMainWindow.ToggleFieldHighlight(Sender: TObject);
begin
  if FView = nil then Exit;
  FView.HighlightFields := not FView.HighlightFields;
  FViewer.HighlightFields := FView.HighlightFields;
  UpdateCommands;
end;

procedure TMainWindow.DismissFormNotice(Sender: TObject);
begin
  if FView = nil then Exit;
  FView.FormNoticeDismissed := True;
  ChangeVisibility;
  if FViewer.CanFocus then FViewer.SetFocus;
end;

procedure TMainWindow.OpenRecent(Sender: TObject);
begin
  if FRecentList.ItemIndex < 0 then Exit;
  try
    OpenPath(FRecentList.Items[FRecentList.ItemIndex], FDefaultLayout);
  except
    on E: Exception do ShowError(E.Message);
  end;
end;

procedure TMainWindow.RecordRecent(const Path: string);
var
  I: Integer;
begin
  if Path = '' then Exit;
  for I := FRecentFiles.Count - 1 downto 0 do
    if SamePath(FRecentFiles[I], Path) then FRecentFiles.Delete(I);
  FRecentFiles.Insert(0, Path);
  RefreshRecent;
end;

procedure TMainWindow.RefreshRecent;
var
  Limit: Integer;
begin
  Limit := EnsureRange(FSettings.Data.Get('recent_limit', DefaultRecentFiles), 0, 50);
  while FRecentFiles.Count > Limit do FRecentFiles.Delete(FRecentFiles.Count - 1);
  FRecentList.Items.Assign(FRecentFiles);
  FRecentEmpty.Visible := FRecentFiles.Count = 0;
end;

procedure TMainWindow.DropFiles(Sender: TObject; const FileNames: array of string);
var
  FileName: string;
begin
  if FCombining then
  begin
    FCombineView.AddDropped(FileNames);
    Exit;
  end;
  for FileName in FileNames do
    try
      OpenPath(FileName, FDefaultLayout);
    except
      on E: Exception do ViewerError(Self, E.Message);
    end;
end;

procedure TMainWindow.ShowCombineWorkspace;
begin
  if not FCombining then
  begin
    FCombinePrior := ActiveSession;
    FCombining := True;
    ChangeVisibility;
    UpdateCommands;
  end
  else
  begin
    ChangeVisibility;
    FCombineView.BringToFront;
  end;
  if FCombineView.CanFocus then FCombineView.SetFocus;
end;

procedure TMainWindow.CloseCombineWorkspace(Sender: TObject);
begin
  FCombining := False;
  FCombineView.Clear;
  if FCombinePrior <> nil then FWorkspace.Active := FCombinePrior;
  FCombinePrior := nil;
  SyncView;
end;

procedure TMainWindow.CombineOpenDocuments(Sender: TObject);
var
  I: Integer;
  V: TDocumentView;
  DocName: string;
begin
  for I := 0 to FViews.Count - 1 do
  begin
    V := ViewAt(I);
    DocName := V.Session.Title;
    if not EndsText('.pdf', LowerCase(DocName)) then DocName := DocName + '.pdf';
    FCombineView.AddOpenDocument(DocName, V.Session.Path, V.Session.Doc.Bytes,
      V.Session.Doc.Password, IfThen(V.Session.Dirty, 'Includes unsaved changes', ''));
  end;
end;

function TMainWindow.CombinePassword(Sender: TObject; const FileName, Problem: string;
  out Password: string): Boolean;
begin
  Result := PasswordDialog(Self, 'Unlock ' + FileName, Password);
end;

procedure TMainWindow.CombineResult(Sender: TObject; const Data: TBytes; const ACaption: string);
begin
  FCombineView.Clear;
  FCombining := False;
  FCombinePrior := nil;
  FWorkspace.Add(Data, '', '', ACaption);
  SyncView;
  UpdateStatus('Combined files. The new PDF is unsaved.');
end;

function TMainWindow.ActiveSession: TPdfSession;
begin
  Result := FWorkspace.Active;
end;

function TMainWindow.ViewAt(Index: Integer): TDocumentView;
begin
  Result := nil;
  if (Index >= 0) and (Index < FViews.Count) then Result := TDocumentView(FViews[Index]);
end;

function TMainWindow.FindView(Session: TPdfSession): TDocumentView;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to FViews.Count - 1 do
    if ViewAt(I).Session = Session then Exit(ViewAt(I));
end;

procedure TDocumentView.RefreshWindowTitle(Initial: TJSONObject);
var
  ReadOptions: TJSONObject;
begin
  if TitleVersion = Session.Version then Exit;
  TitleVersion := Session.Version;
  WindowTitle := '';
  ReadOptions := nil;
  try
    try
      if Initial = nil then
      begin
        ReadOptions := ReadInitialView(Session.Doc);
        Initial := ReadOptions;
      end;
      if Initial.Get('display_title', False) then WindowTitle := Trim(Session.Doc.Metadata('Title'));
    except
      on E: EPdf do WindowTitle := '';
    end;
  finally
    ReadOptions.Free;
  end;
end;

function TMainWindow.AddView(Session: TPdfSession; Layout: TViewLayout; UseDocumentLayout: Boolean): TDocumentView;
var
  Initial, Prior: TJSONObject;
  Magnification: TJSONData;
  LayoutValue: string;
  Rotation: Integer;
  Zoom: Double;
  KeepDefaults: Boolean;
begin
  Result := FindView(Session);
  if Result <> nil then Exit;
  Result := TDocumentView.Create;
  Result.Session := Session;
  Result.Layout := Layout;
  Result.Zoom := DefaultDocumentZoom;
  Result.ThumbSize := 100;
  Result.Page := 1;
  Result.HighlightFields := FSettings.Data.Get('highlight_fields', False);
  Result.RecoveryVersion := -1;
  Result.TitleVersion := -1;
  KeepDefaults := FSettings.Data.Get('always_default_view', False);
  try
    Initial := ReadInitialView(Session.Doc);
    try
      Result.Page := Initial.Get('page', 1);
      Result.RightBinding := Initial.Get('binding', 'left') = 'right';
      Result.RefreshWindowTitle(Initial);
      if UseDocumentLayout then
      begin
        if not KeepDefaults then
        begin
          LayoutValue := Initial.Get('layout', 'default');
          if LayoutValue <> 'default' then Result.Layout := ParseLayout(LayoutValue);
        end;
        Result.InitialNavigation := Initial.Get('navigation', 'page');
        Result.OpensFullScreen := Initial.Get('full_screen', False);
        Result.OpensRead := Initial.Get('hide_window_ui', False);
      end;
      if not KeepDefaults then
      begin
        Magnification := Initial.Find('magnification');
        if Magnification.JSONType = jtNumber then Result.Zoom := Magnification.AsFloat / 100
        else
          case Magnification.AsString of
            'actual': Result.Zoom := 1.0;
            'fit_page': Result.Zoom := -1;
            'fit_width': Result.Zoom := 0;
            'fit_height': Result.Zoom := -2;
          end;
      end;
    finally
      Initial.Free;
    end;
  except
    on E: EPdf do Result.InitialNavigation := '';
  end;
  if UseDocumentLayout and FSettings.Data.Get('restore_last_view', True) then
  begin
    Prior := FSettings.LastView(Session.Path);
    if Prior <> nil then
    begin
      Result.Page := EnsureRange(Prior.Get('page', Result.Page), 1, Session.Doc.PageCount);
      if not KeepDefaults then
      begin
        Result.Layout := TViewLayout(EnsureRange(Prior.Get('layout', Ord(Result.Layout)),
          Ord(Low(TViewLayout)), Ord(High(TViewLayout))));
        Zoom := Prior.Get('zoom', Result.Zoom);
        if (Zoom = -2) or (Zoom = -1) or (Zoom = 0) or ((Zoom >= 0.05) and (Zoom <= 32)) then
          Result.Zoom := Zoom;
      end;
      Rotation := Prior.Get('rotation', 0);
      if Rotation mod 90 = 0 then Result.Rotation := ((Rotation mod 360) + 360) mod 360;
    end;
  end;
  FViews.Add(Result);
end;

procedure TMainWindow.ApplyDocumentOpening(View: TDocumentView);
begin
  if View = nil then Exit;
  case View.InitialNavigation of
    'pages': ShowInspector(isPages);
    'bookmarks': ShowInspector(isBookmarks);
    'layers': ShowInspector(isLayers);
    'attachments': ShowInspector(isAttachments);
    else if FInspectorShown and not FInspectorChosen and (FViews.Count = 1) and
      not View.OpensFullScreen and not View.OpensRead then
    begin
      FBookmarks := View.Session.Doc.Bookmarks;
      if Length(FBookmarks) > 0 then ShowInspector(isBookmarks);
    end;
  end;
  if View.OpensRead and not FReading then DispatchAction(daRead);
  if View.OpensFullScreen and (FScreenMode = smWindowed) then DispatchAction(daPresentation);
end;

procedure TMainWindow.RememberView;
begin
  if FView = nil then Exit;
  FView.Page := FViewer.Page;
  if FScreenMode <> smPresentation then
  begin
    FView.Zoom := FViewer.Zoom;
    FView.Layout := FViewer.Layout;
  end;
  FView.Rotation := FViewer.Rotation;
  FView.ThumbSize := FThumbs.ThumbnailZoom;
  FView.Find.Query := FFind.Text;
  FView.Find.Replacement := FReplaceText.Text;
  FView.Find.Open := FFindShown;
  FView.Find.Replacing := FReplaceShown;
  FView.Find.MatchCase := FFindCaseButton.Selected;
  FView.Find.WholeWords := FFindWordButton.Selected;
  FView.Find.Page := FFindResumePage;
  FView.Find.Start := FFindResumeStart;
  if (FView.Find.Page = 0) and (FFindAt >= 0) and (FFindAt < Length(FMatches)) then
  begin
    FView.Find.Page := FMatches[FFindAt].Page;
    FView.Find.Start := FMatches[FFindAt].Start;
  end;
end;

procedure TMainWindow.RememberFileView(View: TDocumentView);
begin
  if View = nil then Exit;
  if View = FView then RememberView;
  FSettings.RememberFileView(View.Session.Path, View.Page, Ord(View.Layout), View.Rotation, View.Zoom);
end;

procedure TMainWindow.RefreshTabs;
var
  I: Integer;
  S: string;
  WasChanging: Boolean;
begin
  WasChanging := FChanging;
  FChanging := True;
  FTabs.Tabs.BeginUpdate;
  try
    while FTabs.Tabs.Count > FViews.Count do FTabs.Tabs.Delete(FTabs.Tabs.Count - 1);
    for I := 0 to FViews.Count - 1 do
    begin
      S := ViewAt(I).Session.Title;
      if ViewAt(I).Session.Dirty then S := UTF8String('● ') + S;
      if I >= FTabs.Tabs.Count then FTabs.Tabs.Add(S)
      else if FTabs.Tabs[I] <> S then FTabs.Tabs[I] := S;
    end;
    FTabs.TabIndex := FViews.IndexOf(FView);
  finally
    FTabs.Tabs.EndUpdate;
    FChanging := WasChanging;
  end;
end;

procedure TMainWindow.SyncView;
var
  Session: TPdfSession;
  NewView: TDocumentView;
  FindPanel: TFindPanelState;
  ChangedDocument: Boolean;
begin
  Session := ActiveSession;
  NewView := nil;
  if Session <> nil then NewView := AddView(Session, FDefaultLayout);
  ChangedDocument := FView <> NewView;
  if ChangedDocument then
  begin
    if (FInlineText <> nil) and FInlineText.Visible then FInlineText.Cancel;
    RememberView;
    FQuickTools.CloseEditor(nil);
    if (FViewer.Mode = 'fill-sign') or (FViewer.Mode = 'print area') then FViewer.Mode := 'select';
    FreeAndNil(FFillDraft);
    FView := NewView;
    FSnapshotVersion := -1;
    FLastError := '';
    FStatusMessage := '';
    FStatusUntil := 0;
  end;
  FChanging := True;
  try
    FViewer.Attach(Session);
    FindPanel := Default(TFindPanelState);
    if ChangedDocument or (Session = nil) then
    begin
      if FView <> nil then FindPanel := FView.Find;
      FFindShown := FindPanel.Open;
      FReplaceShown := FindPanel.Replacing;
      FFind.Text := FindPanel.Query;
      FReplaceText.Text := FindPanel.Replacement;
      FFindCaseButton.Selected := FindPanel.MatchCase;
      FFindWordButton.Selected := FindPanel.WholeWords;
    end;
    if FView <> nil then
    begin
      if ChangedDocument then
      begin
        FViewer.RightBinding := FView.RightBinding;
        ApplyViewerDisplay(FView);
        FViewer.Rotation := FView.Rotation;
        FViewer.Page := FView.Page;
        FViewer.HighlightFields := FView.HighlightFields;
        FOutlineFind.Text := FView.BookmarkFilter;
      end;
      FThumbs.ThumbnailZoom := FView.ThumbSize;
    end;
    FGrid.Attach(Session, FViewer.Page);
    FThumbs.Attach(Session, FViewer.Page);
    if ChangedDocument or (Session = nil) or (Session.Version <> FSnapshotVersion) then
    begin
      FBookmarks := nil;
      FBookmarksCurrent := False;
      FNeedsInspector := True;
      if Session <> nil then
      begin
        FSnapshotVersion := Session.Version;
        FView.RefreshWindowTitle(nil);
        try
          FView.FormCount := FormFieldCount(Session.Doc);
        except
          on E: EPdf do FView.FormCount := 0;
        end;
        UpdateDocumentNotice;
      end;
      if ChangedDocument or (Session = nil) then StartFind(False, FindPanel.Page, FindPanel.Start)
      else StartFind(True);
    end;
    RefreshTabs;
  finally
    FChanging := False;
  end;
  ChangeVisibility;
  UpdateCommands;
  UpdateStatus;
end;

function TMainWindow.Command(const ToolName: string; Values: TJSONObject): TJSONData;
begin
  try
    Result := FCommands.Execute(ToolName, Values);
  finally
    Values.Free;
  end;
end;

procedure TMainWindow.Apply(const ToolName: string; Values: TJSONObject);
begin
  Command(ToolName, Values).Free;
  SyncView;
end;

function TMainWindow.AllowAction(CommandAction: TDesktopAction): Boolean;
var
  S: TPdfSession;
begin
  S := ActiveSession;
  case CommandAction of
    daEditToolbar: Exit((S <> nil) and not FOrganizing and not FReading and (FScreenMode = smWindowed));
    daPresentation: Exit((S <> nil) or (FScreenMode = smPresentation));
    daOpen, daNew, daShortcuts, daPalette, daTools, daInspector, daRead, daFull, daDark, daCombine,
    daOcrFolder, daFromText, daFromImage, daFromClipboard, daFillPreferences, daScrollSpeed, daQuit, daPreferences:
      Exit(True);
    daReopen: Exit(FClosed <> '');
    daCloseAll: Exit(FWorkspace.Count > 0);
  end;
  if S = nil then Exit(CommandAction = daCompare);
  case CommandAction of
    daPreviousView: Result := (FView <> nil) and (Length(FView.BackViews) > 0);
    daNextView: Result := (FView <> nil) and (Length(FView.ForwardViews) > 0);
    daUndo: Result := S.UndoStep <> '';
    daRedo: Result := S.RedoStep <> '';
    daReveal, daRenameTab, daReloadFile: Result := S.Path <> '';
    daRevisions: Result := Length(S.SavedBytes) > 0;
    daCopy, daExportPng, daExportText, daAttachment, daOpenAttachment: Result := pcCopy in S.Doc.Access.Allowed;
    daRotatePages, daMoveEarlier, daMoveLater, daInsertBlank, daInsertPdf, daPageLabel, daNumberPages, daDeletePages,
    daCrop, daAddBookmark, daEditBookmark, daDeleteBookmark, daDuplicatePages, daReplacePages:
      Result := pcAssemble in S.Doc.Access.Allowed;
    daEnhanceCamera: Result := [pcModify, pcAssemble] <= S.Doc.Access.Allowed;
    daReversePages: Result := (pcAssemble in S.Doc.Access.Allowed) and (S.Doc.PageCount > 1);
    daExtract, daSplit: Result := [pcAssemble, pcCopy] <= S.Doc.Access.Allowed;
    daNote, daHighlight, daFreehandHighlight, daUnderline, daStrikeout, daSquare, daCircle, daLine, daInk, daTextBox,
    daReply, daEditComment, daDeleteComment, daRedactArea, daRedactClear, daCommentStatus,
    daCommentCheck, daCommentLock, daCommentImport, daTypedSignature, daFillInitials,
    daFillText, daFillDate, daFillCheck, daFillCross, daFillDot, daFillLine, daFillMove:
      Result := pcComment in S.Doc.Access.Allowed;
    daCommentExport, daCommentExportSelected: Result := pcCopy in S.Doc.Access.Allowed;
    daRedactSearch: Result := [pcCopy, pcComment] <= S.Doc.Access.Allowed;
    daRedactExport: Result := [pcCopy, pcComment, pcModify] <= S.Doc.Access.Allowed;
    daEditForm, daClearForm: Result := pcForm in S.Doc.Access.Allowed;
    daProtect: Result := (pcModify in S.Doc.Access.Allowed) and
      (not S.Doc.Access.Encrypted or S.Doc.Access.Owner);
    daUnlock: Result := S.Doc.Access.Encrypted and not S.Doc.Access.Owner;
    daUnprotect: Result := S.Doc.Access.Encrypted and S.Doc.Access.Owner;
    daOcr: Result := pcModify in S.Doc.Access.Allowed;
    daAddText, daAddImage, daAddLink, daDecorate, daAddAttachment, daDeleteAttachment, daLanguage,
    daSanitize, daReduce, daEditContent, daChooseArtwork, daFillLock, daEnhanceScan, daA11yAlt:
      Result := pcModify in S.Doc.Access.Allowed;
    daEditText, daFindReplace: Result := [pcCopy, pcModify] <= S.Doc.Access.Allowed;
    daFlatten: Result := [pcModify, pcForm, pcComment] <= S.Doc.Access.Allowed;
    daPrint, daPrintArea: Result := pcPrint in S.Doc.Access.Allowed;
    daCompare: Result := pcCopy in S.Doc.Access.Allowed;
    daSignCertificate: Result := [pcModify, pcForm] <= S.Doc.Access.Allowed;
    daFormCreate, daFormProperties, daFormDelete, daFormTabOrder: Result := [pcModify, pcForm] <= S.Doc.Access.Allowed;
    daFormImport: Result := pcForm in S.Doc.Access.Allowed;
    daFormExport, daAccessibleText: Result := pcCopy in S.Doc.Access.Allowed;
    else Result := True;
  end;
end;

procedure TMainWindow.UpdateCommands;
var
  CommandAction: TDesktopAction;
  Section: TInspectorSection;
  S: TPdfSession;
begin
  for CommandAction := Low(TDesktopAction) to High(TDesktopAction) do FActions[CommandAction].Enabled := AllowAction(CommandAction);
  S := ActiveSession;
  FActions[daUndo].Caption := 'Undo';
  FActions[daRedo].Caption := 'Redo';
  if S <> nil then
  begin
    if S.UndoStep <> '' then FActions[daUndo].Caption := 'Undo ' + S.UndoStep;
    if S.RedoStep <> '' then FActions[daRedo].Caption := 'Redo ' + S.RedoStep;
  end;
  FActions[daContinuous].Checked := FViewer.Layout = vlContinuous;
  FActions[daSingle].Checked := FViewer.Layout = vlSingle;
  FActions[daTwoUp].Checked := FViewer.Layout = vlTwoUp;
  FActions[daTwoUpContinuous].Checked := FViewer.Layout = vlTwoUpContinuous;
  FActions[daTwoUpCover].Checked := FViewer.Layout = vlTwoUpCover;
  FActions[daTwoUpContinuousCover].Checked := FViewer.Layout = vlTwoUpContinuousCover;
  FActions[daTools].Checked := FToolsShown;
  FActions[daInspector].Checked := FInspectorShown;
  FActions[daOrganize].Checked := FOrganizing;
  FActions[daRead].Checked := FReading;
  FActions[daFull].Checked := FScreenMode = smFullMenu;
  FActions[daPresentation].Checked := FScreenMode = smPresentation;
  FPageBox.Enabled := S <> nil;
  FHighlightButton.Selected := (FView <> nil) and FView.HighlightFields;
  case FViewer.Mode of
    'select': FQuickTools.SelectTool(Ord(daSelect));
    'hand': FQuickTools.SelectTool(Ord(daHand));
    'note': FQuickTools.SelectTool(Ord(daNote));
    'highlight': FQuickTools.SelectTool(Ord(daHighlight));
    'underline': FQuickTools.SelectTool(Ord(daUnderline));
    'strikeout': FQuickTools.SelectTool(Ord(daStrikeout));
    'ink': FQuickTools.SelectTool(Ord(daInk));
    'freehand_highlight': FQuickTools.SelectTool(Ord(daFreehandHighlight));
    'edit content': FQuickTools.SelectTool(Ord(daEditContent));
    'fill-sign':
      if FFillDraft <> nil then
        case FFillDraft.Get('type', '') of
          'text': FQuickTools.SelectTool(Ord(daFillText));
          'date': FQuickTools.SelectTool(Ord(daFillDate));
          'check': FQuickTools.SelectTool(Ord(daFillCheck));
          'cross': FQuickTools.SelectTool(Ord(daFillCross));
          'dot': FQuickTools.SelectTool(Ord(daFillDot));
          'line': FQuickTools.SelectTool(Ord(daFillLine));
          'initials': FQuickTools.SelectTool(Ord(daFillInitials));
          else FQuickTools.SelectTool(Ord(daTypedSignature));
        end;
    else FQuickTools.SelectTool(-1);
  end;
  for Section := Low(TInspectorSection) to High(TInspectorSection) do
    FInspectorButtons[Section].Selected := FInspectorShown and
      (FInspectorTitle.Caption = SectionLabels[Section]);
  FToolList.Invalidate;
  RefreshFillPanel;
end;

procedure TMainWindow.UpdateStatus(const Detail: string);
var
  S: TPdfSession;
  DisplayText, LabelText: string;
begin
  if Detail <> '' then
  begin
    FStatusMessage := Detail;
    FStatusUntil := GetTickCount64 + 6000;
    if not FReading then FStatusBand.Visible := True;
  end;
  S := ActiveSession;
  if S = nil then
  begin
    FPageBox.Text := '';
    FPageCount.Caption := '';
    FZoomBox.Text := '';
    FStatus.Caption := FStatusMessage;
    Caption := 'PdfCraft-Pas';
    Exit;
  end;
  LabelText := S.Doc.PageLabel(FViewer.Page);
  if not FPageBox.Focused then FPageBox.Text := LabelText;
  FPageCount.Caption := IntToStr(S.Doc.PageCount);
  OverlayStatus;
  DisplayText := S.Title;
  if (FView <> nil) and (FView.Session = S) and (FView.WindowTitle <> '') then DisplayText := FView.WindowTitle;
  Caption := DisplayText + UTF8String(' — PdfCraft-Pas');
  DisplayText := Format('Page %d of %d', [FViewer.Page, S.Doc.PageCount]);
  if LabelText <> IntToStr(FViewer.Page) then DisplayText := DisplayText + UTF8String('  ·  ') + LabelText;
  if S.Dirty then DisplayText := DisplayText + UTF8String('  ·  Unsaved changes');
  if Length(S.Doc.Repairs) > 0 then DisplayText := DisplayText + UTF8String('  ·  PDF structure repaired');
  if S.Doc.FormType in [2, 3] then DisplayText := DisplayText + UTF8String('  ·  XFA fallback pages');
  if S.Doc.Access.Encrypted then
  begin
    if S.Doc.Access.Owner then DisplayText := DisplayText + UTF8String('  ·  Encrypted, owner access')
    else DisplayText := DisplayText + UTF8String('  ·  Encrypted, user permissions');
  end;
  if FViewer.Mode = 'fill-sign' then
  begin
    if Detail = '' then DisplayText := DisplayText + UTF8String('  ·  Click the page or press Enter to place the item');
  end
  else if FViewer.Mode = 'edit content' then DisplayText := DisplayText + UTF8String('  ·  Editing text and images')
  else if FViewer.Mode <> 'select' then DisplayText := DisplayText + UTF8String('  ·  ') + FViewer.Mode;
  if FStatusMessage <> '' then DisplayText := DisplayText + '  |  ' + FStatusMessage;
  FStatus.Caption := DisplayText;
  SafeAccessibleDescription(FStatus, DisplayText);
end;

procedure TMainWindow.ShowError(const Detail: string);
begin
  FLastError := Detail;
  if FInitialized then UpdateStatus(Detail);
  MessageDlg('PdfCraft-Pas', Detail, mtError, [mbOK], 0);
end;

procedure TMainWindow.ViewerError(Sender: TObject; const Error: string);
begin
  FLastError := Error;
  if not FReading then FStatusBand.Visible := True;
  UpdateStatus(Error);
end;

procedure TMainWindow.DelayInspector(Sender: TObject);
begin
  if Sender <> FUpdateTimer then
  begin
    if (Sender = FFields) or (Sender = FLayers) or
      (Sender = FAttachments) then UpdateCommands;
    Exit;
  end;
  PollComments;
  if (FStatusUntil <> 0) and (FStatusUntil <= GetTickCount64) then
  begin
    FStatusUntil := 0;
    if FLastError = '' then FStatusMessage := '';
    ChangeVisibility;
  end;
  if FNeedsInspector and FInspector.Visible then
  begin
    FNeedsInspector := False;
    try
      RefreshInspector;
    except
      on E: Exception do ViewerError(Self, E.Message);
    end;
  end;
  OverlayStatus;
end;

procedure TMainWindow.OverlayStatus;
var
  S: string;
begin
  if (ActiveSession = nil) or FZoomBox.Focused then Exit;
  S := IntToStr(Round(FViewer.EffectiveZoom * 100)) + '%';
  if FZoomBox.Text <> S then FZoomBox.Text := S;
end;

procedure TMainWindow.RefreshComments;
var
  S: TPdfSession;
  Stamp: string;
begin
  S := ActiveSession;
  if S = nil then Exit;
  Stamp := S.Id + ':' + IntToStr(S.Version);
  if Stamp = FCommentStamp then Exit;
  if FCommentScan <> nil then
  begin
    if FCommentScan.Revision <> Stamp then FCommentScan.Terminate;
    Exit;
  end;
  FCommentList.ShowMessage('Loading comments…');
  FCommentCount.Caption := '';
  FCommentScan := TCommentScan.Create(S.Doc.Bytes, S.Doc.Password, Stamp);
end;

procedure TMainWindow.PollComments;
var
  S: TPdfSession;
begin
  if (FCommentScan = nil) or not FCommentScan.Finished then Exit;
  FCommentScan.WaitFor;
  S := ActiveSession;
  if (S <> nil) and (FCommentScan.Revision = S.Id + ':' + IntToStr(S.Version)) then
  begin
    FCommentStamp := FCommentScan.Revision;
    if FCommentScan.Error = '' then
    begin
      FCommentList.SetReview(FCommentScan.Rows);
      if FCommentList.ThreadCount > 0 then FCommentCount.Caption := IntToStr(FCommentList.ThreadCount);
    end
    else
    begin
      FCommentList.ShowMessage('Could not read document comments');
      ViewerError(Self, FCommentScan.Error);
    end;
  end
  else FNeedsInspector := True;
  FreeAndNil(FCommentScan);
end;

procedure TMainWindow.JumpToComment(Sender: TObject);
var
  Item: TPdfComment;
begin
  if FCommentList.SelectedComment(Item) then FViewer.Page := Item.Page;
  UpdateCommands;
end;

procedure TMainWindow.CommentFindChanged(Sender: TObject);
begin
  FCommentList.Filter(FCommentFind.Text);
end;

procedure TMainWindow.ShowReviewMenu(Sender: TObject);
var
  Origin: TPoint;
begin
  Origin := TControl(Sender).ClientToScreen(Types.Point(0, TControl(Sender).Height));
  FReviewMenu.Popup(Origin.X, Origin.Y);
end;

procedure TMainWindow.RefreshInspector;
var
  S: TPdfSession;
  I, J, Selected: Integer;
  ParentNode: TTreeNode;
  IncludeItem: array of Boolean;
  Nodes: array of TTreeNode;
  Filter, DisplayText: string;
begin
  S := ActiveSession;
  if S = nil then
  begin
    FBookmarkTree.Items.Clear;
    FOutlineSession := '';
    FCommentList.Clear;
    FFields.Clear;
    FLayers.Clear;
    FAttachments.Clear;
    Exit;
  end;
  if FInspectorActive = FPageTab then
    FThumbs.ShowPage(FViewer.Page)
  else if FInspectorActive = FOutlineTab then
  begin
    Filter := UTF8Encode(UnicodeLowerCase(UTF8Decode(Trim(FOutlineFind.Text))));
    if FBookmarksCurrent and (FOutlineSession = S.Id) and (FOutlineQuery = Filter) then Exit;
    if not FBookmarksCurrent then FBookmarks := S.Doc.Bookmarks;
    if Length(FView.Expanded) <> Length(FBookmarks) then
    begin
      SetLength(FView.Expanded, Length(FBookmarks));
      for I := 0 to High(FBookmarks) do FView.Expanded[I] := True;
    end;
    SetLength(IncludeItem, Length(FBookmarks));
    SetLength(Nodes, Length(FBookmarks));
    for I := 0 to High(FBookmarks) do
      if (Filter = '') or (Pos(Filter, UTF8Encode(UnicodeLowerCase(UTF8Decode(FBookmarks[I].Title)))) > 0) then
      begin
        J := I;
        while (J >= 0) and not IncludeItem[J] do
        begin
          IncludeItem[J] := True;
          J := FBookmarks[J].Parent;
        end;
      end;
    Selected := -1;
    if (FOutlineSession = S.Id) and (FBookmarkTree.Selected <> nil) then
      Selected := Integer(PtrUInt(FBookmarkTree.Selected.Data)) - 1;
    FBuildingBookmarks := True;
    FBookmarkTree.Items.BeginUpdate;
    try
      FBookmarkTree.Items.Clear;
      for I := 0 to High(FBookmarks) do
      begin
        if not IncludeItem[I] then Continue;
        ParentNode := nil;
        if FBookmarks[I].Parent >= 0 then ParentNode := Nodes[FBookmarks[I].Parent];
        Nodes[I] := FBookmarkTree.Items.AddChildObject(ParentNode, FBookmarks[I].Title, Pointer(PtrInt(I + 1)));
        if FBookmarks[I].Page > 0 then TBookmarkNode(Nodes[I]).PageLabel := S.Doc.PageLabel(FBookmarks[I].Page);
      end;
      for I := High(Nodes) downto 0 do
        if (Nodes[I] <> nil) and ((Filter <> '') or FView.Expanded[I]) then Nodes[I].Expand(False);
      if (Selected >= 0) and (Selected < Length(Nodes)) and (Nodes[Selected] <> nil) then
        FBookmarkTree.Selected := Nodes[Selected];
    finally
      FBookmarkTree.Items.EndUpdate;
      FBuildingBookmarks := False;
    end;
    FBookmarksCurrent := True;
    FOutlineSession := S.Id;
    FOutlineQuery := Filter;
    FOutlineEmpty.Visible := FBookmarkTree.Items.Count = 0;
    if Filter = '' then FOutlineEmpty.Caption := 'This document has no bookmarks.'
    else FOutlineEmpty.Caption := 'No matching bookmarks.';
  end
  else if FInspectorActive = FCommentTab then RefreshComments
  else if FInspectorActive = FFormTab then
  begin
    Selected := FFields.ItemIndex;
    FFormItems := S.Doc.FormFields(FViewer.Page);
    FFields.Items.BeginUpdate;
    try
      FFields.Clear;
      for I := 0 to High(FFormItems) do
      begin
        if FormWidgetOnScreen(FFormItems[I]) then DisplayText := FFormItems[I].Value
        else DisplayText := 'Hidden on screen';
        FFields.Items.Add(FFormItems[I].Name + UTF8String('  ·  ') + DisplayText);
      end;
      if Selected < FFields.Count then FFields.ItemIndex := Selected;
    finally
      FFields.Items.EndUpdate;
    end;
  end
  else if FInspectorActive = FLayerTab then
  begin
    Selected := FLayers.ItemIndex;
    FLayerItems := PdfLayers(S.Doc);
    FLayers.Items.BeginUpdate;
    try
      FLayers.Clear;
      for I := 0 to High(FLayerItems) do
      begin
        DisplayText := FLayerItems[I].Name;
        if FLayerItems[I].Visible then DisplayText := DisplayText + UTF8String('  ·  Visible') else DisplayText := DisplayText + UTF8String('  ·  Hidden');
        if FLayerItems[I].Locked then DisplayText := DisplayText + UTF8String('  ·  Locked');
        FLayers.Items.Add(DisplayText);
      end;
      if Selected < FLayers.Count then FLayers.ItemIndex := Selected;
    finally
      FLayers.Items.EndUpdate;
    end;
  end
  else if FInspectorActive = FAttachmentTab then
  begin
    Selected := FAttachments.ItemIndex;
    FAttachmentItems := S.Doc.AttachmentNames;
    FAttachments.Items.BeginUpdate;
    try
      FAttachments.Clear;
      for DisplayText in FAttachmentItems do FAttachments.Items.Add(DisplayText);
      if Selected < FAttachments.Count then FAttachments.ItemIndex := Selected;
    finally
      FAttachments.Items.EndUpdate;
    end;
  end;
end;

procedure TMainWindow.TabChange(Sender: TObject);
var
  V: TDocumentView;
begin
  if FChanging then Exit;
  V := ViewAt(FTabs.TabIndex);
  if V <> nil then FWorkspace.Active := V.Session;
  SyncView;
end;

procedure TMainWindow.TabMouse(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  Index: Integer;
  P: TPoint;
begin
  Index := FTabs.IndexOfTabAt(X, Y);
  if Index < 0 then Exit;
  if Button = mbMiddle then CloseView(Index);
  if Button = mbRight then
  begin
    FPopupIndex := Index;
    FTabPopup.Items[2].Enabled := ViewAt(Index).Session.Path <> '';
    FTabPopup.Items[3].Enabled := FTabPopup.Items[2].Enabled;
    P := FTabs.ClientToScreen(Types.Point(X, Y));
    FTabPopup.PopUp(P.X, P.Y);
  end;
end;

procedure TMainWindow.ClosePopup(Sender: TObject);
begin
  CloseView(FPopupIndex);
end;

procedure TMainWindow.RevealPopup(Sender: TObject);
begin
  RevealView(FPopupIndex);
end;

procedure TMainWindow.RenamePopup(Sender: TObject);
begin
  try
    RenameView(ViewAt(FPopupIndex));
  except
    on E: Exception do ShowError(E.Message);
  end;
end;

procedure TMainWindow.ToolChosen(Sender: TObject);
var
  I: Integer;
  A: TDesktopAction;
  Files: TStringArray;
  Key: PtrInt;
begin
  I := FToolList.ItemIndex;
  if I >= 0 then
  begin
    Key := PtrInt(FToolList.Items.Objects[I]);
    if Key = 0 then
    begin
      FAllToolsExpanded := not FAllToolsExpanded;
      PopulateTools;
      FToolList.ItemIndex := FToolList.Count - 1;
      Exit;
    end;
    if Key < 0 then
    begin
      FToolGroup := -Key - 1;
      PopulateTools;
      FToolList.ItemIndex := 0;
      Exit;
    end;
    A := TDesktopAction(Key - 1);
    try
      if not FActions[A].Enabled and (ActiveSession = nil) then
      begin
        if not PickFile(False, Files) then Exit;
        OpenPath(Files[0], FDefaultLayout);
      end;
      FActions[A].Execute;
    except
      on E: Exception do ShowError(E.Message);
    end;
  end;
end;

procedure TMainWindow.PageChanged(Sender: TObject; Page: Integer);
begin
  if (FInlineText <> nil) and FInlineText.Visible and (Page <> FInlineText.Context.Page) then
    FInlineText.Cancel;
  if FFindAt < 0 then FFindFollowing := False;
  if FChanging then Exit;
  if Sender = FThumbs then ViewerNavigate(Sender, Page)
  else if Sender <> FViewer then FViewer.Page := Page;
  if FView <> nil then FView.Page := Page;
  FNeedsInspector := True;
  if FOrganizing and (Sender <> FGrid) then FGrid.ShowPage(Page);
  RefreshFillPanel;
  UpdateStatus;
end;

procedure PushView(var Stack: TIntArray; Page: Integer);
begin
  if Length(Stack) >= 128 then Delete(Stack, 0, 1);
  Insert(Page, Stack, Length(Stack));
end;

procedure TMainWindow.RecordNavigation(Page: Integer);
begin
  if (FView = nil) or (Page = FViewer.Page) then Exit;
  PushView(FView.BackViews, FViewer.Page);
  FView.ForwardViews := nil;
  FActions[daPreviousView].Enabled := True;
  FActions[daNextView].Enabled := False;
end;

procedure TMainWindow.ViewerNavigate(Sender: TObject; Page: Integer);
begin
  if FView = nil then Exit;
  Page := EnsureRange(Page, 1, FView.Session.Doc.PageCount);
  RecordNavigation(Page);
  FViewer.Page := Page;
end;

procedure TMainWindow.StepViewHistory(Forward: Boolean);
var
  Source, Target: ^TIntArray;
  Page: Integer;
begin
  if FView = nil then Exit;
  Source := @FView.BackViews;
  Target := @FView.ForwardViews;
  if Forward then
  begin
    Source := @FView.ForwardViews;
    Target := @FView.BackViews;
  end;
  if Length(Source^) = 0 then Exit;
  Page := Source^[High(Source^)];
  SetLength(Source^, Length(Source^) - 1);
  PushView(Target^, FViewer.Page);
  FViewer.Page := Page;
end;

procedure TMainWindow.GridPageDrop(Sender: TObject; const Pages: TIntArray; BeforePage: Integer);
var
  P, At: Integer;
begin
  if not FOrganizing or (ActiveSession = nil) then Exit;
  try
    At := BeforePage;
    for P in Pages do if P < BeforePage then Dec(At);
    At := EnsureRange(At, 1, ActiveSession.Doc.PageCount - Length(Pages) + 1);
    Apply('page_move', TJSONObject.Create(['pages', PageJson(Pages), 'to', At]));
    FGrid.SelectPages(SlicePages(At, At + Length(Pages) - 1));
    FViewer.Page := At;
  except
    on E: Exception do ShowError(E.Message);
  end;
end;

procedure TMainWindow.PageKey(Sender: TObject; var Key: Word; Shift: TShiftState);
var
  I, N: Integer;
  S: TPdfSession;
  Typed: string;
  Percent: Double;
begin
  if Key <> VK_RETURN then Exit;
  Key := 0;
  if Sender = FToolList then ToolChosen(Sender)
  else if Sender = FRecentList then OpenRecent(Sender)
  else if Sender = FBookmarkTree then OpenBookmark(Sender)
  else if Sender = FCommentList then JumpToComment(Sender)
  else if Sender = FFields then EditFieldEvent(Sender)
  else if Sender = FLayers then ToggleLayerEvent(Sender)
  else if Sender = FAttachments then AttachmentEvent(Sender)
  else if Sender = FZoomBox then
  begin
    Typed := Trim(FZoomBox.Text);
    if (Typed <> '') and (Typed[Length(Typed)] = '%') then Delete(Typed, Length(Typed), 1);
    if TryStrToFloat(Typed, Percent) and not IsNan(Percent) and (Percent >= 5) and (Percent <= 3200) then
      FViewer.Zoom := Percent / 100;
    FZoomBox.Text := IntToStr(Round(FViewer.EffectiveZoom * 100)) + '%';
    FZoomBox.SelectAll;
    RememberView;
  end
  else if Sender = FPageBox then
  begin
    S := ActiveSession;
    if S = nil then Exit;
    if FPageBox.Text = S.Doc.PageLabel(FViewer.Page) then Exit;
    Typed := Trim(FPageBox.Text);
    N := 0;
    for I := 1 to S.Doc.PageCount do
      if SameText(S.Doc.PageLabel(I), Typed) then
      begin
        N := I;
        Break;
      end;
    if N = 0 then
    begin
      if (Length(Typed) > 2) and (Typed[1] = '(') and (Typed[Length(Typed)] = ')') then
        Typed := Copy(Typed, 2, Length(Typed) - 2);
      if not TryStrToInt(Typed, N) then N := 0;
    end;
    if (N >= 1) and (N <= S.Doc.PageCount) then ViewerNavigate(Sender, N)
    else UpdateStatus('Page number or label was not found');
    FPageBox.Text := S.Doc.PageLabel(FViewer.Page);
  end;
end;

procedure TMainWindow.FindChanged(Sender: TObject);
begin
  if not FChanging then StartFind(True);
end;

procedure TMainWindow.StartFind(Follow: Boolean; ResumePage, ResumeStart: Integer);
var
  Request: TFindRequest;
  Session: TPdfSession;
begin
  FFindInputAt := MonotonicMicroseconds;
  FFindStartedAt := 0;
  FFindFirstAt := 0;
  FFindCachedPages := 0;
  FFindPending := False;
  FQuery := Trim(FFind.Text);
  FMatches := nil;
  FViewer.MatchOverlay(FMatches, -1);
  FFindAt := -1;
  FFindFollowing := Follow;
  FFindResumePage := ResumePage;
  FFindResumeStart := ResumeStart;
  FFindCount.Caption := '';
  UpdateReplaceButtons;
  Session := ActiveSession;
  if (FQuery = '') or not FFindShown or (Session = nil) then
  begin
    if FFindWorker <> nil then
      if Session <> nil then FFindWorker.Cancel(Session.Doc.Bytes)
      else FFindWorker.Cancel;
    Exit;
  end;
  FFindCount.Caption := 'Searching…';
  if FFindWorker = nil then
  begin
    FFindWorker := TPdfFindWorker.Create;
    FFindWorker.NotifyWindow(Handle);
  end;
  Request := Default(TFindRequest);
  Request.Bytes := Session.Doc.Bytes;
  Request.Password := Session.Doc.Password;
  Request.Query := FQuery;
  Request.FromPage := Max(1, FViewer.Page);
  Request.MatchCase := FFindCaseButton.Selected;
  Request.WholeWords := FFindWordButton.Selected;
  FFindPending := True;
  FFindWorker.Submit(Request);
end;

procedure TMainWindow.FindOption(Sender: TObject);
var
  Option: TChromeButton;
begin
  Option := TChromeButton(Sender);
  Option.Selected := not Option.Selected;
  FindChanged(Self);
  if FFind.CanFocus then FFind.SetFocus;
end;

procedure TMainWindow.UpdateReplaceButtons;
var
  Available: Boolean;
begin
  if FReplaceOne = nil then Exit;
  Available := FFindShown and FReplaceShown and AllowAction(daFindReplace);
  FReplaceOne.Enabled := Available and (FFindAt >= 0) and (FFindAt < Length(FMatches));
  FReplaceAll.Enabled := Available and (Length(FMatches) > 0);
end;

procedure TMainWindow.ReplaceFound(Sender: TObject);
var
  Session: TPdfSession;
  Options: TTextReplaceOptions;
  Report: TTextReplaceReport;
  OutputPdf: TBytes;
  Skip: TTextReplaceSkip;
  SkipCount, Version: Integer;
  Operation, Notice: string;
begin
  Session := ActiveSession;
  if (Session = nil) or not AllowAction(daFindReplace) then Exit;
  Options := Default(TTextReplaceOptions);
  Options.FindText := FQuery;
  Options.Replacement := FReplaceText.Text;
  Options.MatchCase := FFindCaseButton.Selected;
  Options.WholeWords := FFindWordButton.Selected;
  Options.All := Sender = FReplaceAll;
  if Options.All then Operation := 'Replace all'
  else
  begin
    if (FFindAt < 0) or (FFindAt >= Length(FMatches)) then Exit;
    Options.Page := FMatches[FFindAt].Page;
    Options.Start := FMatches[FFindAt].Start;
    Operation := 'Replace text';
  end;
  Version := Session.Version;
  try
    if not RunTextReplacement(Self, FTheme, Session, Options, OutputPdf, Report) then Exit;
    if (ActiveSession <> Session) or (Session.Version <> Version) then
      raise EPdf.Create('The document changed while preparing text replacement. Run the search again.');
    Session.Change(Operation, OutputPdf);
    if Session.Version <> Version then SyncView;
    SkipCount := 0;
    for Skip := Low(TTextReplaceSkip) to High(TTextReplaceSkip) do Inc(SkipCount, Report.Skipped[Skip]);
    Notice := Format('%d replaced, %d skipped', [Report.Replaced, SkipCount]);
    if Length(Report.Refusals) > 0 then Notice := Notice + UTF8String(' · ') + Report.Refusals[0];
    UpdateStatus(Notice);
  except
    on E: Exception do ShowError(E.Message);
  end;
end;

procedure TMainWindow.FindReady(var Message: TLMessage);
var
  Progress: TFindUpdate;
  Match: TTextMatch;
  I, At: Integer;
begin
  Message.Result := 0;
  if (FFindWorker = nil) or not FFindWorker.Take(Progress) then Exit;
  FFindStartedAt := Progress.StartedAt;
  FFindFirstAt := Progress.FirstMatchAt;
  FFindCachedPages := Progress.CachedPages;
  FFindPending := not Progress.Complete;
  if Progress.Error <> '' then FLastError := Progress.Error;
  for Match in Progress.Matches do
  begin
    At := Length(FMatches);
    while (At > 0) and (FMatches[At - 1].Page > Match.Page) do Dec(At);
    SetLength(FMatches, Length(FMatches) + 1);
    for I := High(FMatches) downto At + 1 do FMatches[I] := FMatches[I - 1];
    FMatches[At] := Match;
    if (Match.Page = FFindResumePage) and (Match.Start = FFindResumeStart) then
    begin
      FFindAt := At;
      FFindResumePage := 0;
    end
    else if FFindAt > -1 then
    begin
      if At <= FFindAt then Inc(FFindAt);
    end
    else
    begin
      FFindAt := At;
      if FFindFollowing then
        try
          FViewer.FocusMatch(Match);
        except
          on E: Exception do ViewerError(Self, E.Message);
        end;
    end;
  end;
  if Progress.Complete then FFindResumePage := 0;
  FViewer.MatchOverlay(FMatches, FFindAt);
  if FFindAt >= 0 then FFindCount.Caption := Format('%d of %d', [FFindAt + 1, Length(FMatches)])
  else if Progress.Complete then FFindCount.Caption := 'No matches'
  else FFindCount.Caption := '';
  if FFindPending then FFindCount.Caption := FFindCount.Caption + UTF8String('  ·  Searching…')
  else if Length(FMatches) >= FindResultLimit then
    FFindCount.Caption := FFindCount.Caption + UTF8String('  ·  Result limit');
  if Progress.Unreadable <> 0 then FFindCount.Caption := FFindCount.Caption +
    Format('  ·  %d unreadable', [Progress.Unreadable]);
  UpdateReplaceButtons;
end;

procedure TMainWindow.StepMatch(Delta: Integer);
begin
  if Length(FMatches) = 0 then Exit;
  FFindResumePage := 0;
  FFindAt := (FFindAt + Delta + Length(FMatches)) mod Length(FMatches);
  RecordNavigation(FMatches[FFindAt].Page);
  FViewer.FocusMatch(FMatches[FFindAt]);
  FViewer.MatchOverlay(FMatches, FFindAt);
  FFindCount.Caption := Format('%d of %d', [FFindAt + 1, Length(FMatches)]);
end;

procedure TMainWindow.FindKey(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
  begin
    if Sender = FOutlineFind then FOutlineFind.Clear
    else if Sender = FCommentFind then FCommentFind.Clear
    else
    begin
      HideFind(Self);
    end;
    Key := 0;
  end
  else if Key = VK_RETURN then
  begin
    if Sender = FOutlineFind then
    begin
      if FBookmarkTree.CanFocus then FBookmarkTree.SetFocus;
    end
    else if Sender = FCommentFind then
    begin
      if FCommentList.CanFocus then FCommentList.SetFocus;
    end
    else if Sender = FReplaceText then
    begin
      if FReplaceOne.Enabled then ReplaceFound(FReplaceOne);
    end
    else if ssShift in Shift then StepMatch(-1)
    else StepMatch(1);
    Key := 0;
  end;
end;

procedure TMainWindow.OutlineChanged(Sender: TObject);
begin
  if FChanging or (FView = nil) then Exit;
  FView.BookmarkFilter := FOutlineFind.Text;
  FNeedsInspector := True;
end;

procedure TMainWindow.BookmarkExpansion(Sender: TObject; Node: TTreeNode);
var
  Index: PtrInt;
begin
  if FBuildingBookmarks or FChanging or (FView = nil) or (FView.BookmarkFilter <> '') then Exit;
  Index := Integer(PtrUInt(Node.Data)) - 1;
  if (Index >= 0) and (Index < Length(FView.Expanded)) then FView.Expanded[Index] := Node.Expanded;
end;

procedure TMainWindow.OpenBookmark(Sender: TObject);
var
  I: Integer;
begin
  if FBookmarkTree.Selected = nil then Exit;
  I := Integer(PtrUInt(FBookmarkTree.Selected.Data)) - 1;
  if (I >= 0) and (I <= High(FBookmarks)) and (FBookmarks[I].Page > 0) then
  begin
    FViewer.RevealDestination(FBookmarks[I].Destination);
    RememberView;
    UpdateStatus;
  end;
end;

procedure TMainWindow.EditFieldEvent(Sender: TObject);
begin
  FActions[daEditForm].Execute;
end;

procedure TMainWindow.ToggleLayerEvent(Sender: TObject);
begin
  FActions[daLayer].Execute;
end;

procedure TMainWindow.AttachmentEvent(Sender: TObject);
begin
  FActions[daAttachment].Execute;
end;

procedure TMainWindow.SmallerThumbnails(Sender: TObject);
begin
  FThumbs.ThumbnailZoom := FThumbs.ThumbnailZoom - 10;
  if FView <> nil then FView.ThumbSize := FThumbs.ThumbnailZoom;
  UpdateStatus(Format('Thumbnail size %d%%', [FThumbs.ThumbnailZoom]));
end;

procedure TMainWindow.LargerThumbnails(Sender: TObject);
begin
  FThumbs.ThumbnailZoom := FThumbs.ThumbnailZoom + 10;
  if FView <> nil then FView.ThumbSize := FThumbs.ThumbnailZoom;
  UpdateStatus(Format('Thumbnail size %d%%', [FThumbs.ThumbnailZoom]));
end;

function TMainWindow.PickFile(Multi: Boolean; out Files: TStringArray): Boolean;
begin
  Result := PickSourceFiles(Multi, Files, '', SourceFileFilter);
end;

function TMainWindow.PickSourceFiles(Multi: Boolean; out Files: TStringArray;
  const Prompt, Filter: string): Boolean;
var
  Dialog: TOpenDialog;
  I: Integer;
begin
  Files := nil;
  Dialog := TOpenDialog.Create(Self);
  try
    Dialog.Filter := Filter;
    if Prompt <> '' then Dialog.Title := Prompt;
    Dialog.Options := [ofFileMustExist, ofPathMustExist, ofEnableSizing, ofNoChangeDir];
    if Multi then Dialog.Options := Dialog.Options + [ofAllowMultiSelect];
    Result := Dialog.Execute;
    if Result then
    begin
      SetLength(Files, Dialog.Files.Count);
      for I := 0 to High(Files) do Files[I] := Dialog.Files[I];
    end;
  finally
    Dialog.Free;
  end;
end;

function TMainWindow.PickSave(const SuggestedName, Filter, Extension: string; out Target: string): Boolean;
var
  Folder: string;
begin
  Folder := FSettings.Data.Get('save_folder', '');
  if (ActiveSession <> nil) and (ActiveSession.Path <> '') then Folder := ExtractFileDir(ActiveSession.Path);
  Result := ChooseSavePath(Self, SuggestedName, Filter, Extension, Folder, FTheme, Target);
end;

function TMainWindow.WaitForSaveValidation(Poll: TValidationPoll): Boolean;
begin
  Result := WaitForPdfValidation(Self, FTheme, Poll);
end;

procedure TMainWindow.OpenPath(const Path: string; Layout: TViewLayout; AskPassword, UseDocumentLayout: Boolean);
var
  Password, DocumentTitle: string;
  Bytes: TBytes;
  Session: TPdfSession;
  NewView: TDocumentView;
  IsNew: Boolean;
begin
  Password := '';
  repeat
    try
      if IsConvertibleSource(Path) then
      begin
        if not OpenWithProgress(Self, 'Open document', 'Converting to PDF…', 'doc_open',
          TJSONObject.Create(['path', Path]), FTheme, Bytes, DocumentTitle) then Exit;
        Session := FWorkspace.Add(Bytes, '', '', DocumentTitle);
      end
      else Session := FWorkspace.Open(Path, Password);
      IsNew := FindView(Session) = nil;
      NewView := AddView(Session, Layout, UseDocumentLayout);
      if Session.Path <> '' then RecordRecent(Session.Path) else RecordRecent(Path);
      SyncView;
      if IsNew then ApplyDocumentOpening(NewView);
      if Session.OpenPage > 0 then FViewer.Page := Session.OpenPage;
      if Visible and FViewer.CanFocus then FViewer.SetFocus
      else if FViewer.Visible then ActiveControl := FViewer;
      Exit;
    except
      on E: EPdfPassword do
      begin
        if not AskPassword then Exit;
        if not PasswordDialog(Self, 'Unlock ' + ExtractFileName(Path), Password) then Exit;
      end;
    end;
  until False;
end;

procedure TMainWindow.OpenPaths(const Paths: TStringArray; Layout: TViewLayout; UseDocumentLayout: Boolean);
var
  Path, Problems: string;
begin
  Problems := '';
  for Path in Paths do
    try
      OpenPath(Path, Layout, True, UseDocumentLayout);
    except
      on E: Exception do
      begin
        if Problems <> '' then Problems := Problems + LineEnding;
        if Length(Problems) < 4096 then Problems := Problems + ExtractFileName(Path) + UTF8String(' — ') + E.Message;
      end;
    end;
  if Problems <> '' then ViewerError(Self, Problems);
end;

function TMainWindow.SaveView(View: TDocumentView; SaveAs: Boolean): Boolean;
var
  Target, Choice, Suggested, Method: string;
  InlineCommitted: Boolean;
  LockAllowed, Flatten, Always: Boolean;
  Reply: TJSONData;
begin
  Result := False;
  if View = nil then Exit;
  if (FInlineText <> nil) and FInlineText.Visible and (View.Session = ActiveSession) then
  begin
    InlineCommitted := FInlineText.Commit;
    if not InlineCommitted then Exit;
  end;
  Target := View.Session.Path;
  Suggested := View.Session.Title;
  if View.Session.Path <> '' then Suggested := View.Session.Path;
  if (SaveAs or (Target = '')) and not PickSave(Suggested, 'PDF files|*.pdf', 'pdf', Target) then Exit;
  LockAllowed := (pcModify in View.Session.Doc.Access.Allowed) and (Length(View.Session.Doc.Signatures) = 0);
  Flatten := LockAllowed and FSettings.Data.Get('fill_lock_on_save', False);
  Always := False;
  if View.PendingFillLock and LockAllowed and not Flatten then
  begin
    if not ChooseValue(Self, 'Save Fill & Sign items', 'Signature placement', 'Keep editable',
      TStringArray.Create('Keep editable', 'Lock into the page', 'Always lock on save'), False, Choice) then Exit;
    Flatten := Choice <> 'Keep editable';
    Always := Choice = 'Always lock on save';
  end;
  repeat
    try
      Reply := Command('doc_save', TJSONObject.Create(['doc', View.Session.Number, 'path', Target, 'flatten_fill_sign', Flatten]));
      try
        Method := TJSONObject(Reply).Strings['save_method'];
      finally
        Reply.Free;
      end;
      Break;
    except
      on E: EPdfSaveCancelled do
      begin
        UpdateStatus(E.Message);
        Exit;
      end;
      on E: EPdfSaveConflict do
      begin
        if ConfirmPdfAction(Self, 'Save failed', E.Message + LineEnding +
          'Choose a different location or keep editing this document.', 'Save a copy…',
          'Keep editing', False, FTheme) <> mrYes then Exit;
        Suggested := ChangeFileExt(View.Session.Title, '-copy.pdf');
        if not PickSave(Suggested, 'PDF files|*.pdf', 'pdf', Target) then Exit;
      end;
    end;
  until False;
  View.PendingFillLock := False;
  if Always then FSettings.Data.Booleans['fill_lock_on_save'] := True;
  FSettings.Data.Strings['save_folder'] := ExtractFileDir(Target);
  FLastError := '';
  Result := True;
  SyncView;
  RecordRecent(Target);
  FNeedsInspector := True;
  if Method = 'unchanged' then UpdateStatus('No changes to save')
  else if View.Session.SaveWarning then UpdateStatus('Saved ' + ExtractFileName(Target) + ' with PDF validation warnings')
  else UpdateStatus('Saved ' + ExtractFileName(Target));
  try
    FSettings.ClearRecovery(View.Session.Id);
  except
    on E: EPdf do ViewerError(Self, 'The PDF is saved. ' + E.Message);
  end;
end;

function TMainWindow.ConfirmClose(View: TDocumentView): Boolean;
begin
  Result := True;
  if not View.Session.Dirty then Exit;
  case ConfirmPdfAction(Self, 'Unsaved changes', 'Save changes to ' + View.Session.Title + '?',
    'Save', 'Discard', True, FTheme) of
    mrYes: Result := SaveView(View, False);
    mrNo: Result := True;
    else Result := False;
  end;
end;

procedure TMainWindow.CloseView(Index: Integer);
var
  V: TDocumentView;
  S: TPdfSession;
begin
  V := ViewAt(Index);
  if V = nil then Exit;
  try
    if not ConfirmClose(V) then Exit;
    RememberFileView(V);
    S := V.Session;
    FSettings.ClearRecovery(S.Id);
    if S.Path <> '' then FClosed := S.Path;
    if FView = V then
    begin
      FView := nil;
      FViewer.Attach(nil);
      FGrid.Attach(nil, 1);
      FThumbs.Attach(nil, 1);
    end;
    FWorkspace.Close(S, True);
    FViews.Delete(Index);
    V.Free;
    SyncView;
  except
    on E: Exception do ShowError(E.Message);
  end;
end;

procedure TMainWindow.CloseAllViews;
var
  I: Integer;
  S: TPdfSession;
begin
  for I := 0 to FViews.Count - 1 do
    if not ConfirmClose(ViewAt(I)) then Exit;
  for I := 0 to FViews.Count - 1 do
  begin
    S := ViewAt(I).Session;
    RememberFileView(ViewAt(I));
    FSettings.ClearRecovery(S.Id);
    if S.Path <> '' then FClosed := S.Path;
  end;
  FViewer.Attach(nil);
  FGrid.Attach(nil, 1);
  FThumbs.Attach(nil, 1);
  FView := nil;
  for I := 0 to FViews.Count - 1 do ViewAt(I).Free;
  FViews.Clear;
  Apply('doc_close_all', TJSONObject.Create(['discard_changes', True]));
end;

procedure TMainWindow.RenameView(View: TDocumentView);
var
  Values: TDialogFields;
  Prior, Target: string;
  I: Integer;
begin
  if View = nil then Exit;
  Prior := View.Session.Path;
  Values := TDialogFields.Create(Field('File name', View.Session.Title));
  if not EditFields(Self, 'Rename PDF', Values, 'Rename') then Exit;
  Target := RenameTarget(Prior, Values[0].Value);
  if Target = Prior then Exit;
  if View.Session.Dirty then
  begin
    if MessageDlg('Save your edits before renaming this file?', mtConfirmation, [mbYes, mbCancel], 0) <> mrYes then Exit;
    if not SaveView(View, False) then Exit;
  end;
  Apply('doc_rename', TJSONObject.Create(['doc', View.Session.Number, 'name', Values[0].Value]));
  for I := FRecentFiles.Count - 1 downto 0 do
    if SamePath(FRecentFiles[I], Prior) then FRecentFiles.Delete(I);
  if SamePath(FClosed, Prior) then FClosed := View.Session.Path;
  RecordRecent(View.Session.Path);
  SaveSettings;
end;

procedure TMainWindow.ReloadView(View: TDocumentView; Automatic: Boolean);
var
  Password: string;
begin
  if (View = nil) or (View.Session.Path = '') then Exit;
  if View.Session.Dirty then
  begin
    if Automatic then
    begin
      if not View.ReloadNoticeShown then
      begin
        View.ReloadNoticeShown := True;
        ViewerError(Self, 'This PDF changed on disk while you were editing it. Reload to see the saved file.');
      end;
      Exit;
    end;
    if MessageDlg('Discard unsaved changes and reload this file?', mtConfirmation,
      [mbYes, mbCancel], 0) <> mrYes then Exit;
  end;
  Password := View.Session.SavedPassword;
  try
    repeat
      try
        Apply('doc_reload', TJSONObject.Create(['doc', View.Session.Number, 'discard_changes', not Automatic,
          'password', Password]));
        Break;
      except
        on E: EPdfPassword do
        begin
          if Automatic then raise;
          if not PasswordDialog(Self, 'Unlock the file on disk', Password) then Exit;
        end;
      end;
    until False;
    FSettings.ClearRecovery(View.Session.Id);
    View.ReloadNoticeShown := False;
    FLastError := '';
    ChangeVisibility;
  except
    on E: Exception do
      if Automatic then
      begin
        View.ReloadNoticeShown := True;
        ViewerError(Self, 'Could not reload the changed PDF. ' + E.Message);
      end
      else raise;
  end;
end;

procedure TMainWindow.ShowRevisions;
var
  Data: TJSONData;
  Rows, Signatures: TJSONArray;
  Choices: TStringArray;
  Row: TJSONObject;
  I: Integer;
  Selected: string;
begin
  Data := Command('doc_revisions', nil);
  try
    Rows := TJSONArray(Data);
    if Rows.Count = 0 then Exit;
    SetLength(Choices, Rows.Count);
    for I := 0 to Rows.Count - 1 do
    begin
      Row := Rows.Objects[I];
      Signatures := Row.Arrays['signatures'];
      Choices[I] := Format('Revision %d  ·  %.1f KiB', [I + 1, Row.Get('size', 0.0) / 1024]);
      if Signatures.Count > 0 then Choices[I] := Choices[I] + '  (signed)';
    end;
    if not ChooseValue(Self, 'Saved revisions', 'Open a saved revision', Choices[High(Choices)],
      Choices, False, Selected) then Exit;
    for I := 0 to High(Choices) do
      if Choices[I] = Selected then
      begin
        Apply('doc_open_revision', TJSONObject.Create(['revision', I + 1]));
        Exit;
      end;
  finally
    Data.Free;
  end;
end;

procedure TMainWindow.RevealView(Index: Integer);
var
  V: TDocumentView;
  Arg: UnicodeString;
begin
  V := ViewAt(Index);
  if (V = nil) or (V.Session.Path = '') then Exit;
  Arg := UTF8Decode('/select,"' + V.Session.Path + '"');
  if PtrUInt(ShellExecuteW(Handle, 'open', 'explorer.exe', PWideChar(Arg), nil, SW_SHOWNORMAL)) <= 32 then
    ShowError('Could not reveal the PDF in Explorer.');
end;

procedure TMainWindow.QueryClose(Sender: TObject; var CanClose: Boolean);
var
  I: Integer;
begin
  CanClose := False;
  if (FInlineText <> nil) and FInlineText.Visible and not FInlineText.Commit then Exit;
  try
    for I := 0 to FViews.Count - 1 do
      if not ConfirmClose(ViewAt(I)) then Exit;
    SaveSettings;
    for I := 0 to FViews.Count - 1 do FSettings.ClearRecovery(ViewAt(I).Session.Id);
    CanClose := True;
  except
    on E: Exception do ShowError(E.Message);
  end;
end;

function TMainWindow.PagesToEdit: TIntArray;
begin
  if FOrganizing then Result := FGrid.SelectedPages
  else Result := TIntArray.Create(FViewer.Page);
end;

function TMainWindow.PageJson(const Pages: TIntArray): TJSONArray;
var
  P: Integer;
begin
  Result := TJSONArray.Create;
  for P in Pages do Result.Add(P);
end;

procedure TMainWindow.RotateSelection(Degrees: Integer);
begin
  Apply('page_rotate', TJSONObject.Create(['pages', PageJson(PagesToEdit), 'degrees', Degrees]));
end;

procedure TMainWindow.MutatePages(CommandAction: TDesktopAction);
var
  Pages: TIntArray;
  Options: TJSONObject;
  Fields: TDialogFields;
  Files: TStringArray;
  S: TPdfSession;
  Password: string;
  Direction: Integer;
begin
  S := ActiveSession;
  Pages := PagesToEdit;
  case CommandAction of
    daRotatePages: RotateSelection(90);
    daDeletePages:
      if ConfirmPdfAction(Self, 'Delete pages', Format('Delete %d selected page(s)?', [Length(Pages)]),
        'Delete', 'Cancel', False, FTheme) = mrYes then
        Apply('page_delete', TJSONObject.Create(['pages', PageJson(Pages)]));
    daMoveEarlier, daMoveLater:
      begin
        Direction := 1;
        if CommandAction = daMoveEarlier then Direction := -1;
        Apply('page_reorder', TJSONObject.Create(['pages',
          PageJson(MovedOrder(S.Doc.PageCount, Pages, Direction))]));
        FViewer.Page := FViewer.Page + Direction;
      end;
    daReversePages:
      if FOrganizing then Apply('page_reverse', TJSONObject.Create(['pages', PageJson(Pages)]))
      else Apply('page_reverse');
    daDuplicatePages:
      Apply('page_duplicate', TJSONObject.Create(['pages', PageJson(Pages)]));
    daReplacePages:
      if PickFile(False, Files) then
      begin
        Fields := TDialogFields.Create(Field('Source pages', '1-' + IntToStr(Length(Pages))));
        if not EditFields(Self, 'Replace page content', Fields, 'Replace') then Exit;
        Password := '';
        repeat
          try
            Apply('page_replace', TJSONObject.Create(['path', Files[0], 'password', Password,
              'pages', PageJson(Pages), 'from_pages', Fields[0].Value]));
            Break;
          except
            on E: EPdfPassword do
              if not PasswordDialog(Self, 'Unlock source PDF', Password) then Exit;
          end;
        until False;
      end;
    daInsertBlank:
      Apply('page_insert_blank', TJSONObject.Create(['before', FViewer.Page]));
    daInsertPdf:
      if PickFile(False, Files) then
      begin
        Fields := TDialogFields.Create(Field('Pages to insert', 'all'),
          Field('Before page', IntToStr(FViewer.Page)));
        if not EditFields(Self, 'Insert pages from PDF', Fields, 'Insert') then Exit;
        Password := '';
        repeat
          try
            Apply('page_insert_file', TJSONObject.Create(['path', Files[0], 'password', Password,
              'pages', Fields[0].Value, 'before', RequireInt(Fields[1].Value, 'Page',
              1, S.Doc.PageCount + 1)]));
            Break;
          except
            on E: EPdfPassword do
              if not PasswordDialog(Self, 'Unlock source PDF', Password) then Exit;
          end;
        until False;
      end;
    daPageLabel:
      begin
        Fields := TDialogFields.Create(Field('Label', S.Doc.PageLabel(FViewer.Page)));
        if EditFields(Self, 'Set page label', Fields, 'Apply') then
          Apply('page_set_label', TJSONObject.Create(['page', FViewer.Page, 'label', Fields[0].Value]));
      end;
    daNumberPages:
      if NumberPagesDialog(Self, FTheme, S.Doc.PageCount, FViewer.Page, Pages, Options) then
      begin
        Options.Add('doc', S.Number);
        Apply('page_number', Options);
      end;
  end;
end;

procedure TMainWindow.Extract;
const
  NewTab = 'Open selected pages in a new tab';
  MoveTab = 'Open selected pages in a new tab and remove them here';
  Separate = 'Save every selected page as its own file';
  SeparateMove = 'Save separate files and remove their pages here';
var
  Selection, Folder: string;
  Pages: TIntArray;
begin
  Pages := PagesToEdit;
  if not ChooseValue(Self, 'Extract pages', 'Extract the selected pages', NewTab,
    TStringArray.Create(NewTab, MoveTab, Separate, SeparateMove), False, Selection) then Exit;
  if (Selection = Separate) or (Selection = SeparateMove) then
  begin
    Folder := ExtractFileDir(ActiveSession.Path);
    if not SelectDirectory('Save extracted pages to', '', Folder) then Exit;
    Apply('page_extract', TJSONObject.Create(['pages', PageJson(Pages), 'separate', True,
      'out_dir', Folder, 'delete', Selection = SeparateMove]));
  end
  else Apply('page_extract', TJSONObject.Create(['pages', PageJson(Pages), 'delete', Selection = MoveTab]));
end;

procedure TMainWindow.Split;
const
  ByCount = 'Every N pages';
  ByBreaks = 'Before selected pages';
  ByBookmarks = 'At top-level bookmarks';
  BySize = 'Maximum file size';
var
  F: TDialogFields;
  Folder, Mode: string;
  O: TJSONObject;
  Data: TJSONData;
  Limit: Double;
begin
  if not ChooseValue(Self, 'Split document', 'Split method', ByCount,
    TStringArray.Create(ByCount, ByBreaks, ByBookmarks, BySize), False, Mode) then Exit;
  if Mode <> ByBookmarks then
  begin
    if Mode = ByCount then F := TDialogFields.Create(Field('Pages per file', '1'))
    else if Mode = ByBreaks then F := TDialogFields.Create(Field('Insert a break before these pages', '2'))
    else F := TDialogFields.Create(Field('Maximum MiB per file', '10'));
    if not EditFields(Self, 'Split document', F, 'Choose folder') then Exit;
  end;
  Folder := ExtractFileDir(ActiveSession.Path);
  if not SelectDirectory('Choose a folder for the split PDFs', '', Folder) then Exit;
  if Mode = ByCount then O := TJSONObject.Create(['out_dir', Folder,
    'every', RequireInt(F[0].Value, 'Pages per file', 1, MaxPages)])
  else if Mode = ByBreaks then O := TJSONObject.Create(['out_dir', Folder, 'breaks', Trim(F[0].Value)])
  else if Mode = ByBookmarks then O := TJSONObject.Create(['out_dir', Folder, 'bookmarks', True])
  else
  begin
    if not TryStrToFloat(F[0].Value, Limit) then raise EPdf.Create('Enter a maximum size in MiB');
    O := TJSONObject.Create(['out_dir', Folder, 'max_mb', Limit]);
  end;
  Data := Command('doc_split', O);
  try
    UpdateStatus(Format('Wrote %d split PDFs', [TJSONArray(Data).Count]));
  finally
    Data.Free;
  end;
end;

procedure TMainWindow.EditField(Page: Integer; const FieldInfo: TFormField);
var
  D: TDialogFields;
  Value: string;
  Selected: TStringArray;
  Values: TJSONArray;
  Choice: string;
begin
  if not (pcForm in ActiveSession.Doc.Access.Allowed) then Exit;
  if FieldInfo.Name = '' then raise EPdf.Create('The form field does not have a name');
  if not FormWidgetOnScreen(FieldInfo) then raise EPdf.Create('This form field is hidden on screen');
  if (FieldInfo.Flags and 1) <> 0 then raise EPdf.Create('This form field is read-only');
  Value := FieldInfo.Value;
  case FieldInfo.Kind of
    2:
      if (Value = '') or (Value = 'Off') then
      begin
        Value := FieldInfo.ExportValue;
        if Value = '' then Value := 'true';
      end
      else Value := 'Off';
    3:
      begin
        Value := FieldInfo.ExportValue;
        if Value = '' then raise EPdf.Create('This radio choice has no export value');
      end;
    4, 5:
      if (FieldInfo.Kind = 5) and ((FieldInfo.Flags and $200000) <> 0) then
      begin
        if not ChooseValues(Self, 'Fill form field', FieldInfo.Name, FieldInfo.Options, FieldInfo.Selected, Selected) then Exit;
        Values := TJSONArray.Create;
        for Choice in Selected do Values.Add(Choice);
        Apply('form_fill', TJSONObject.Create(['values', TJSONObject.Create([FieldInfo.Name, Values])]));
        UpdateStatus('Updated ' + FieldInfo.Name);
        Exit;
      end
      else if not ChooseValue(Self, 'Fill form field', FieldInfo.Name, Value, FieldInfo.Options,
        (FieldInfo.Flags and $40000) <> 0, Value) then Exit;
    6:
      begin
        if ((FieldInfo.Flags and $1000) <> 0) and ((FieldInfo.Flags and $2000) = 0) then
        begin
          if not EditLongText(Self, 'Fill form field', FieldInfo.Name, Value) then Exit;
        end
        else
        begin
          D := TDialogFields.Create(Field(FieldInfo.Name, Value, (FieldInfo.Flags and $2000) <> 0));
          if not EditFields(Self, 'Fill form field', D, 'Apply') then Exit;
          Value := D[0].Value;
        end;
      end;
    else raise EPdf.Create('This form control cannot be edited in the field editor');
  end;
  Apply('form_fill', TJSONObject.Create(['field', FieldInfo.Name, 'value', Value]));
  UpdateStatus('Updated ' + FieldInfo.Name);
end;

procedure TMainWindow.ConfirmDocumentWebLink(const Address: string);
var
  Url: UnicodeString;
  SchemeEnd: Integer;
  Ch: WideChar;
begin
  if SameText(Copy(Address, 1, 8), 'https://') then SchemeEnd := 8
  else if SameText(Copy(Address, 1, 7), 'http://') then SchemeEnd := 7
  else raise EPdf.Create('This document link must use http or https');
  Url := UTF8Decode(Address);
  if (Length(Url) <= SchemeEnd) or (Length(Url) > 2048) then
    raise EPdf.Create('This document has an invalid web address');
  if Url[SchemeEnd + 1] in ['/', '?', '#'] then
    raise EPdf.Create('This document link is missing a host');
  for Ch in Url do
    case Ord(Ch) of
      0..32, 34, 92, 127..160, $1680, $2000..$200F, $2028..$202F, $205F..$2069, $3000, $FEFF:
        raise EPdf.Create('This document link contains an invalid character');
    end;
  if ConfirmPdfAction(Self, 'Open web link', 'Open this address in your browser?' + LineEnding + Address,
    'Open link', 'Cancel', False, FTheme) = mrYes then
    if PtrUInt(ShellExecuteW(Handle, 'open', PWideChar(Url), nil, nil, SW_SHOWNORMAL)) <= 32 then
      raise EPdf.Create('Windows could not open the link');
end;

procedure TMainWindow.ActivateFormButton(Session: TPdfSession; Page: Integer;
  const FieldName: string; X, Y: Double);
var
  Button: TPdfFormButtonAction;
  Arguments: TJSONObject;
begin
  if not ReadFormButtonAction(Session.Doc, Page, FieldName, X, Y, Button) then Exit;
  try
    case Button.Kind of
      pbaReset:
        begin
          Session.Doc.Require(pcForm);
          if ConfirmPdfAction(Self, 'Reset form fields', 'Restore the fields this button controls to their defaults?',
            'Reset fields', 'Cancel', False, FTheme) <> mrYes then Exit;
          Arguments := TJSONObject.Create(['doc', Session.Number]);
          if Button.Fields <> nil then
          begin
            Arguments.Add('fields', Button.Fields);
            Button.Fields := nil;
          end;
          Apply('form_reset', Arguments);
        end;
      pbaGoTo: ViewerNavigate(FViewer, Button.Page);
      pbaUri: ConfirmDocumentWebLink(Button.Value);
      pbaNamed:
        case Button.Value of
          'Print':
            begin
              Session.Doc.Require(pcPrint);
              DispatchAction(daPrint);
            end;
          'SaveAs': DispatchAction(daSaveAs);
          'FirstPage': ViewerNavigate(FViewer, 1);
          'LastPage': ViewerNavigate(FViewer, Session.Doc.PageCount);
          'NextPage': ViewerNavigate(FViewer, Page + 1);
          'PrevPage': ViewerNavigate(FViewer, Page - 1);
          else UpdateStatus('This form button requests an unsupported command: ' + Button.Value);
        end;
      pbaUnsupported: UpdateStatus('This form button uses an unsupported action: ' + Button.Value);
    end;
  finally
    Button.Fields.Free;
  end;
end;

function TMainWindow.ViewerActivate(Sender: TObject; Page: Integer; X, Y: Double): Boolean;
var
  Destination: TPdfDestination;
  F: TFormField;
  S: TPdfSession;
  Url: string;
begin
  Result := False;
  S := ActiveSession;
  if S = nil then Exit;
  Destination := S.Doc.LinkDestination(Page, X, Y, Url);
  if Destination.Page > 0 then
  begin
    FViewer.RevealDestination(Destination);
    RememberView;
    UpdateStatus;
    Exit(True);
  end;
  if Url <> '' then
  begin
    ConfirmDocumentWebLink(Url);
    Exit(True);
  end;
  for F in S.Doc.FormFields(Page) do
    if FormWidgetOnScreen(F) and (F.Kind in [1..7]) and (X >= F.Bounds.Left) and (X <= F.Bounds.Right) and
      (Y >= F.Bounds.Bottom) and (Y <= F.Bounds.Top) then
    begin
      FViewer.Page := Page;
      if F.Kind = 1 then ActivateFormButton(S, Page, F.Name, X, Y)
      else if (F.Kind = 7) and (F.Value = '') then EditSignature(daSignCertificate, F.Name)
      else if F.Kind in [2..6] then EditField(Page, F);
      Exit(True);
    end;
end;

procedure TMainWindow.ViewerMarkup(Sender: TObject; Page: Integer; const A, B: TPoint; const Path: array of TPoint);
var
  X1, Y1, X2, Y2: Double;
  Box: TPdfRect;
  F: TDialogFields;
  O: TJSONObject;
  Points: TJSONArray;
  Point, LastPoint: TPoint;
  Mode, Content: string;
begin
  Mode := FViewer.Mode;
  if Mode = 'fill-sign' then
  begin
    PlaceFill(Page, B);
    Exit;
  end;
  FViewer.PointToPdf(Page, A, X1, Y1);
  FViewer.PointToPdf(Page, B, X2, Y2);
  if Mode = 'redact' then
  begin
    Box.Left := Min(X1, X2);
    Box.Right := Max(X1, X2);
    Box.Bottom := Min(Y1, Y2);
    Box.Top := Max(Y1, Y2);
    if not HasArea(Box) then Exit;
    Apply('redact_mark', TJSONObject.Create(['page', Page,
      'rect', JsonRect(MapBox(ActiveSession.Doc.DisplayMatrix(Page), Box))]));
    UpdateStatus('Area marked for redaction');
    Exit;
  end;
  if Mode = 'print area' then
  begin
    Box.Left := Min(X1, X2);
    Box.Right := Max(X1, X2);
    Box.Bottom := Min(Y1, Y2);
    Box.Top := Max(Y1, Y2);
    Box := IntersectBox(Box, ActiveSession.Doc.PageBounds(Page));
    if not HasArea(Box) then Exit;
    Box := MapBox(ActiveSession.Doc.DisplayMatrix(Page), Box);
    FViewer.Mode := 'select';
    ChangeVisibility;
    PrintActive(Page, Box);
    Exit;
  end;
  Content := '';
  if (Mode = 'note') or (Mode = 'text box') then
  begin
    F := TDialogFields.Create(Field('Comment', ''));
    if not EditFields(Self, IfThen(Mode = 'note', 'Add note', 'Add text box'), F, 'Add') then Exit;
    Content := F[0].Value;
  end;
  Box.Left := Min(X1, X2);
  Box.Right := Max(X1, X2);
  Box.Bottom := Min(Y1, Y2);
  Box.Top := Max(Y1, Y2);
  if Mode = 'note' then
  begin
    Box.Right := Box.Left + 20;
    Box.Bottom := Box.Top - 20;
  end
  else if Mode = 'text box' then
  begin
    Box.Right := Max(Box.Right, Box.Left + 150);
    Box.Bottom := Min(Box.Bottom, Box.Top - 28);
  end;
  O := TJSONObject.Create(['page', Page, 'type', Mode, 'rect', JsonRect(Box), 'contents', Content,
    'author', FSettings.Data.Get('comment_author', '')]);
  if (Mode = 'ink') or (Mode = 'freehand_highlight') then
  begin
    Points := TJSONArray.Create;
    O.Add('points', Points);
    Points.Add(TJSONArray.Create([X1, Y1]));
    LastPoint := A;
    for Point in Path do
    begin
      if Point = LastPoint then Continue;
      FViewer.PointToPdf(Page, Point, X2, Y2);
      Points.Add(TJSONArray.Create([X2, Y2]));
      LastPoint := Point;
    end;
    if B <> LastPoint then
    begin
      FViewer.PointToPdf(Page, B, X2, Y2);
      Points.Add(TJSONArray.Create([X2, Y2]));
    end;
  end;
  Apply('comment_add', O);
  FViewer.Page := Page;
end;

procedure TMainWindow.AddSelectionMarkup(const Mode: string);
var
  A: TJSONArray;
  Box: TPdfRect;
  P: Integer;
begin
  P := FViewer.SelectionPage;
  if P < 1 then
  begin
    FViewer.Mode := Mode;
    UpdateStatus('Drag a box over the text to mark up');
    Exit;
  end;
  A := TJSONArray.Create;
  for Box in FViewer.SelectedRects do A.Add(JsonRect(Box));
  Apply('comment_add', TJSONObject.Create(['page', P, 'type', Mode, 'quads', A,
    'author', FSettings.Data.Get('comment_author', ''),
    'opacity', IfThen(Mode = 'highlight', 0.36, 1.0)]));
end;

procedure TMainWindow.EditComment(CommandAction: TDesktopAction);
var
  C: TPdfComment;
  Value, Reviewer, Status, ParentId, HistoryText: string;
  Info: TJSONData;
  History: TJSONArray;
  Row: TJSONObject;
  ById: TStringList;
  I, Depth, Index: Integer;
begin
  if (FInspectorActive <> FCommentTab) or not FCommentList.SelectedComment(C) then
    raise EPdf.Create('Select a comment in the Inspector first');
  Reviewer := FSettings.Data.Get('comment_author', '');
  case CommandAction of
    daReply:
      begin
        Value := '';
        if EditLongText(Self, 'Reply to comment', 'Reply', Value) and (Trim(Value) <> '') then
          Apply('comment_add', TJSONObject.Create(['page', C.Page,
            'reply_to', C.Id, 'contents', Value, 'author', Reviewer]));
      end;
    daEditComment:
      begin
        Value := C.Contents;
        if EditLongText(Self, 'Edit comment', 'Comment', Value) then
          Apply('comment_edit', TJSONObject.Create(['page', C.Page,
            'id', C.Id, 'contents', Value]));
      end;
    daDeleteComment:
      if MessageDlg('Delete the selected comment and its replies?', mtConfirmation,
        [mbYes, mbNo], 0) = mrYes then
        Apply('comment_delete', TJSONObject.Create(['page', C.Page, 'id', C.Id]));
    daCommentStatus:
      begin
        Status := LowerCase(C.ReviewState);
        if Status = '' then Status := 'none';
        if ChooseValue(Self, 'Set comment status', 'Review status', Status,
          TStringArray.Create('none', 'accepted', 'rejected', 'cancelled', 'completed'), False, Value) then
          Apply('comment_set_status', TJSONObject.Create(['page', C.Page, 'id', C.Id, 'status', Value, 'author', Reviewer]));
      end;
    daCommentCheck:
      Apply('comment_mark', TJSONObject.Create(['page', C.Page, 'id', C.Id, 'marked', not C.Marked, 'author', Reviewer]));
    daCommentLock:
      Apply('comment_lock', TJSONObject.Create(['page', C.Page, 'id', C.Id, 'locked', (C.Flags and 128) = 0]));
    daCommentHistory:
      begin
        Info := Command('comment_list', TJSONObject.Create(['page', C.Page, 'include_history', True]));
        ById := TStringList.Create;
        try
          History := TJSONArray(Info);
          ById.CaseSensitive := True;
          ById.Sorted := True;
          ById.Duplicates := dupIgnore;
          for I := 0 to History.Count - 1 do ById.AddObject(History.Objects[I].Strings['id'], TObject(PtrInt(I + 1)));
          HistoryText := '';
          for I := 0 to History.Count - 1 do
          begin
            Row := History.Objects[I];
            Status := Row.Strings['state'];
            if Status = '' then Continue;
            ParentId := Row.Strings['parent'];
            for Depth := 0 to 63 do
            begin
              if ParentId = C.Id then
              begin
                Value := Row.Strings['author'];
                if Value <> '' then Status := Status + ' by ' + Value;
                HistoryText := HistoryText + Status + LineEnding;
                Break;
              end;
              Index := ById.IndexOf(ParentId);
              if Index < 0 then Break;
              Index := PtrInt(ById.Objects[Index]) - 1;
              if History.Objects[Index].Strings['state'] = '' then Break;
              ParentId := History.Objects[Index].Strings['parent'];
            end;
          end;
          if HistoryText = '' then HistoryText := 'No review events for this comment.';
        finally
          ById.Free;
          Info.Free;
        end;
        ShowPlainText(Self, 'Review history', HistoryText);
      end;
  end;
end;

procedure TMainWindow.ExchangeComments(CommandAction: TDesktopAction);
var
  Path, FormatName, Password, RepairKey: string;
  Report: TJSONData;
  Reply, Params: TJSONObject;
  Items: TJSONArray;
  C: TPdfComment;
  Selected: TPdfComments;
  Inputs: TDialogFields;
begin
  if CommandAction = daCommentAuthor then
  begin
    Inputs := TDialogFields.Create(Field('Author name', FSettings.Data.Get('comment_author', '')));
    if not EditFields(Self, 'Comment author', Inputs, 'Apply') then Exit;
    if Length(Trim(Inputs[0].Value)) > 1024 then raise EPdf.Create('Comment author exceeds the name limit');
    FSettings.Data.Strings['comment_author'] := Trim(Inputs[0].Value);
    SaveSettings;
    Exit;
  end;
  if CommandAction = daCommentImport then
  begin
    if not PickAny('Comment files|*.xfdf;*.fdf;*.pdf|All files|*.*', Path) then Exit;
    Password := '';
    repeat
      try
        Report := Command('doc_import_data', TJSONObject.Create(['path', Path, 'password', Password]));
        Break;
      except
        on E: EPdfPassword do if not PasswordDialog(Self, 'Password for source PDF', Password) then Exit;
      end;
    until False;
    SyncView;
    ShowInspector(isComments);
    RepairKey := 'import_repairs';
  end
  else
  begin
    if CommandAction = daCommentExportSelected then
    begin
      if FInspectorActive <> FCommentTab then raise EPdf.Create('Open the Comments panel first');
      Selected := FCommentList.SelectedComments;
      if Length(Selected) = 0 then raise EPdf.Create('Select the comments you want to export');
    end;
    if not ChooseValue(Self, 'Export comments', 'File format', 'xfdf',
      TStringArray.Create('xfdf', 'fdf'), False, FormatName) then Exit;
    if not PickSave(ChangeFileExt(ActiveSession.Title, '.' + FormatName),
      UpperCase(FormatName) + ' files|*.' + FormatName, FormatName, Path) then Exit;
    Params := TJSONObject.Create(['path', Path, 'what', 'comments']);
    if Length(Selected) > 0 then
    begin
      Items := TJSONArray.Create;
      Params.Add('selected', Items);
      for C in Selected do Items.Add(TJSONObject.Create(['page', C.Page, 'id', C.Id]));
    end;
    Report := Command('doc_export_data', Params);
    RepairKey := 'export_repairs';
  end;
  try
    Reply := TJSONObject(Report);
    UpdateStatus(Format('%d comments processed', [Reply.Integers['comments']]));
    if Reply.Arrays[RepairKey].Count > 0 then ShowReport(Self, 'Comment exchange details', Report);
  finally
    Report.Free;
  end;
end;

procedure TMainWindow.EditProtection;
var
  Values: TDialogFields;
  Permissions: string;
begin
  Values := TDialogFields.Create(Field('User password (optional)', '', True),
    Field('Owner password', '', True),
    Field('Allowed permissions', 'copy, assemble, modify, comments, forms, print, high'));
  if not EditFields(Self, 'Protect with AES-256', Values, 'Apply') then Exit;
  Permissions := ',' + StringReplace(LowerCase(Values[2].Value), ' ', '',
    [rfReplaceAll]) + ',';
  Apply('doc_protect', TJSONObject.Create(['user_password', Values[0].Value,
    'owner_password', Values[1].Value, 'copy', Pos(',copy,', Permissions) > 0,
    'assemble', Pos(',assemble,', Permissions) > 0, 'modify', Pos(',modify,', Permissions) > 0,
    'comments', Pos(',comments,', Permissions) > 0, 'forms', Pos(',forms,', Permissions) > 0,
    'print', Pos(',print,', Permissions) > 0, 'high_resolution_print', Pos(',high,', Permissions) > 0]));
end;

procedure TMainWindow.SaveAttachment(OpenAfter: Boolean);
var
  I: Integer;
  Target: string;
begin
  I := FAttachments.ItemIndex;
  if (FInspectorActive <> FAttachmentTab) or (I < 0) or (I > High(FAttachmentItems)) then
    raise EPdf.Create('Select an attachment in the Inspector first');
  if not PickSave(ExtractFileName(FAttachmentItems[I]), 'All files|*.*', '', Target) then Exit;
  Apply('attachment_save', TJSONObject.Create(['index', I + 1, 'out', Target]));
  if OpenAfter then
  begin
    if SameText(ExtractFileExt(Target), '.pdf') then OpenPath(Target, FDefaultLayout)
    else
    if PtrUInt(ShellExecuteW(Handle, 'open', PWideChar(UTF8Decode(Target)), nil, nil, SW_SHOWNORMAL)) <= 32 then
      raise EPdf.Create('Windows could not open the saved attachment');
  end;
  UpdateStatus('Saved ' + ExtractFileName(Target));
end;

procedure TMainWindow.RecognizeScan(Folder: Boolean);
var
  Options: TOcrOptions;
  Pages: TIntArray;
  Recognized: TOcrPages;
  RecognizedPage: TOcrPage;
  Source, Destination, DocumentId: string;
  PageCount, PageNumber, Version, Skipped: Integer;
  Session: TPdfSession;
  Editable, AllowEditable: Boolean;
begin
  PageCount := 0;
  PageNumber := 0;
  Version := 0;
  AllowEditable := False;
  if not Folder then
  begin
    Session := ActiveSession;
    if Session = nil then Exit;
    Session.Doc.Require(pcModify);
    DocumentId := Session.Id;
    Version := Session.Version;
    PageCount := Session.Doc.PageCount;
    PageNumber := FViewer.Page;
    AllowEditable := pcCopy in Session.Doc.Access.Allowed;
  end;
  if not ConfigureOcr(Self, FTheme, FSettings.Data, Folder, PageCount, PageNumber, AllowEditable,
    Options, Pages, Editable) then Exit;
  if Folder then
  begin
    Source := '';
    Destination := '';
    if not SelectDirectory('Select a folder of scanned PDFs', '', Source) then Exit;
    if not SelectDirectory('Select a different output folder', '', Destination) then Exit;
    StoreOcrSelection(FSettings.Data, Options, Editable, True, AllowEditable);
    UpdateStatus(RunOcrFolder(Self, Source, Destination, Options));
    Exit;
  end;
  Session := FWorkspace.Find(DocumentId);
  if Session.Version <> Version then raise EPdf.Create('The PDF changed while setting up recognition. Start OCR again.');
  StoreOcrSelection(FSettings.Data, Options, Editable, False, AllowEditable);
  if ReviewScan(Self, FCommands, FSettings, Session, Pages, Options, FTheme, Editable, Recognized, Destination) then
  begin
    if Editable then OpenPath(Destination, FDefaultLayout)
    else
    begin
      FCommands.CommitOcr(Session, Recognized);
      SyncView;
      Skipped := 0;
      for RecognizedPage in Recognized do
        if RecognizedPage.SkipReason <> '' then Inc(Skipped);
      if Skipped > 0 then UpdateStatus(Format('Searchable OCR text added (%d skipped)', [Skipped]))
      else UpdateStatus('Searchable OCR text added');
    end;
  end;
end;

{$I pcmain_extras.inc}

procedure TMainWindow.RunAction(Sender: TObject);
begin
  try
    DispatchAction(TDesktopAction(TComponent(Sender).Tag));
  except
    on E: Exception do ShowError(E.Message);
  end;
end;

procedure TMainWindow.DispatchAction(CommandAction: TDesktopAction);
var
  S: TPdfSession;
  Paths: TStringArray;
  Path, Mode, Extension, ExportFilter, HtmlMode: string;
  Item: TDesktopAction;
  Palette: TPaletteItems;
  Info: TJSONData;
  OpenInfo: TJSONData;
  Changes: TJSONObject;
  I, N: Integer;
begin
  if not AllowAction(CommandAction) then Exit;
  S := ActiveSession;
  case CommandAction of
    daOpen: if PickFile(True, Paths) then OpenPaths(Paths, FDefaultLayout);
    daNew: Apply('doc_create');
    daSave: SaveView(FView, False);
    daSaveAs: SaveView(FView, True);
    daScrollSpeed:
      if ChooseValue(Self, 'Scroll speed', 'Mouse wheel and arrow keys', ScrollSpeedNames[FViewer.ScrollSpeed],
        TStringArray.Create(ScrollSpeedNames[ssSlow], ScrollSpeedNames[ssNormal], ScrollSpeedNames[ssFast]),
        False, Mode) then FViewer.ScrollSpeed := ParseScrollSpeed(Mode);
    daClose: CloseView(FViews.IndexOf(FView));
    daCloseAll: CloseAllViews;
    daRenameTab: RenameView(FView);
    daReloadFile: ReloadView(FView, False);
    daRevisions: ShowRevisions;
    daReopen:
      begin
        Path := FClosed;
        OpenPath(Path, FDefaultLayout);
        if (ActiveSession <> nil) and SamePath(ActiveSession.Path, Path) then FClosed := '';
      end;
    daReveal: RevealView(FViews.IndexOf(FView));
    daUndo: Apply('doc_undo');
    daRedo: Apply('doc_redo');
    daCopy:
      if FViewer.SelectedText <> '' then
      begin
        S.Doc.Require(pcCopy);
        Clipboard.AsText := FViewer.SelectedText;
        UpdateStatus('Copied selected text');
      end;
    daFind, daFindReplace:
      begin
        if not FFindShown then
        begin
          FFindShown := True;
          FindChanged(Self);
        end;
        FReplaceShown := CommandAction = daFindReplace;
        FOrganizing := False;
        ChangeVisibility;
        FFind.SetFocus;
        FFind.SelectAll;
      end;
    daFindNext: StepMatch(1);
    daFindPrevious: StepMatch(-1);
    daPalette:
      begin
        SetLength(Palette, Ord(High(TDesktopAction)) + 1);
        I := 0;
        for Item := Low(TDesktopAction) to High(TDesktopAction) do
          if Item <> daPalette then
          begin
            Palette[I].Id := Ord(Item);
            Palette[I].LabelText := FActions[Item].Caption;
            Palette[I].Section := PaletteSection(Item);
            Palette[I].Keywords := ActionIds[Item];
            Palette[I].Glyph := ToolGlyph(Item);
            Palette[I].Enabled := AllowAction(Item);
            Inc(I);
          end;
        SetLength(Palette, I);
        if CommandPalette(Self, Palette, FTheme, FDark, FBar.Top + FBar.Height + 12, N) then
          DispatchAction(TDesktopAction(N));
      end;
    daTools: FToolsShown := not FToolsShown;
    daInspector: FInspectorShown := not FInspectorShown;
    daRead:
      begin
        FReading := not FReading;
        if FReading then FOrganizing := False;
      end;
    daFull: ToggleScreenMode(smFullMenu);
    daPresentation: ToggleScreenMode(smPresentation);
    daDark:
      begin
        FDark := not FDark;
        if FDark then FSettings.Data.Strings['theme'] := 'dark'
        else FSettings.Data.Strings['theme'] := 'light';
        SetTheme;
      end;
    daPreferences: ShowPreferences;
    daContinuous: FViewer.Layout := vlContinuous;
    daSingle: FViewer.Layout := vlSingle;
    daTwoUp: FViewer.Layout := vlTwoUp;
    daTwoUpContinuous: FViewer.Layout := vlTwoUpContinuous;
    daTwoUpCover: FViewer.Layout := vlTwoUpCover;
    daTwoUpContinuousCover: FViewer.Layout := vlTwoUpContinuousCover;
    daFitPage: FViewer.FitPage;
    daFitWidth: FViewer.FitWidth;
    daFitHeight: FViewer.Zoom := -2;
    daZoomIn: FViewer.Zoom := FViewer.EffectiveZoom * 1.2;
    daZoomOut: FViewer.Zoom := FViewer.EffectiveZoom / 1.2;
    daViewRotate: FViewer.Rotation := FViewer.Rotation + 1;
    daPrevious: FViewer.StepReadingPage(-1);
    daNext: FViewer.StepReadingPage(1);
    daPreviousView: StepViewHistory(False);
    daNextView: StepViewHistory(True);
    daEditToolbar: FQuickTools.ShowEditor;
    daOrganize:
      begin
        FOrganizing := not FOrganizing;
        if FOrganizing then FReading := False;
      end;
    daRotatePages, daDeletePages, daMoveEarlier, daMoveLater, daInsertBlank, daInsertPdf, daPageLabel,
    daReversePages, daDuplicatePages, daReplacePages, daNumberPages:
      MutatePages(CommandAction);
    daCombine: ShowCombineWorkspace;
    daCompare: CompareFiles;
    daExtract: Extract;
    daSplit: Split;
    daShortcuts: ShowShortcuts(Self);
    daProperties, daSecurityInfo:
      begin
        Info := Command('doc_info', TJSONObject.Create(['fonts', True]));
        try
          OpenInfo := Command('doc_initial_view', nil);
          try
            TJSONObject(Info).Add('initial_view', TJSONObject(OpenInfo).Objects['initial_view'].Clone);
          finally
            OpenInfo.Free;
          end;
          if PropertiesDialog(Self, TJSONObject(Info), pcModify in S.Doc.Access.Allowed, Changes, CommandAction = daSecurityInfo) then
            Apply('doc_set_metadata', Changes);
        finally
          Info.Free;
        end;
      end;
    daProtect: EditProtection;
    daUnlock:
      if PasswordDialog(Self, 'Unlock owner permissions', Path) then
        Apply('doc_unlock', TJSONObject.Create(['password', Path]));
    daUnprotect:
      if MessageDlg('Remove password protection from the current PDF?', mtConfirmation,
        [mbYes, mbNo], 0) = mrYes then Apply('doc_unprotect');
    daSelect:
      begin
        FViewer.Mode := 'select';
        FreeAndNil(FFillDraft);
      end;
    daHand: FViewer.Mode := 'hand';
    daHighlight: AddSelectionMarkup('highlight');
    daUnderline: AddSelectionMarkup('underline');
    daStrikeout: AddSelectionMarkup('strikeout');
    daNote, daSquare, daCircle, daLine, daInk, daFreehandHighlight, daTextBox:
      begin
        case CommandAction of
          daNote: Mode := 'note';
          daSquare: Mode := 'rectangle';
          daCircle: Mode := 'ellipse';
          daLine: Mode := 'line';
          daInk: Mode := 'ink';
          daFreehandHighlight: Mode := 'freehand_highlight';
          else Mode := 'text box';
        end;
        FViewer.Mode := Mode;
        if FViewer.CanFocus then FViewer.SetFocus;
      end;
    daReply, daEditComment, daDeleteComment, daCommentStatus, daCommentCheck, daCommentLock,
    daCommentHistory: EditComment(CommandAction);
    daCommentImport, daCommentExport, daCommentExportSelected, daCommentAuthor: ExchangeComments(CommandAction);
    daEditForm:
      begin
        I := FFields.ItemIndex;
        if (FInspectorActive <> FFormTab) or (I < 0) or (I > High(FFormItems)) then
          raise EPdf.Create('Select a field in the Inspector first');
        EditField(FViewer.Page, FFormItems[I]);
      end;
    daClearForm:
      if MessageDlg('Reset editable fields to their original values?', mtConfirmation,
        [mbYes, mbNo], 0) = mrYes then Apply('form_clear');
    daLayer:
      begin
        I := FLayers.ItemIndex;
        if (FInspectorActive <> FLayerTab) or (I < 0) or (I > High(FLayerItems)) then
          raise EPdf.Create('Select a layer in the Inspector first');
        Apply('layer_set', TJSONObject.Create(['index', I + 1, 'visible', not FLayerItems[I].Visible]));
      end;
    daAttachment: SaveAttachment(False);
    daOpenAttachment: SaveAttachment(True);
    daExportPng:
      if ChooseValue(Self, 'Export page image', 'File format', 'png',
        TStringArray.Create('png', 'jpeg', 'tiff'), False, Mode) then
      begin
        ExportFilter := UpperCase(Mode) + ' images|*.' + Mode;
        if PickSave(ChangeFileExt(S.Title, '.' + Mode), ExportFilter, Mode, Path) then
          Apply('page_render', TJSONObject.Create(['out', Path, 'page', FViewer.Page, 'format', Mode]));
      end;
    daExportText:
      if ChooseValue(Self, 'Export document text', 'File format', 'text',
        TStringArray.Create('text', 'docx', 'pptx', 'html', 'rtf', 'md'), False, Mode) then
      begin
        Extension := Mode;
        if Mode = 'text' then Extension := 'txt';
        ExportFilter := UpperCase(Extension) + ' files|*.' + Extension;
        HtmlMode := 'rich';
        if (Mode = 'html') and not ChooseValue(Self, 'Export HTML', 'Layout and styling', 'rich',
          TStringArray.Create('rich', 'simple'), False, HtmlMode) then Exit;
        if not PickSave(ChangeFileExt(S.Title, '.' + Extension), ExportFilter, Extension, Path) then Exit;
        if FWorkspace.FindPath(AbsolutePath(Path)) <> nil then raise EPdf.Create('Choose an output that is not an open PDF');
        if Mode = 'text' then Apply('doc_export_text', TJSONObject.Create(['out', Path, 'format', Mode]))
        else
        begin
          Info := ExportDocumentFile(Self, S, Path, HtmlMode, FTheme);
          try
            if Info <> nil then
            begin
              UpdateStatus('Exported ' + ExtractFileName(Path));
              if TJSONObject(Info).Arrays['warnings'].Count > 0 then ShowReport(Self, 'Export details', Info);
            end;
          finally
            Info.Free;
          end;
        end;
      end;
    daOcr: RecognizeScan(False);
    daOcrFolder: RecognizeScan(True);
    daEnhanceScan: EnhanceScan;
    daEnhanceCamera: EnhanceCamera;
    daEditContent:
      begin
        FOrganizing := False;
        FViewer.Mode := 'edit content';
        ChangeVisibility;
        if FViewer.CanFocus then FViewer.SetFocus;
        UpdateStatus('Select an image or double-click text to edit it');
      end;
    daChooseArtwork: ChooseArtwork;
    daRedactArea, daRedactSearch, daRedactClear, daRedactExport: RedactionAction(CommandAction);
    daFromText, daFromImage, daFromClipboard, daAddText, daEditText, daAddImage, daAddLink,
    daCrop, daFlatten, daDecorate, daReduce: EditContent(CommandAction);
    daTypedSignature, daFillInitials, daFillText, daFillDate, daFillCheck, daFillCross,
    daFillDot, daFillLine, daFillLock, daFillPreferences, daFillMove: BeginFillAction(CommandAction);
    daAddBookmark, daEditBookmark, daDeleteBookmark, daAddAttachment, daDeleteAttachment,
    daLanguage, daA11y, daA11yAlt, daSanitize: EditStructure(CommandAction);
    daPrint: PrintActive(0, Default(TPdfRect));
    daPrintArea:
      begin
        FOrganizing := False;
        FReading := False;
        FViewer.Mode := 'print area';
        ChangeVisibility;
        if FViewer.CanFocus then FViewer.SetFocus;
        UpdateStatus('Drag over the area to print, or press Enter to enter its bounds');
      end;
    daSignCertificate, daVerifySignatures: EditSignature(CommandAction);
    daFormCreate, daFormImport, daFormExport, daFormProperties, daFormDelete, daFormTabOrder:
      EditFormDefinition(CommandAction);
    daAccessibleText: ShowPlainText(Self, 'Page ' + S.Doc.PageLabel(FViewer.Page) + ' text',
      S.Doc.Text(FViewer.Page));
    daQuit:
      begin
        Close;
        Exit;
      end;
  end;
  ChangeVisibility;
  UpdateCommands;
  RememberView;
end;

procedure TMainWindow.KeyDown(var Key: Word; Shift: TShiftState);
var
  A: TDesktopAction;
  Binding: TShortCut;
  I: Integer;
begin
  if (Key = VK_ESCAPE) and (FQuickTools <> nil) and FQuickTools.Editing then
  begin
    Key := 0;
    FQuickTools.CloseEditor(Self);
    Exit;
  end;
  if (FInlineText <> nil) and FInlineText.Visible then
  begin
    FInlineText.HandleKey(Key, Shift);
    if Key = 0 then Exit;
  end;
  if FBar.Visible and (((Key = VK_F10) and (Shift = [])) or (Shift = [ssAlt])) then
    for I := 0 to High(FMenuButtons) do
      if ((Key = VK_F10) and (I = 0)) or
         (Key = Ord(UpCase(FMenuButtons[I].Caption[1]))) then
      begin
        Key := 0;
        if FMenuButtons[I].Visible then FMenuButtons[I].SetFocus else FCompactMenu.SetFocus;
        if FMenuButtons[I].Visible then ShowMenu(FMenuButtons[I]) else ShowMenu(FCompactMenu);
        Exit;
      end;
  if (Shift = [ssAlt]) and (Key in [VK_LEFT, VK_RIGHT]) and (FView <> nil) then
  begin
    if Key = VK_LEFT then DispatchAction(daPreviousView) else DispatchAction(daNextView);
    Key := 0;
    Exit;
  end;
  if (Key = VK_RETURN) and (Shift = []) and (ActiveControl = FViewer) and (FViewer.Mode = 'print area') then
  begin
    Key := 0;
    try
      PrintAreaDialog;
    except
      on E: Exception do ShowError(E.Message);
    end;
    Exit;
  end;
  if not ((ActiveControl is TCustomEdit) and (ssCtrl in Shift) and
    (Key in [VK_A, VK_C, VK_V, VK_X, VK_Y, VK_Z])) then
  begin
    Binding := ShortCut(Key, Shift);
    if Binding <> 0 then
      for A := Low(TDesktopAction) to High(TDesktopAction) do
        if (FActions[A].ShortCut = Binding) and FActions[A].Enabled then
        begin
          Key := 0;
          FActions[A].Execute;
          Exit;
        end;
  end;
  if (Key = VK_ESCAPE) and (ActiveControl <> FFind) and (ActiveControl <> FReplaceText) and
    (ActiveControl <> FOutlineFind) and (ActiveControl <> FCommentFind) then
  begin
    if FScreenMode = smPresentation then
    begin
      if FViewer.SelectedText <> '' then FViewer.ClearSelection
      else if FFindShown then HideFind(Self)
      else if FSettings.Data.Get('full_screen_escape', True) then DispatchAction(daPresentation);
    end
    else if FReading then DispatchAction(daRead)
    else if FScreenMode = smFullMenu then DispatchAction(daFull)
    else if FOrganizing then DispatchAction(daOrganize)
    else if FViewer.Mode <> 'select' then DispatchAction(daSelect)
    else
    begin
      inherited KeyDown(Key, Shift);
      Exit;
    end;
    Key := 0;
  end
  else if (Key = VK_K) and (ssCtrl in Shift) and FReading then
  begin
    DispatchAction(daPalette);
    Key := 0;
  end
  else inherited KeyDown(Key, Shift);
end;

procedure TMainWindow.AutoSaveTick(Sender: TObject);
var
  I: Integer;
  V: TDocumentView;
begin
  RememberView;
  for I := 0 to FViews.Count - 1 do
  begin
    V := ViewAt(I);
    if V.RecoveryVersion = V.Session.Version then Continue;
    try
      FSettings.Capture(V.Session, V.Page);
      V.RecoveryVersion := V.Session.Version;
    except
      on E: Exception do ViewerError(Self, 'Autosave failed. ' + E.Message);
    end;
  end;
end;

procedure TMainWindow.WatchFileTick(Sender: TObject);
begin
  if (FView <> nil) and FInitialized and FSettings.Data.Get('reload_changed_files', True) and
    (ControlForm = Self) and not FView.ReloadNoticeShown and
    FView.Session.DiskChanged then ReloadView(FView, True);
end;

procedure TMainWindow.SaveSettings;
var
  FileList, Recent: TJSONArray;
  I: Integer;
  Path: string;
  V: TDocumentView;
begin
  RememberView;
  FSettings.Data.Booleans['tools_open'] := FToolsShown;
  FSettings.Data.Booleans['inspector_open'] := FInspectorShown;
  FSettings.Data.Integers['panel_ppi'] := 96;
  FSettings.Data.Integers['tools_width'] := FPreferredTools;
  FSettings.Data.Integers['inspector_width'] := FPreferredInspector;
  FSettings.Data.Booleans['dark'] := FDark;
  FSettings.Data.Integers['layout'] := Ord(FDefaultLayout);
  FSettings.Data.Integers['scroll_speed'] := Ord(FViewer.ScrollSpeed);
  Recent := TJSONArray.Create;
  for Path in FRecentFiles do Recent.Add(Path);
  FSettings.Data.Arrays['recent'] := Recent;
  FileList := TJSONArray.Create;
  for I := 0 to FViews.Count - 1 do
  begin
    V := ViewAt(I);
    RememberFileView(V);
    if V.Session.Path <> '' then FileList.Add(TJSONObject.Create(['path', V.Session.Path,
      'page', V.Page, 'layout', Ord(V.Layout), 'zoom', V.Zoom, 'rotation', V.Rotation,
      'active', V = FView]));
  end;
  FSettings.Data.Arrays['tabs'] := FileList;
  FSettings.Save;
end;

procedure TMainWindow.RestoreRecoveries;
var
  Id, Password: string;
  Info: TJSONObject;
  V: TDocumentView;
begin
  for Id in FSettings.Recoveries do
  begin
    try
      Info := FSettings.RecoveryInfo(Id);
      try
        if not Visible then Show;
        if not RecoverChangesDialog(Self, Info.Get('title', 'a PDF')) then Continue;
        Password := '';
        repeat
          try
            V := AddView(FSettings.Restore(FWorkspace, Id, Password), FDefaultLayout);
            V.Page := Info.Get('page', 1);
            SyncView;
            Break;
          except
            on E: EPdfPassword do
              if not PasswordDialog(Self, 'Unlock recovery snapshot', Password) then Break;
          end;
        until False;
      finally
        Info.Free;
      end;
    except
      on E: Exception do ShowError('Could not recover the document. ' + E.Message);
    end;
  end;
end;

procedure TMainWindow.Start(const Files: TStringArray; TwoPaged, LayoutGiven, DefaultGiven: Boolean;
  Layout, DefaultLayout: TViewLayout);
var
  SavedPath: string;
  Item: TJSONData;
  Rows: TJSONArray;
  I: Integer;
  Saved, Row: TJSONObject;
  V: TDocumentView;
  ViewLayout: TViewLayout;
  Recovered: TPdfSession;
begin
  FInitialized := True;
  SetTheme;
  Item := FSettings.Data.Find('recent');
  if (Item <> nil) and (Item.JSONType = jtArray) then
  begin
    Rows := TJSONArray(Item);
    for I := Min(Rows.Count, EnsureRange(FSettings.Data.Get('recent_limit', DefaultRecentFiles), 0, 50)) - 1 downto 0 do
      if Rows[I].JSONType = jtString then RecordRecent(Rows[I].AsString);
  end;
  if DefaultGiven then FDefaultLayout := DefaultLayout;
  RestoreRecoveries;
  Recovered := ActiveSession;
  Item := FSettings.Data.Find('tabs');
  if FSettings.Data.Get('reopen_last_session', False) and (Item <> nil) and (Item.JSONType = jtArray) then
  begin
    Saved := nil;
    Rows := TJSONArray(Item);
    for I := 0 to Rows.Count - 1 do
    begin
      Item := Rows[I];
      if Item.JSONType <> jtObject then Continue;
      Row := TJSONObject(Item);
      SavedPath := Row.Get('path', '');
      if (SavedPath = '') or not FileExists(SavedPath) or (FWorkspace.FindPath(SavedPath) <> nil) then Continue;
      try
        OpenPath(SavedPath, FDefaultLayout, False);
        V := FindView(FWorkspace.FindPath(SavedPath));
        if V = nil then Continue;
        if Row.Get('active', False) then Saved := Row;
      except
        on E: Exception do ViewerError(Self, E.Message);
      end;
    end;
    if Saved <> nil then
    begin
      FWorkspace.Active := FWorkspace.FindPath(Saved.Get('path', ''));
      SyncView;
    end;
  end;
  ViewLayout := FDefaultLayout;
  if TwoPaged then ViewLayout := vlTwoUp;
  if LayoutGiven then ViewLayout := Layout;
  OpenPaths(Files, ViewLayout, not (TwoPaged or LayoutGiven));
  if (Length(Files) = 0) and (Recovered <> nil) then
  begin
    FWorkspace.Active := Recovered;
    SyncView;
  end;
  if LayoutGiven and (Length(Files) = 0) and (ActiveSession <> nil) then FViewer.Layout := Layout;
  RememberView;
  UpdateCommands;
  UpdateStatus;
  SetTheme;
end;

procedure TMainWindow.StartControl(Port: Word; const TokenFile: string);
begin
  FControl := TControlServer.Create(Port, TokenFile, @ControlRequest);
  FControl.NotifyWindow(Handle);
  FControlTimer := TTimer.Create(Self);
  FControlTimer.Interval := 250;
  FControlTimer.OnTimer := @PollControl;
  FControlTimer.Enabled := True;
end;

procedure TMainWindow.ControlReady(var Message: TLMessage);
begin
  Message.Result := 0;
  PollControl(nil);
end;

procedure TMainWindow.PollControl(Sender: TObject);
begin
  if FControl <> nil then FControl.Poll;
  if FQuitRequested then
  begin
    FQuitRequested := False;
    Close;
  end;
end;

procedure TMainWindow.QueuedAction(Value: PtrInt);
begin
  FActions[TDesktopAction(Value)].Execute;
end;

function TMainWindow.ControlForm: TCustomForm;
begin
  Result := Screen.ActiveCustomForm;
  if (Result = nil) or (Result = Self) or not Result.Visible or not (fsModal in Result.FormState) then
    Result := Self;
end;

function TMainWindow.ControlState: TJSONObject;
var
  ActiveInfo, Row: TJSONObject;
  Tabs, Picked: TJSONArray;
  I, ArtworkPage: Integer;
  Artwork: TArtwork;
  Viewport: TRect;
  Origin: TPoint;
  S: TPdfSession;
  SaveTiming: TSaveTiming;
  Scroll: TScrollStatistics;

  function FindElapsed(Timestamp: QWord): Double;
  begin
    if (FFindInputAt = 0) or (Timestamp < FFindInputAt) then Exit(-1);
    Result := (Timestamp - FFindInputAt) / 1000.0;
  end;

begin
  Result := TJSONObject.Create;
  S := ActiveSession;
  Tabs := TJSONArray.Create;
  Result.Add('documents', Tabs);
  for I := 0 to FViews.Count - 1 do
  begin
    Row := SessionSummary(ViewAt(I).Session);
    Row.Add('active', ViewAt(I) = FView);
    Tabs.Add(Row);
  end;
  if S = nil then Result.Add('active', TJSONNull.Create)
  else
  begin
    ActiveInfo := SessionSummary(S);
    ActiveInfo.Add('page', FViewer.Page);
    ActiveInfo.Add('page_label', S.Doc.PageLabel(FViewer.Page));
    ActiveInfo.Add('rotation', FViewer.Rotation * 90);
    ActiveInfo.Add('layout', LayoutNames[FViewer.Layout]);
    ActiveInfo.Add('zoom', FViewer.EffectiveZoom);
    ActiveInfo.Add('thumbnail_zoom', FThumbs.ThumbnailZoom);
    ActiveInfo.Add('highlight_fields', FViewer.HighlightFields);
    ActiveInfo.Add('render_quality', FViewer.PageRenderQuality);
    Scroll := FViewer.ScrollStatistics;
    ActiveInfo.Add('scroll', TJSONObject.Create(['x', FViewer.OffsetX, 'y', FViewer.OffsetY,
      'frames', Scroll.Frames, 'inputs', Scroll.Inputs, 'delta_x', Scroll.DeltaX, 'delta_y', Scroll.DeltaY,
      'interruptions', Scroll.Interruptions, 'resizes', Scroll.Resizes,
      'last_frame_ms', Scroll.LastFrameMs, 'max_frame_ms', Scroll.MaxFrameMs]));
    SaveTiming := S.SaveTiming;
    if SaveTiming.TotalMs > 0 then
      ActiveInfo.Add('save_timing', TJSONObject.Create(['prepare_ms', SaveTiming.PrepareMs,
        'precheck_ms', SaveTiming.VerifyMs, 'conflict_check_ms', SaveTiming.ConflictCheckMs,
        'temporary_file_ms', SaveTiming.TemporaryFileMs, 'validation_ms', SaveTiming.ValidationMs,
        'total_ms', SaveTiming.TotalMs]));
    if FFindShown and (FQuery <> '') then
      ActiveInfo.Add('find', TJSONObject.Create(['matches', Length(FMatches),
        'complete', not FFindPending, 'start_ms', FindElapsed(FFindStartedAt),
        'cached_pages', FFindCachedPages,
        'first_match_ms', FindElapsed(FFindFirstAt),
        'highlight_painted_ms', FindElapsed(FViewer.FirstMatchPaintAt)]));
    Viewport := FViewer.ViewportPageBounds;
    Origin := ScreenToClient(FViewer.ClientToScreen(Types.Point(0, 0)));
    ActiveInfo.Add('page_viewport', TJSONObject.Create(['x', Origin.X + Viewport.Left,
      'y', Origin.Y + Viewport.Top, 'width', Viewport.Width, 'height', Viewport.Height]));
    if FViewer.SelectedArtwork(ArtworkPage, Artwork) then
      ActiveInfo.Add('selected_artwork', TJSONObject.Create(['page', ArtworkPage, 'image', Artwork.Number,
        'rect', JsonRect(MapBox(S.Doc.DisplayMatrix(ArtworkPage), Artwork.Bounds))]));
    Picked := PageJson(PagesToEdit);
    ActiveInfo.Add('selected_pages', Picked);
    ActiveInfo.Add('encrypted', S.Doc.Access.Encrypted);
    Result.Add('active', ActiveInfo);
  end;
  Result.Add('tools', TJSONObject.Create(['open', FToolsShown, 'width', FTools.Width,
    'mode', ModeLabels[FToolMode], 'edge', IfThen(FTools.Align = alLeft, 'left', 'right')]));
  Result.Add('inspector', TJSONObject.Create(['open', FInspectorShown, 'width', FInspector.Width,
    'panel', FInspectorTitle.Caption, 'comment_threads', FCommentList.ThreadCount,
    'visible_comments', FCommentList.VisibleCount]));
  Result.Add('rail_side', IfThen(FInspectorRail.Align = alLeft, 'left', 'right'));
  Result.Add('window', TJSONObject.Create(['width', ClientWidth, 'height', ClientHeight,
    'maximized', WindowState = wsMaximized, 'fullscreen', FScreenMode <> smWindowed,
    'presentation', FScreenMode = smPresentation,
    'pixels_per_point', PixelsPerInch / 96]));
  Result.Add('read_mode', FReading);
  Result.Add('organize', FOrganizing);
  Result.Add('theme', IfThen(FDark, 'dark', 'light'));
  Result.Add('scroll_speed', LowerCase(ScrollSpeedNames[FViewer.ScrollSpeed]));
  Result.Add('notice', FStatus.Caption);
  Result.Add('error', FLastError);
  Result.Add('modal', (ControlForm <> Self) or not IsWindowEnabled(Handle));
end;

function NameOf(Control: TControl): string;
begin
  Result := Control.AccessibleName;
  if Result <> '' then Exit;
  if Control is TCustomLabel then Exit(TLabel(Control).Caption);
  if Control is TChromeButton then Exit(TChromeButton(Control).Caption);
  if Control is TButton then Exit(TButton(Control).Caption);
  if Control is TTabSheet then Exit(TTabSheet(Control).Caption);
  if Control is TCustomForm then Exit(TCustomForm(Control).Caption);
  Result := Control.Name;
end;

function RoleOf(Control: TControl): string;
begin
  if (Control is TButton) or (Control is TChromeButton) then Exit('button');
  if Control is TCheckBox then Exit('checkbox');
  if Control is TRadioButton then Exit('radio');
  if Control is TCustomEdit then Exit('textbox');
  if Control is TTreeView then Exit('tree');
  if Control is TListBox then Exit('listbox');
  if Control is TListView then Exit('list');
  if Control is TComboBox then Exit('combobox');
  if (Control is TTabControl) or (Control is TDocumentStrip) then Exit('tablist');
  if Control is TPageControl then Exit('tablist');
  if Control is TTabSheet then Exit('tabpanel');
  if (Control is TStatusBar) or (Control.AccessibleName = 'Document status') then Exit('status');
  if Control is TPageView then Exit('document');
  if Control is TPageGrid then Exit('grid');
  if Control is TSplitter then Exit('separator');
  if Control is TCustomLabel then Exit('text');
  if Control is TCustomForm then Exit('window');
  Result := 'group';
end;

function ClickableWidget(Control: TControl): Boolean;
begin
  Result := (Control is TButton) or (Control is TChromeButton) or
    (Control is TCheckBox) or (Control is TRadioButton);
end;

function ControlId(Control: TControl): string;
begin
  Result := IntToHex(PtrUInt(Control), SizeOf(Pointer) * 2);
end;

procedure TMainWindow.QueuedChromeClick(Value: PtrInt);
var
  Params: TJSONObject;
  W: TWinControl;
begin
  Params := TJSONObject.Create(['id', IntToHex(PtrUInt(Value), SizeOf(Pointer) * 2)]);
  try
    try
      W := ControlControl(Params, False);
      if W is TChromeButton then TChromeButton(W).Press;
    except
      on E: Exception do ViewerError(Self, E.Message);
    end;
  finally
    Params.Free;
  end;
end;

function WidgetValue(Control: TControl): string;
begin
  Result := '';
  if (Control is TEdit) and (TEdit(Control).PasswordChar = #0) then
    Result := TEdit(Control).Text
  else if Control is TMemo then Result := TMemo(Control).Text
  else if Control is TComboBox then Result := TComboBox(Control).Text
  else if Control is TLabel then Result := TLabel(Control).Caption
  else if Control is TStatusBar then Result := TStatusBar(Control).SimpleText;
end;

function TMainWindow.ControlInspect(Params: TJSONObject): TJSONArray;
var
  Form: TCustomForm;
  Origin: TPoint;
  Query, RoleFilter: string;
  FocusOnly, FocusValue: Boolean;
  Limit: Integer;

  procedure OutlineRows(Tree: TBookmarkTree; Depth: Integer);
  var
    Node: TTreeNode;
    Box: TRect;
    Offset: TPoint;
    Focused: Boolean;
  begin
    if (RoleFilter <> '') and (RoleFilter <> 'treeitem') then Exit;
    Offset := Tree.ClientToScreen(Types.Point(0, 0));
    Node := Tree.TopItem;
    while (Node <> nil) and (Result.Count < Limit) do
    begin
      Box := Node.DisplayRect(False);
      if Box.Top >= Tree.ClientHeight then Break;
      Focused := Tree.Focused and Node.Selected;
      if ((Query = '') or (Pos(Query, LowerCase(Node.Text + ' treeitem')) > 0))
        and (not FocusOnly or (Focused = FocusValue)) then
        Result.Add(TJSONObject.Create(['label', Node.Text, 'role', 'treeitem',
          'depth', Depth + Node.Level, 'value', TBookmarkNode(Node).PageLabel,
          'selected', Node.Selected, 'expanded', Node.Expanded, 'has_children', Node.HasChildren,
          'focused', Focused, 'enabled', Tree.Enabled, 'clickable', True,
          'rect', TJSONObject.Create(['x', Offset.X - Origin.X + Box.Left, 'y', Offset.Y - Origin.Y + Box.Top,
          'width', Box.Width, 'height', Box.Height])]));
      Node := Node.GetNextVisible;
    end;
  end;

  procedure Visit(Control: TControl; Depth: Integer);
  var
    Name, Role: string;
    J: Integer;
    P: TPoint;
    Focusable, Focused, Enabled: Boolean;
    Row: TJSONObject;
  begin
    if not Control.Visible or (Result.Count >= Limit) then Exit;
    Enabled := Control.Enabled;
    Name := NameOf(Control);
    Role := RoleOf(Control);
    Focusable := (Control is TWinControl) and TWinControl(Control).TabStop and TWinControl(Control).CanFocus;
    Focused := (Control is TWinControl) and TWinControl(Control).Focused;
    if ((Name <> '') or (Role <> 'group')) and ((RoleFilter = '') or (Role = RoleFilter)) and
      ((Query = '') or (Pos(Query, LowerCase(Name + ' ' + Role)) > 0)) and
      (not FocusOnly or (Focused = FocusValue)) then
    begin
      P := Control.ClientToScreen(Types.Point(0, 0));
      Row := TJSONObject.Create(['id', ControlId(Control), 'label', Name, 'role', Role,
        'depth', Depth, 'enabled', Enabled, 'focused', Focused, 'focusable', Focusable,
        'clickable', ClickableWidget(Control), 'value', WidgetValue(Control),
        'rect', TJSONObject.Create(['x', P.X - Origin.X, 'y', P.Y - Origin.Y,
          'width', Control.Width, 'height', Control.Height])]);
      if Control is TChromeButton then Row.Add('selected', TChromeButton(Control).Selected);
      if Control is TCheckBox then Row.Add('checked', TCheckBox(Control).Checked);
      if Control is TRadioButton then Row.Add('checked', TRadioButton(Control).Checked);
      if Control.AccessibleDescription <> '' then Row.Add('description', Control.AccessibleDescription);
      if Control is TCustomEdit then Row.Add('editable', not TCustomEdit(Control).ReadOnly);
      Result.Add(Row);
    end;
    if Control is TBookmarkTree then OutlineRows(TBookmarkTree(Control), Depth + 1);
    if Control is TWinControl then
      for J := 0 to TWinControl(Control).ControlCount - 1 do Visit(TWinControl(Control).Controls[J], Depth + 1);
  end;

begin
  Form := ControlForm;
  Query := '';
  RoleFilter := '';
  FocusOnly := False;
  FocusValue := False;
  Limit := 500;
  if Params <> nil then
  begin
    Query := LowerCase(Params.Get('query', ''));
    RoleFilter := LowerCase(Params.Get('role', ''));
    FocusOnly := Params.Find('focused') <> nil;
    FocusValue := Params.Get('focused', False);
    Limit := EnsureRange(Params.Get('limit', Limit), 1, 2000);
  end;
  Origin := ClientToScreen(Types.Point(0, 0));
  Result := TJSONArray.Create;
  try
    Visit(Form, 0);
  except
    Result.Free;
    raise;
  end;
end;

function TMainWindow.ControlControl(Params: TJSONObject; Focus: Boolean): TWinControl;
var
  Form: TCustomForm;
  ItemId, LabelText: string;
  Candidate: TWinControl;
  Count: Integer;

  procedure Visit(Control: TControl);
  var
    W: TWinControl;
    J: Integer;
    Match: Boolean;
  begin
    if not Control.Visible or not Control.Enabled or not (Control is TWinControl) then Exit;
    W := TWinControl(Control);
    Match := ((ItemId <> '') and SameText(ItemId, ControlId(Control))) or
      ((LabelText <> '') and SameText(LabelText, NameOf(Control)));
    if Match and ((Focus and W.TabStop and W.CanFocus) or (not Focus and ClickableWidget(W))) then
    begin
      Candidate := W;
      Inc(Count);
    end;
    for J := 0 to W.ControlCount - 1 do Visit(W.Controls[J]);
  end;

begin
  ItemId := Params.Get('id', '');
  LabelText := Params.Get('label', '');
  if (ItemId = '') = (LabelText = '') then raise EPdf.Create('Supply a widget id or label');
  Candidate := nil;
  Count := 0;
  Form := ControlForm;
  Visit(Form);
  if Count <> 1 then raise EPdf.Create('Select a unique enabled widget');
  Result := Candidate;
end;

function CaptureClientWindow(Window: HWND; Target: HDC; Flags: UINT): LongBool; stdcall;
  external 'user32.dll' name 'PrintWindow';

function TMainWindow.ControlCapture: TJSONObject;
var
  Bitmap: HBITMAP;
  OldBitmap: HGDIOBJ;
  DC: HDC;
  Bits: Pointer;
  Info: Windows.TBitmapInfo;
  Pixels: TPixels;
  Stream: TMemoryStream;
  Png: RawByteString;
  DialogForm: TCustomForm;
  DialogPosition: TPoint;
  Region: HRGN;
  SavedDC: Integer;
begin
  Pixels := Default(TPixels);
  Pixels.Width := ClientWidth;
  Pixels.Height := ClientHeight;
  if (Pixels.Width < 1) or (Pixels.Height < 1) or (Int64(Pixels.Width) * Pixels.Height > 8000000) then
    raise EPdf.Create('The window exceeds the screenshot size limit');
  FillChar(Info, SizeOf(Info), 0);
  Info.bmiHeader.biSize := SizeOf(Info.bmiHeader);
  Info.bmiHeader.biWidth := Pixels.Width;
  Info.bmiHeader.biHeight := -Pixels.Height;
  Info.bmiHeader.biPlanes := 1;
  Info.bmiHeader.biBitCount := 32;
  Info.bmiHeader.biCompression := BI_RGB;
  DC := CreateCompatibleDC(0);
  if DC = 0 then RaiseLastOSError;
  Bitmap := 0;
  Bits := nil;
  try
    Bitmap := Windows.CreateDIBSection(DC, Info, DIB_RGB_COLORS, Bits, 0, 0);
    if (Bitmap = 0) or (Bits = nil) then RaiseLastOSError;
    OldBitmap := SelectObject(DC, Bitmap);
    try
      if not CaptureClientWindow(Handle, DC, 1) then
        raise EPdf.Create('Windows could not capture the app client area');
      DialogForm := ControlForm;
      if DialogForm <> Self then
      begin
        DialogPosition := ScreenToClient(DialogForm.ClientToScreen(Types.Point(0, 0)));
        SavedDC := SaveDC(DC);
        if SavedDC = 0 then RaiseLastOSError;
        try
          Region := CreateRectRgn(0, 0, 0, 0);
          if Region = 0 then RaiseLastOSError;
          try
            if GetWindowRgn(DialogForm.Handle, Region) <> 0 then
            begin
              OffsetRgn(Region, DialogPosition.X, DialogPosition.Y);
              SelectClipRgn(DC, Region);
            end;
          finally
            DeleteObject(Region);
          end;
          SetViewportOrgEx(DC, DialogPosition.X, DialogPosition.Y, nil);
          Windows.IntersectClipRect(DC, 0, 0, DialogForm.ClientWidth, DialogForm.ClientHeight);
          if not CaptureClientWindow(DialogForm.Handle, DC, 1) then
            raise EPdf.Create('Windows could not capture the open dialog');
        finally
          RestoreDC(DC, SavedDC);
        end;
      end;
      SetLength(Pixels.BGRA, Pixels.Width * Pixels.Height * 4);
      Move(Bits^, Pixels.BGRA[0], Length(Pixels.BGRA));
    finally
      SelectObject(DC, OldBitmap);
    end;
  finally
    if Bitmap <> 0 then DeleteObject(Bitmap);
    DeleteDC(DC);
  end;
  Stream := TMemoryStream.Create;
  try
    PixelsToPng(Pixels, Stream);
    SetString(Png, PAnsiChar(Stream.Memory), Stream.Size);
    Result := TJSONObject.Create(['base64', EncodeStringBase64(Png), 'format', 'png',
      'width', Pixels.Width, 'height', Pixels.Height, 'widgets', ControlInspect(nil)]);
  finally
    Stream.Free;
  end;
end;

procedure TMainWindow.ControlPointer(const Method: string; Params: TJSONObject);
var
  W: TWinControl;
  P, ScreenPoint: TPoint;
  Win: HWND;
  DownMessage, UpMessage, Flags: LongWord;
  RequestedName: string;
  Count, I: Integer;

  function IsOurs(Other: HWND): Boolean;
  begin
    Result := (Other = Handle) or IsChild(Handle, Other);
  end;

  function MessagePoint(Target: HWND; S: TPoint): LPARAM;
  begin
    Windows.ScreenToClient(Target, S);
    Result := LPARAM((LongWord(S.Y and $FFFF) shl 16) or LongWord(S.X and $FFFF));
  end;

  function AppWindowAt(const Position: TPoint): HWND;
  var
    Child: HWND;
    Local: TPoint;
    Depth: Integer;
  begin
    Result := Handle;
    for Depth := 1 to 32 do
    begin
      Local := Position;
      Windows.ScreenToClient(Result, Local);
      Child := ChildWindowFromPointEx(Result, Local, CWP_SKIPINVISIBLE or CWP_SKIPDISABLED or CWP_SKIPTRANSPARENT);
      if (Child = 0) or (Child = Result) or not IsOurs(Child) then Exit;
      Result := Child;
    end;
  end;

begin
  if (Method = 'ui.click') and ((Params.Find('id') <> nil) or (Params.Find('label') <> nil)) then
  begin
    W := ControlControl(Params, False);
    if W is TChromeButton then Application.QueueAsyncCall(@QueuedChromeClick, PtrInt(W))
    else Windows.PostMessage(W.Handle, BM_CLICK, 0, 0);
    Exit;
  end;
  if ControlForm <> Self then
    raise EPdf.Create('Use widget labels while a dialog has focus');
  P := FPointerPosition;
  if Method <> 'ui.release' then
  begin
    P := Types.Point(Params.Get('x', -1), Params.Get('y', -1));
    if not Types.PtInRect(ClientRect, P) then raise EPdf.Create('The point must be within the app window');
  end;
  ScreenPoint := ClientToScreen(P);
  Win := AppWindowAt(ScreenPoint);
  if (FPointerWindow <> 0) and (Method <> 'ui.click') then Win := HWND(FPointerWindow);
  if not IsOurs(Win) then raise EPdf.Create('The point does not identify an app control');
  FPointerPosition := P;
  if Method = 'ui.move' then
  begin
    Windows.PostMessage(Win, WM_MOUSEMOVE, FPointerFlags, MessagePoint(Win, ScreenPoint));
    Exit;
  end;
  if Method = 'ui.release' then
  begin
    if FPointerWindow <> 0 then
      Windows.PostMessage(Win, FPointerUp, 0, MessagePoint(Win, ScreenPoint));
    FPointerWindow := 0;
    FPointerFlags := 0;
    FPointerUp := 0;
    Exit;
  end;
  if FPointerWindow <> 0 then raise EPdf.Create('Release the held button before clicking again');
  RequestedName := Params.Get('button', 'primary');
  case RequestedName of
    'primary': begin DownMessage := WM_LBUTTONDOWN; UpMessage := WM_LBUTTONUP; Flags := MK_LBUTTON; end;
    'secondary': begin DownMessage := WM_RBUTTONDOWN; UpMessage := WM_RBUTTONUP; Flags := MK_RBUTTON; end;
    'middle': begin DownMessage := WM_MBUTTONDOWN; UpMessage := WM_MBUTTONUP; Flags := MK_MBUTTON; end;
    else raise EPdf.Create('Pointer button must be primary, secondary, or middle');
  end;
  if Params.Get('hold', False) then
  begin
    FPointerWindow := PtrUInt(Win);
    FPointerFlags := Flags;
    FPointerUp := UpMessage;
    Windows.PostMessage(Win, DownMessage, Flags, MessagePoint(Win, ScreenPoint));
  end
  else
  begin
    Count := EnsureRange(Params.Get('count', 1), 1, 2);
    for I := 1 to Count do
    begin
      Windows.PostMessage(Win, DownMessage, Flags, MessagePoint(Win, ScreenPoint));
      Windows.PostMessage(Win, UpMessage, 0, MessagePoint(Win, ScreenPoint));
    end;
  end;
end;

procedure TMainWindow.ControlKey(Params: TJSONObject);
var
  KeyName, Modifier: string;
  Code: Word;
  Shift: TShiftState;
  Mods: TJSONData;
  I: Integer;
  A: TDesktopAction;
  Target: TWinControl;
  CurrentForm: TCustomForm;
begin
  KeyName := UpperCase(Params.Get('key', ''));
  Shift := [];
  Mods := Params.Find('modifiers');
  if Mods <> nil then
  begin
    if Mods.JSONType <> jtArray then raise EPdf.Create('Keyboard modifiers must be an array');
    for I := 0 to Mods.Count - 1 do
    begin
      Modifier := LowerCase(TJSONArray(Mods).Strings[I]);
      case Modifier of
        'ctrl', 'control', 'command': Include(Shift, ssCtrl);
        'shift': Include(Shift, ssShift);
        'alt': Include(Shift, ssAlt);
        else raise EPdf.Create('Unknown keyboard modifier');
      end;
    end;
  end;
  if (Length(KeyName) = 1) and (KeyName[1] in ['0'..'9', 'A'..'Z']) then Code := Ord(KeyName[1])
  else
    case KeyName of
      'ENTER', 'RETURN': Code := VK_RETURN;
      'ESC', 'ESCAPE': Code := VK_ESCAPE;
      'TAB': Code := VK_TAB;
      'LEFT': Code := VK_LEFT;
      'RIGHT': Code := VK_RIGHT;
      'UP': Code := VK_UP;
      'DOWN': Code := VK_DOWN;
      'PAGEUP': Code := VK_PRIOR;
      'PAGEDOWN': Code := VK_NEXT;
      'HOME': Code := VK_HOME;
      'END': Code := VK_END;
      'SPACE': Code := VK_SPACE;
      'DELETE': Code := VK_DELETE;
      'BACKSPACE': Code := VK_BACK;
      'F4': Code := VK_F4;
      'F11': Code := VK_F11;
      else raise EPdf.Create('Unsupported desktop key');
    end;
  CurrentForm := ControlForm;
  if CurrentForm = Self then
    for A := Low(TDesktopAction) to High(TDesktopAction) do
      if FActions[A].Enabled and (FActions[A].ShortCut = ShortCut(Code, Shift)) then
      begin
        Application.QueueAsyncCall(@QueuedAction, Ord(A));
        Exit;
      end;
  Target := CurrentForm.ActiveControl;
  if Code = VK_TAB then
  begin
    CurrentForm.SelectNext(Target, not (ssShift in Shift), True);
    Exit;
  end;
  if (Code = VK_ESCAPE) and (CurrentForm <> Self) then Target := CurrentForm;
  if Target = nil then Target := CurrentForm;
  Windows.PostMessage(Target.Handle, WM_KEYDOWN, Code, 1);
  Windows.PostMessage(Target.Handle, WM_KEYUP, Code, $C0000001);
end;

function TMainWindow.ControlRequest(const Method: string; Params: TJSONObject): TJSONData;
var
  A: TDesktopAction;
  List: TJSONArray;
  Panel: TPanel;
  Target: TWinControl;
  RequestedName, Value: string;
  I, W, H, ToolsSide, RailSide: Integer;
  NeedsSave, EnabledValue: Boolean;
  NewLayout: TViewLayout;
  Zoom: Double;
  SettingValue: TJSONData;

  function DockSide(const Key: string; Current: Integer): Integer;
  var
    Side: TJSONData;
  begin
    Side := Params.Find(Key);
    if Side = nil then Exit(Current);
    if Side.JSONType = jtString then
      case Side.AsString of
        'left': Exit(0);
        'right': Exit(1);
        'toggle': if Key = 'rail_side' then Exit(1 - Current);
      end;
    raise EPdf.Create(Key + ' must be left or right');
  end;

begin
  if Method = 'ui.state' then Exit(ControlState);
  if Method = 'ui.inspect' then Exit(TJSONObject.Create(['widgets', ControlInspect(Params)]));
  if Method = 'ui.screenshot' then Exit(ControlCapture);
  if Method = 'ui.commands' then
  begin
    List := TJSONArray.Create;
    for A := Low(TDesktopAction) to High(TDesktopAction) do
      List.Add(TJSONObject.Create(['id', ActionIds[A], 'label', ActionLabels[A], 'enabled', FActions[A].Enabled]));
    Exit(List);
  end;
  if Method = 'ui.focus' then
  begin
    Target := ControlControl(Params, True);
    Target.SetFocus;
    Exit(TJSONObject.Create(['focused', Target.Focused]));
  end;
  if (Method = 'ui.click') or (Method = 'ui.move') or (Method = 'ui.release') then
  begin
    ControlPointer(Method, Params);
    Exit(TJSONObject.Create(['queued', True]));
  end;
  if Method = 'ui.key' then
  begin
    ControlKey(Params);
    Exit(TJSONObject.Create(['queued', True]));
  end;
  if Method = 'ui.type' then
  begin
    SettingValue := Params.Find('text');
    if (SettingValue = nil) or (SettingValue.JSONType <> jtString) then
      raise EPdf.Create('The text argument must be a string');
    Target := ControlForm.ActiveControl;
    if not (Target is TCustomEdit) or TCustomEdit(Target).ReadOnly then
      raise EPdf.Create('Focus an editable text field first');
    Value := SettingValue.AsString;
    TCustomEdit(Target).SelText := Value;
    Exit(TJSONObject.Create(['typed', Length(UTF8Decode(Value))]));
  end;
  if (ControlForm <> Self) or not IsWindowEnabled(Handle) then
    raise EPdf.Create('Finish the open dialog first');
  if Method = 'ui.command' then
  begin
    RequestedName := Params.Get('id', '');
    for A := Low(TDesktopAction) to High(TDesktopAction) do
      if ActionIds[A] = RequestedName then
      begin
        if not FActions[A].Enabled then raise EPdf.Create('The command is unavailable');
        Application.QueueAsyncCall(@QueuedAction, Ord(A));
        Exit(TJSONObject.Create(['queued', True, 'id', RequestedName]));
      end;
    raise EPdf.Create('Unknown command');
  end;
  if Method = 'ui.quit' then
  begin
    if Params.Count <> 0 then raise EPdf.Create('Quit does not take arguments');
    NeedsSave := False;
    for I := 0 to FWorkspace.Count - 1 do NeedsSave := NeedsSave or FWorkspace[I].Dirty;
    FQuitRequested := True;
    Exit(TJSONObject.Create(['quitting', not NeedsSave, 'needs_confirmation', NeedsSave]));
  end;
  if Method = 'ui.open' then
  begin
    RequestedName := Params.Get('path', '');
    EnabledValue := FWorkspace.Count > 0;
    I := FWorkspace.Count;
    Apply('doc_open', TJSONObject.Create(['path', RequestedName, 'password', Params.Get('password', '')]));
    EnabledValue := EnabledValue and (FWorkspace.Count = I);
    if not EnabledValue then ApplyDocumentOpening(FView);
    RecordRecent(ActiveSession.Path);
    if ActiveSession.OpenPage > 0 then FViewer.Page := ActiveSession.OpenPage;
    Exit(TJSONObject.Create(['opened', True, 'focused', EnabledValue]));
  end;
  if Method = 'ui.resize' then
  begin
    W := RequireInt(Params.Get('width', 0).ToString, 'width', 320, 8192);
    H := RequireInt(Params.Get('height', 0).ToString, 'height', 320, 8192);
    WindowState := wsNormal;
    ClientWidth := W;
    ClientHeight := H;
    Exit(ControlState);
  end;
  if Method = 'ui.window' then
  begin
    if Params.Get('maximized', False) then WindowState := wsMaximized else WindowState := wsNormal;
    Exit(ControlState);
  end;
  if Method = 'ui.scroll' then
  begin
    if (ActiveSession = nil) or not FViewer.Visible then raise EPdf.Create('Open a page before scrolling');
    W := RequireInt(Params.Get('x', 0).ToString, 'horizontal scroll', -10000000, 10000000);
    H := RequireInt(Params.Get('y', 0).ToString, 'vertical scroll', -10000000, 10000000);
    FViewer.ScrollViewport(W, H);
    Exit(ControlState);
  end;
  if Method = 'ui.panel' then
  begin
    RequestedName := Params.Get('panel', '');
    ToolsSide := Ord(FTools.Align = alRight);
    RailSide := DockSide('rail_side', Ord(FInspectorRail.Align = alRight));
    case RequestedName of
      'tools':
        begin
          Panel := FTools;
          EnabledValue := FToolsShown;
          ToolsSide := DockSide('edge', ToolsSide);
        end;
      'side', 'inspector':
        begin
          Panel := FInspector;
          EnabledValue := FInspectorShown;
          RailSide := DockSide('edge', RailSide);
        end;
      '':
        begin
          if (Params.Find('rail_side') = nil) or (Params.Count <> 1) then
            raise EPdf.Create('Choose tools, side or the navigation rail');
          Panel := nil;
          EnabledValue := False;
        end;
      else raise EPdf.Create('Panel must be tools or side');
    end;
    if Panel <> nil then
    begin
      W := Params.Get('width', Panel.Width);
      EnabledValue := Params.Get('open', EnabledValue);
      Panel.Width := EnsureRange(W, Panel.Constraints.MinWidth, Panel.Constraints.MaxWidth);
      if Panel = FTools then
      begin
        FToolsShown := EnabledValue;
        if Params.Find('width') <> nil then FPreferredTools := ScaleFormTo96(Panel.Width);
      end
      else
      begin
        FInspectorShown := EnabledValue;
        if Params.Find('width') <> nil then FPreferredInspector := ScaleFormTo96(Panel.Width);
      end;
    end;
    if (ToolsSide <> Ord(FTools.Align = alRight)) or (RailSide <> Ord(FInspectorRail.Align = alRight)) then
    begin
      FSettings.Data.Integers['tools_side'] := ToolsSide;
      FSettings.Data.Integers['rail_side'] := RailSide;
      ApplyPanelDocking;
    end;
    ChangeVisibility;
    UpdateCommands;
    Exit(ControlState);
  end;
  if Method = 'ui.dock.reset' then
  begin
    FToolsShown := True;
    FInspectorShown := True;
    FPreferredTools := FirstToolsWidth;
    FPreferredInspector := FirstInspectorWidth;
    FSettings.Data.Integers['tools_side'] := 0;
    ApplyPanelDocking;
    ChangeVisibility;
    UpdateCommands;
    Exit(ControlState);
  end;
  if Method = 'ui.set' then
  begin
    RequestedName := Params.Get('key', '');
    SettingValue := Params.Find('value');
    if (SettingValue = nil) or not (SettingValue.JSONType in [jtString, jtNumber, jtBoolean]) then
      raise EPdf.Create('A view setting value is required');
    Value := SettingValue.AsString;
    case RequestedName of
      'theme':
        begin
          if (Value <> 'light') and (Value <> 'dark') and (Value <> 'system') then
            raise EPdf.Create('Theme must be system, light or dark');
          FSettings.Data.Strings['theme'] := Value;
          ApplyThemePreference;
          SetTheme;
        end;
      'layout':
        begin
          NewLayout := ParseLayout(Value);
          FViewer.Layout := NewLayout;
        end;
      'default-layout': FDefaultLayout := ParseLayout(Value);
      'full-screen-fill', 'full-screen-escape':
        begin
          if (Value <> 'on') and (Value <> 'off') then raise EPdf.Create(RequestedName + ' must be on or off');
          FSettings.Data.Booleans[StringReplace(RequestedName, '-', '_', [rfReplaceAll])] := Value = 'on';
        end;
      'scroll_speed', 'scroll-speed': FViewer.ScrollSpeed := ParseScrollSpeed(Value);
      'page':
        begin
          if ActiveSession = nil then raise EPdf.Create('No document is open');
          ViewerNavigate(Self, RequireInt(Value, 'page', 1, ActiveSession.Doc.PageCount));
        end;
      'thumbnail-zoom':
        begin
          if FView = nil then raise EPdf.Create('No document is open');
          FThumbs.ThumbnailZoom := RequireInt(Value, 'thumbnail zoom', 50, 150);
        end;
      'zoom':
        begin
          if not TryStrToFloat(Value, Zoom) or (Zoom < 0.05) or (Zoom > 32) then
            raise EPdf.Create('Zoom must be a scale from 0.05 to 32');
          FViewer.Zoom := Zoom;
        end;
      'search':
        begin
          FFindShown := True;
          if FFind.Text <> Value then FFind.Text := Value
          else FindChanged(Self);
          ChangeVisibility;
        end;
      else raise EPdf.Create('Unknown view setting');
    end;
    RememberView;
    UpdateCommands;
    Exit(ControlState);
  end;
  raise EPdf.Create('Unknown desktop control method');
end;

end.
