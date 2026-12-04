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
// keyboard moving/sizing, work-area maximization and snap. Reclaim the full
// client rectangle for the app-owned frame and provide the resize hit zones.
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
          // DefSubclassProc reserves the resize frame on every side. Keep the
          // proposed window rectangle so the app-owned frame has the same
          // client bounds as the Rust reference.
          Windows.PRect(L)^.Left := Proposed.Left;
          Windows.PRect(L)^.Right := Proposed.Right;
          Windows.PRect(L)^.Bottom := Proposed.Bottom;
          Windows.PRect(L)^.Top := Proposed.Top;
          if IsZoomed(Wnd) then
            Inc(Windows.PRect(L)^.Top, FrameMetric(SM_CYSIZEFRAME, Form.PixelsPerInch) +
              FrameMetric(SM_CXPADDEDBORDER, Form.PixelsPerInch));
          // A client origin change invalidates the old valid-rectangle offsets.
          Exit(0);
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
