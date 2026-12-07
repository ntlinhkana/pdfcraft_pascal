  TDarkEdit = class(TCustomControl)
  private
    FEditor: TEdit;
    FTheme: TChromeTheme;
    FSearch: Boolean;
    function GetText: string;
    procedure SetText(const Value: string);
    function GetHintText: string;
    procedure SetHintText(const Value: string);
    procedure SetChange(Value: TNotifyEvent);
    procedure SetEditorKey(Value: TKeyEvent);
  protected
    procedure Paint; override;
    procedure Resize; override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure UseTheme(const Theme: TChromeTheme);
    procedure FocusEditor;
    property Editor: TEdit read FEditor;
    property Text: string read GetText write SetText;
    property TextHint: string read GetHintText write SetHintText;
    property Search: Boolean read FSearch write FSearch;
    property OnChange: TNotifyEvent write SetChange;
    property OnEditorKey: TKeyEvent write SetEditorKey;
  end;

  TDarkCheckBox = class(TCustomControl)
  private
    FTheme: TChromeTheme;
    FChecked, FRadio: Boolean;
    FOnChange: TNotifyEvent;
    procedure SetChecked(Value: Boolean);
  protected
    procedure Paint; override;
    procedure Click; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure DoEnter; override;
    procedure DoExit; override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure UseTheme(const Theme: TChromeTheme);
    property Checked: Boolean read FChecked write SetChecked;
    property Radio: Boolean read FRadio write FRadio;
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
  published
    property Caption;
    property OnClick;
  end;
  TDarkRadio = class(TDarkCheckBox)
  public
    constructor Create(AOwner: TComponent); override;
  end;
  TDarkPillButton = class(TChromeButton)
  public
    constructor Create(AOwner: TComponent); override;
  end;
  TDarkAccordion = class(TDarkPillButton);

  TDarkSegmentTabs = class(TPanel)
  private
    FItems: TStringList;
    FButtons: array of TChromeButton;
    FIndex: Integer;
    FTheme: TChromeTheme;
    FOnChange: TNotifyEvent;
    procedure ItemsChanged(Sender: TObject);
    procedure Pick(Sender: TObject);
    procedure SetIndex(Value: Integer);
  protected
    procedure Resize; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure UseTheme(const Theme: TChromeTheme);
    property Items: TStringList read FItems;
    property ItemIndex: Integer read FIndex write SetIndex;
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
  end;

  TDarkComboBox = class(TCustomControl)
  private
    FTheme: TChromeTheme;
    FItems: TStringList;
    FIndex: Integer;
    FPopup: TForm;
    FList: TDarkScrollContainer;
    FOnChange: TNotifyEvent;
    procedure SetIndex(Value: Integer);
    function GetText: string;
    procedure SetText(const Value: string);
    procedure Pick(Sender: TObject);
    procedure Dismiss(Sender: TObject);
    procedure PopupKey(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure OpenPopup;
  protected
    procedure Paint; override;
    procedure Click; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure DoEnter; override;
    procedure DoExit; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure UseTheme(const Theme: TChromeTheme);
    property Items: TStringList read FItems;
    property ItemIndex: Integer read FIndex write SetIndex;
    property Text: string read GetText write SetText;
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
  end;

  TThemedForm = class(TForm)
  protected
    procedure CreateWnd; override;
  end;
