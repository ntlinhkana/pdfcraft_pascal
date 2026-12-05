unit pcwindowframe;

{$mode objfpc}{$H+}
interface

uses Windows, Forms, Controls, ExtCtrls, LMessages, pcchrome;

type
  TCaptionBand = class(TPanel)
  private
    procedure WMHitTest(var Msg: TLMessage); message LM_NCHITTEST;
  end;
  TCaptionButton = class(TChromeButton)
  private
    procedure WMHitTest(var Msg: TLMessage); message LM_NCHITTEST;
  end;

procedure IntegrateCaption(Form: TCustomForm);

implementation

uses Types, Classes;

function SetWindowSubclass(Wnd: HWND; Proc: Pointer; Id, Data: UINT_PTR): BOOL;
  stdcall; external 'comctl32' name 'SetWindowSubclass';
function DefSubclassProc(Wnd: HWND; Msg: UINT; W: WPARAM; L: LPARAM): LRESULT;
  stdcall; external 'comctl32' name 'DefSubclassProc';
function RemoveWindowSubclass(Wnd: HWND; Proc: Pointer; Id: UINT_PTR): BOOL;
  stdcall; external 'comctl32' name 'RemoveWindowSubclass';
function FrameMetric(Index: Integer; DPI: UINT): Integer;
  stdcall; external 'user32' name 'GetSystemMetricsForDpi';

// Keep WS_SYSMENU and WS_THICKFRAME. Windows still owns system commands,
// keyboard moving/sizing, work-area maximization and snap. Reclaim the caption
// for the app-owned frame while keeping native resize zones outside controls.
function FrameProc(Wnd: HWND; Msg: UINT; W: WPARAM; L: LPARAM;
  Id, Data: UINT_PTR): LRESULT; stdcall;
var
  Form: TCustomForm;
  Bounds, Proposed: Windows.TRect;
  Pt: Windows.TPoint;
  Edge: Integer;
  MaxButton: TComponent;
begin
  Form := TCustomForm(Data);
  if Msg = WM_NCDESTROY then RemoveWindowSubclass(Wnd, @FrameProc, Id)
  else if Form.BorderStyle = bsSizeable then
    case Msg of
      WM_NCCALCSIZE:
        begin
          Proposed := Windows.PRect(L)^;
          Result := DefSubclassProc(Wnd, Msg, W, L);
          // Keep the native side/bottom resize frame outside child controls.
          // Reclaim only the caption: otherwise full-client LCL panels swallow
          // edge gestures before the top-level hit test can start sizing.
          Windows.PRect(L)^.Top := Proposed.Top;
          if IsZoomed(Wnd) then
            Windows.PRect(L)^.Top := Proposed.Top +
              FrameMetric(SM_CYSIZEFRAME, Form.PixelsPerInch) +
              FrameMetric(SM_CXPADDEDBORDER, Form.PixelsPerInch);
          // A client origin change invalidates the old valid-rectangle offsets.
          Exit(0);
        end;
      WM_NCLBUTTONDOWN:
        if W = HTMAXBUTTON then
        begin
          MaxButton := Form.FindComponent('MaximizeButton');
          if (MaxButton is TWinControl) and TWinControl(MaxButton).IsVisible and
            TWinControl(MaxButton).HandleAllocated then
          begin
            // Preserve the native maximize hit for Snap Layouts, but start the
            // ordinary button gesture. Its mouse capture delivers release to
            // LCL, which activates only when the pointer is still inside.
            Pt := Types.Point(SmallInt(LOWORD(L)), SmallInt(HIWORD(L)));
            Windows.ScreenToClient(TWinControl(MaxButton).Handle, Pt);
            SendMessage(TWinControl(MaxButton).Handle, WM_LBUTTONDOWN, MK_LBUTTON,
              MAKELPARAM(Word(Pt.X), Word(Pt.Y)));
            Exit(0);
          end;
        end;
      WM_NCHITTEST:
        begin
          Result := DefSubclassProc(Wnd, Msg, W, L);
          Pt := Types.Point(SmallInt(LOWORD(L)), SmallInt(HIWORD(L)));
          GetWindowRect(Wnd, Bounds);
          Edge := FrameMetric(SM_CYSIZEFRAME, Form.PixelsPerInch) +
            FrameMetric(SM_CXPADDEDBORDER, Form.PixelsPerInch);
          if not IsZoomed(Wnd) then
          begin
            if (Pt.X < Bounds.Left + Edge) and (Pt.Y < Bounds.Top + Edge) then Exit(HTTOPLEFT);
            if (Pt.X >= Bounds.Right - Edge) and (Pt.Y < Bounds.Top + Edge) then Exit(HTTOPRIGHT);
            if (Pt.X < Bounds.Left + Edge) and (Pt.Y >= Bounds.Bottom - Edge) then Exit(HTBOTTOMLEFT);
            if (Pt.X >= Bounds.Right - Edge) and (Pt.Y >= Bounds.Bottom - Edge) then Exit(HTBOTTOMRIGHT);
            if Pt.X < Bounds.Left + Edge then Exit(HTLEFT);
            if Pt.X >= Bounds.Right - Edge then Exit(HTRIGHT);
            if Pt.Y < Bounds.Top + Edge then Exit(HTTOP);
            if Pt.Y >= Bounds.Bottom - Edge then Exit(HTBOTTOM);
          end;
          MaxButton := Form.FindComponent('MaximizeButton');
          if (MaxButton is TWinControl) and TWinControl(MaxButton).IsVisible and
            TWinControl(MaxButton).HandleAllocated then
          begin
            GetWindowRect(TWinControl(MaxButton).Handle, Bounds);
            if PtInRect(Bounds, Pt) then Exit(HTMAXBUTTON);
          end;
          // Interactive children handle their own pointer input. Only the
          // unused part of the tab strip passes hit testing to the window.
          Windows.ScreenToClient(Wnd, Pt);
          if (Pt.Y >= 0) and (Pt.Y < Form.Scale96ToForm(38)) then Exit(HTCAPTION);
          Exit(HTCLIENT);
        end;
    end;
  Result := DefSubclassProc(Wnd, Msg, W, L);
end;

procedure TCaptionBand.WMHitTest(var Msg: TLMessage);
begin
  Msg.Result := HTTRANSPARENT;
end;

procedure TCaptionButton.WMHitTest(var Msg: TLMessage);
begin
  // Let the top-level window receive the native maximize hit, including Snap
  // Layouts on Windows 11. Keyboard activation uses the ordinary LCL button.
  if Tag = 1 then Msg.Result := HTTRANSPARENT else inherited;
end;

procedure IntegrateCaption(Form: TCustomForm);
begin
  if SetWindowSubclass(Form.Handle, @FrameProc, 1, UINT_PTR(Form)) then
    SetWindowPos(Form.Handle, 0, 0, 0, 0, 0, SWP_FRAMECHANGED or
      SWP_NOMOVE or SWP_NOSIZE or SWP_NOACTIVATE or SWP_NOZORDER);
end;

end.
