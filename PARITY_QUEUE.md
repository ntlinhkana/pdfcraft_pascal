# PdfCraft Pascal Port Parity Queue

- **Ticks completed:** 12 / 12
- **Reference Rust root:** `F:\Pdfcraft\pdfcraft\crates\`
- **Target Pascal root:** `F:\Pdfcraft\pdfcraft\pascal-port\src\`
- **Target Git branch:** `main` (direct push to `origin/main`, zero PRs)
- **Status legend:** `[ ]` Not started | `[~]` In progress (working slice pushed, remaining items listed) | `[x]` 100% Rust-parity ported, screenshot/PDF verified, built, and pushed to `main`

This queue is derived from the current Rust implementation under `F:\Pdfcraft\pdfcraft\crates\ui-egui\src` and `F:\Pdfcraft\pdfcraft\crates\engine\src`, compared with the current Pascal implementation under `F:\Pdfcraft\pdfcraft\pascal-port\src`. Rust paths below are the behavioral and visual source of truth; Pascal paths are the implementation boundaries to change. Each milestone must preserve automation parity: anything exposed in the desktop UI must also be callable through the registered Pascal command table.

---

## P0 — Broken Core UI/UX & Theme Crimes (MUST BE FIRST)

### [~] P0.1 — Custom dark LCL controls and Win32 dark chrome

**Completed slice:** Recursive Win32 theme propagation, DWM titlebar application during `CreateWnd`, recursive native-control token application, a reusable 16 ms eased overlay scrollbar, explicit main-form showing, classified phase-aware startup errors, a parent-chain accessibility readiness predicate requiring an allocated top-level handle, guarded nested-panel accessibility metadata, deferred document-strip accessibility metadata, Fill & Sign live-region construction safety, toolbar selection metadata safety, deferred post-creation theme application, and OCR Verify modal title-bar theming are implemented. The overlay container is wired into the main rail, Edit Toolbar, Edit PDF, Fill & Sign, Preferences, and Print scroll hosts. The full build, core tests, and ZIP packaging pass. The single Tick 12 live boot still exposed `EInvalidOperation: Control '' has no parent form or frame` before the editor window appeared; the final readiness changes then rebuilt successfully headlessly. The required `build\\tick-verify.png` read shows the startup-error dialog, so no live editor screenshot was accepted. P0.1 intentionally remains `[~]`; the 12-tick budget is exhausted without runtime proof of the editor window.

**Remaining for next tick:**
- Launch the next rebuild once with the complete main-window accessibility guards and confirm the real `PdfCraft-Pas Window` is visible and stays alive.
- Capture only the real editor class and read/audit `build\\tick-verify.png` after that post-fix launch.
- Finish staging and pushing the remaining guarded `pcmain.pas` hunks without taking unrelated incoming form/link changes.
- Wire the overlay container into remaining OCR, camera, redaction, bookmark, review, and dialog scroll hosts.
- Replace native combo/dropdown, button, checkbox, radio, input, and list rendering that remains white or uses harsh OS selection surfaces in dark mode.

**Rust source:**
- `crates\ui-egui\src\chrome.rs`
- `crates\ui-egui\src\chrome\doc_tabs.rs`
- `crates\ui-egui\src\chrome\mode_bar.rs`
- `crates\ui-egui\src\chrome\view_rail.rs`
- `crates\ui-egui\src\app\window.rs`
- `crates\ui-egui\src\app\frame.rs`
- `crates\ui-egui\src\panels\right.rs`
- `crates\ui-egui\src\dialogs\host.rs`

**Pascal targets:**
- `pascal-port\src\desktop\pcchrome.pas`
- `pascal-port\src\desktop\pcwindowframe.pas`
- `pascal-port\src\desktop\pcmain.pas`
- `pascal-port\src\desktop\pcdialogs.pas`
- `pascal-port\src\desktop\pcextradialogs.pas`
- `pascal-port\src\desktop\pcpreferences.pas`
- `pascal-port\src\desktop\pcsettings.pas`
- `pascal-port\src\desktop\pcfilldialog.pas`
- `pascal-port\src\desktop\pcsignatureview.pas`
- `pascal-port\src\desktop\pcocrview.pas`
- `pascal-port\src\desktop\pcocroptions.pas`
- `pascal-port\src\desktop\pcprintview.pas`
- Every other `TForm` descendant in `pascal-port\src\desktop\`

**Concrete requirements (Screenshot-Verified):**
- Apply `DwmSetWindowAttribute` attribute 20, falling back to attribute 19, to every modal and main form (`Create`, `CreateWnd`, and live theme switch) when dark mode is active; restore the light titlebar attribute when the theme changes. Zero white Win32 titlebars on any form in dark mode.
- Replace raw white LCL scrollbars (`TScrollBox`, `TListBox`, panels, dialogs) with one reusable 4–6 logical-pixel custom dark overlay scrollbar (`TDarkScrollContainer` / `TDarkOverlayScrollbar`) whose thumb is rounded, theme-colored, pointer-draggable, keyboard-scrollable, DPI-scaled, and visible on hover/scroll/focus (native OS scrollbar hidden via `ShowScrollBar(..., SB_BOTH, False)`).
- Replace raw white `TComboBox`, dropdown popup lists, native `TButton`s, list rows, checkboxes, radios, segmented tabs, and edit backgrounds with custom-painted theme-aware controls in `pcchrome.pas`; dark mode must contain ZERO white scrollbar tracks, white dropdown popups, white button faces, white inputs, or harsh OS selection rectangles.
- Reuse unified theme tokens extracted from Rust `chrome.rs` for surface, workspace, panel, border, focus border, text, muted text, selected state, accent, disabled state, focus ring, and primary-button text; do not hard-code a second palette in individual dialogs.
- Expose accessible role, name beginning with the visible label, enabled/disabled state, checked/selected state, editable/read-only state, and keyboard focus for each custom control.

### [ ] P0.2 — Global scroll physics and transitions

**Rust source:**
- `crates\ui-egui\src\canvas\navigation.rs`
- `crates\ui-egui\src\canvas\scroll_speed.rs`
- `crates\ui-egui\src\canvas\zoom.rs`
- `crates\ui-egui\src\canvas\zoom_snap.rs`
- `crates\ui-egui\src\chrome.rs`
- `crates\ui-egui\src\panels\side_panels.rs`
- `crates\ui-egui\src\panels\right.rs`
- `crates\ui-egui\src\panels\tools.rs`
- `crates\ui-egui\src\dialogs\host.rs`
- `crates\ui-egui\src\app\input.rs`

**Pascal targets:**
- `pascal-port\src\desktop\pcview.pas`
- `pascal-port\src\desktop\pcscrollclock.pas`
- `pascal-port\src\desktop\pctoolbaredit.pas`
- `pascal-port\src\desktop\pcgrid.pas`
- `pascal-port\src\desktop\pcreviewpanel.pas`
- `pascal-port\src\desktop\pcbookmarktree.pas` *(keep untouched if dirty unless scoped cleanly)*
- `pascal-port\src\desktop\pcocrview.pas`
- `pascal-port\src\desktop\pcredactview.pas`
- `pascal-port\src\desktop\pccameraview.pas`
- `pascal-port\src\desktop\pcfillpanel.pas`
- `pascal-port\src\desktop\pceditpanel.pas`
- `pascal-port\src\desktop\pcinlineedit.pas`
- `pascal-port\src\desktop\pcdialogs.pas`
- `pascal-port\src\desktop\pcextradialogs.pas`
- `pascal-port\src\desktop\pcmain.pas`

**Concrete requirements:**
- Eliminate 1950s slow scrolling globally: one mouse-wheel notch (`WHEEL_DELTA = 120`) must move a panel, toolbar list, inspector list, dialog, or page by **90–120 logical pixels**, DPI-scaled (`Scale96ToForm`), matching Rust `scroll_speed.rs` feel (scrolling a full 25-item toolbar takes ~0.2–0.4s, never 5s).
- Accumulate fractional/high-precision trackpad and wheel deltas, drive smooth exponential easing/momentum via a shared **16 ms `TTimer`** (`pcscrollclock.pas`), stop momentum immediately on direct pointer drag, thumb drag, or keyboard navigation, and preserve page-turn behavior at vertical edges.
- Apply the same unified wheel physics and smooth easing to Edit Toolbar drawers, left tools panel, right inspector (pages/bookmarks/comments/fields/layers/attachments), OCR/redaction/camera views, Print & Preferences dialogs, and the main page canvas.
- Restore real 60fps (`16 ms`) UI transitions: hover color fade (100–140ms), panel/drawer/popover open & close transitions (140–180ms), accordion expand/collapse rows (140ms), active-tab/segment indicators, and focus ring transitions; disabling animation must still execute state changes cleanly and safely for keyboard/automation.
- Announce focus and selection changes through the status/live-region control rather than only painting a highlight.

### [ ] P0.3 — Edit Toolbar 1:1 Rust parity

**Rust source:**
- `crates\ui-egui\src\panels\tools.rs`
- `crates\ui-egui\src\panels\all_tools_ui.rs`
- `crates\ui-egui\src\dialogs\pin_tools.rs`
- `crates\ui-egui\src\commands\catalog.rs`
- `crates\ui-egui\src\icons.rs`
- `crates\ui-egui\src\chrome.rs`
- `crates\ui-egui\src\app\keys.rs`

**Pascal targets:**
- `pascal-port\src\desktop\pctoolbaredit.pas`
- `pascal-port\src\desktop\pcchrome.pas`
- `pascal-port\src\desktop\pcicons.pas`
- `pascal-port\src\desktop\pcmain.pas`
- `pascal-port\src\desktop\pcmain_extras.inc`
- `pascal-port\src\automation\pccommands.pas`

**Concrete requirements (Screenshot-Verified 1:1 vs Rust Edit Toolbar):**
- Header & Search: clean dark `Edit Toolbar` header + `×` close icon; rounded dark search input with leading magnifying-glass icon; muted instruction line `"Drag tools to or from the toolbar."`.
- Flat Compact Rows: render flat ~28–32 logical-px rows with subtle rounded hover/focus fill and category headers (`View`, etc.) — **REMOVE all boxy bordered cards around individual commands**. Render already-fixed tools (`Select`, `Hand`) in muted disabled style just like Rust.
- Unique Crisp Vector Icons: draw a distinct vector icon in `pcicons.pas` for EVERY command (Select cursor, Hand, Search magnifier, Single page, Two-page view, Continuous scrolling arrows, Show gaps, Show cover page bookmark, Fit width arrows, Fit one full page diagonal arrows, Fit visible frame, Marquee zoom, Zoom in `+`, Zoom out `-`, Zoom to page level, Actual size, Rotate CW/CCW, First/Last/Next/Previous page chevrons, Full screen, Full screen with menu bar, Dark theme, etc.). **ZERO repeated blank-page placeholder icons**; share the exact same icon/label mapping with the command palette.
- Right-Aligned Shortcut Labels: render muted right-aligned shortcut hints on every bound command (`V`, `H`, `Ctrl+K`, `Ctrl+3`, `Ctrl++`, `Ctrl+-`, `Ctrl+0`, `Ctrl+1`, `Ctrl+2`, `Ctrl+Shift++`, `Ctrl+Shift+-`, `Ctrl+Shift+Up`, `Ctrl+Shift+Down`, `Ctrl+Right`, `Ctrl+Left`, `Ctrl+L`, `F11`, etc.).
- Real Drag-and-Drop (NO Fake Workarounds): **REMOVE the fake `Pin tool` + `^` `v` buttons**. Implement real pointer drag-and-drop from the Edit Toolbar catalog onto the vertical quick-toolbar shelf (with live insertion indicator and visual drag feedback), dragging tools off the quick-toolbar to unpin, and dragging to reorder on the shelf, plus keyboard reorder alternative, Escape cancellation, and settings persistence.
- Footer & Scroll: clean dark rounded pill button `Restore Defaults` that atomically resets fixed/pinned shelves; uses the P0.1 thin dark overlay scrollbar (ZERO white OS scrollbar covering text) and P0.2 high-speed smooth wheel physics; search, selection, pinning, reordering, execution, and accessibility tree all work without a mouse.

### [ ] P0.4 — Print dialog and print engine 1:1 parity

**Rust source:**
- `crates\ui-egui\src\workflows\print_ui\body.rs`
- `crates\ui-egui\src\workflows\print_ui\dialog.rs`
- `crates\ui-egui\src\workflows\print_ui\draft.rs`
- `crates\ui-egui\src\workflows\print_ui\sheet.rs`
- `crates\ui-egui\src\workflows\print_ui\setups.rs`
- `crates\ui-egui\src\workflows\print_paper.rs`
- `crates\ui-egui\src\workflows\web_print.rs`
- `crates\engine\src\print_raster.rs`
- `crates\engine\src\printcheck.rs`
- `crates\engine\src\spooler.rs`

**Pascal targets:**
- `pascal-port\src\desktop\pcprintview.pas`
- `pascal-port\src\desktop\pcmain.pas`
- `pascal-port\src\desktop\pcmain_extras.inc`
- `pascal-port\src\core\pcprinting.pas`
- `pascal-port\src\automation\pccommands.pas`
- `pascal-port\src\desktop\pcdialogs.pas`
- `pascal-port\src\desktop\pcextradialogs.pas`

**Concrete requirements (Screenshot-Verified 1:1 vs Rust Print Dialog):**
- Full Dark Dialog Chrome: dark Win32 titlebar (`Print`), two-column dark layout (scrollable left settings column with thin dark overlay scrollbar + right live preview pane), ZERO white OS dropdowns, white buttons, white inputs, or white titlebars anywhere.
- Real Printer Block & Win32 Spooler:
  - `Printer:` dark dropdown populated via real Win32 `EnumPrintersW` / `GetDefaultPrinterW` (including virtual printers like Microsoft Print to PDF) + `Properties...` pill button opening real `DocumentPropertiesW`.
  - `Copies:` dark numeric input + `Collate` checkbox + `Print in grayscale` checkbox.
  - `Two-sided:` dark dropdown (`Printer default`, simplex, duplex long/short edge).
  - `Paper:` dark dropdown (real printer paper sizes + standard US Letter/A4/etc.) + pill button row (`Custom...`, `Page Setup...`, `Match page at 100%`).
  - Live `PDF page: W × H in` dimension readout + properly wrapped (never clipped) Windows Spooler / no-printer status message; report Spooler state truthfully instead of faking print submission via Save-as-PDF.
- Pages to Print Block: `All`, `Current page`, `Pages` radio buttons + range text input (`1-233`) + `More options:` dropdown (`All pages in range`, `Odd pages only`, `Even pages only`) + `Reverse pages` checkbox.
- Page Sizing & Handling Block: 5-tab dark segmented bar (`Size`, `Poster`, `Multiple`, `Booklet`, `Label`) switching real mode-specific controls:
  - `Size`: `Fit`, `Actual size`, `Shrink oversized pages`, `Custom scale` + `%` numeric box.
  - `Poster`: tile scale, overlap, cut marks, labels.
  - `Multiple`: pages per sheet, page order, print page border.
  - `Booklet`: booklet subset, binding side.
  - `Label`: label grid/sheet options.
  - `Orientation` radios: `Auto portrait/landscape`, `Portrait`, `Landscape`.
- Comments & Forms + Advanced Block: `Comments & Forms:` dropdown (`Document and markups`, `Document`, `Document and stamps`, `Form fields only`) + collapsible `▸ ADVANCED` accordion (print-as-image, DPI, color/transparency options matching Rust `body.rs`).
- Live Preview & Action Footer (Right Column):
  - Dark framed sheet container rendering the real imposed sheet live via MuPDF/Core engine.
  - Compact `< Sheet X of Y >` navigation bar directly under preview.
  - Sheet dimensions (`8.50 × 11.00 in`), live calculated `PDF scale: XX.XX%`, and scaling guidance note.
  - Bottom-right pill action buttons: accent blue `Print` + dark outline `Reset` (remove the broken white `Cancel` / `Choose printer...` / `Save as PDF...` footer).
- Real Print Engine & Imposition Wiring: every single UI option must visibly affect BOTH the live preview and the final imposed PDF / real Win32 GDI/XPS spooler job (`StartDocW` / `StartPage` / raster blit / `EndPage` / `EndDoc`). Keep headless `doc_print_preview` and `doc_print` automation parity, `qpdf --check`, Poppler text/raster verification, and actual printer submission as separate truthful outcomes.

---

## P1 — Every Remaining Broken, Half-Baked, Modal-Hacked, or Missing Panel, Tool, Inspector Tab, Workflow, and Engine Domain

### [ ] P1.1 — Application shell, tabs, navigation, command catalog, persistence

**Rust source:**
- `crates\ui-egui\src\app.rs`
- `crates\ui-egui\src\app\commands.rs`
- `crates\ui-egui\src\app\control.rs`
- `crates\ui-egui\src\app\files.rs`
- `crates\ui-egui\src\app\input.rs`
- `crates\ui-egui\src\app\keys.rs`
- `crates\ui-egui\src\app\links.rs`
- `crates\ui-egui\src\app\picks.rs`
- `crates\ui-egui\src\app\prefs.rs`
- `crates\ui-egui\src\app\reload.rs`
- `crates\ui-egui\src\app\settings.rs`
- `crates\ui-egui\src\app\window.rs`
- `crates\ui-egui\src\editing.rs`
- `crates\ui-egui\src\editing\close.rs`
- `crates\ui-egui\src\editing\save.rs`
- `crates\ui-egui\src\persist\*.rs`
- `crates\ui-egui\src\tab_group.rs`
- `crates\ui-egui\src\menus.rs`
- `crates\ui-egui\src\menus\tab_context.rs`
- `crates\ui-egui\src\commands\catalog.rs`
- `crates\engine\src\session.rs`
- `crates\engine\src\session\editing.rs`
- `crates\engine\src\session\files.rs`
- `crates\engine\src\session\save.rs`
- `crates\engine\src\session\view.rs`

**Pascal targets:**
- `pascal-port\src\desktop\pcmain.pas`
- `pascal-port\src\desktop\pcwindowframe.pas`
- `pascal-port\src\desktop\pcchrome.pas`
- `pascal-port\src\core\pcsession.pas`
- `pascal-port\src\core\pcdocument.pas`
- `pascal-port\src\desktop\pcsettings.pas`
- `pascal-port\src\automation\pccontrol.pas`
- `pascal-port\src\automation\pccommands.pas`

**Concrete requirements:**
- Port the Rust command registry into one unified Pascal catalog used by menus, quick toolbar, Edit Toolbar, command palette, automation, and enablement.
- Match Rust tab strip, tab context menu, close/reopen closed tab, crash recovery, external file reload, save/save-as, external-change conflict detection, recent files, last view position, session restore, and keyboard shortcuts.
- Report every refusal truthfully and preserve unsaved drafts instead of silently discarding state.

### [ ] P1.2 — Home, all-tools, tool groups, preferences and shortcuts

**Rust source:**
- `crates\ui-egui\src\home.rs`
- `crates\ui-egui\src\home\folders_ui.rs`
- `crates\ui-egui\src\panels\all_tools_ui.rs`
- `crates\ui-egui\src\panels\tools.rs`
- `crates\ui-egui\src\panels\side_panels.rs`
- `crates\ui-egui\src\dialogs\preferences.rs`
- `crates\ui-egui\src\dialogs\shortcuts.rs`
- `crates\ui-egui\src\viewer_prefs.rs`
- `crates\ui-egui\src\hotbar.rs`

**Pascal targets:**
- `pascal-port\src\desktop\pcmain.pas`
- `pascal-port\src\desktop\pctoolbaredit.pas`
- `pascal-port\src\desktop\pcpreferences.pas`
- `pascal-port\src\desktop\pcsettings.pas`
- `pascal-port\src\desktop\pcdialogs.pas`
- `pascal-port\src\desktop\pcextradialogs.pas`

**Concrete requirements:**
- Port dark-themed Home cards, recent files and pinned folder actions, grouped All Tools discovery panel, complete Preferences sections, shortcut editing/conflict detection/reset, viewer layout/zoom/scroll preferences, and hotbar persistence as direct controls.
- Every preference must update the live window immediately and survive restart without overwriting valid user settings with defaults.

### [ ] P1.3 — Right inspector: pages, bookmarks, comments, fields, layers, attachments

**Rust source:**
- `crates\ui-egui\src\panels\right.rs`
- `crates\ui-egui\src\panels\side_panels.rs`
- `crates\ui-egui\src\panels\pages.rs`
- `crates\ui-egui\src\panels\bookmarks.rs`
- `crates\ui-egui\src\panels\comments_panel.rs`
- `crates\ui-egui\src\panels\fields.rs`
- `crates\ui-egui\src\panels\layers.rs`
- `crates\ui-egui\src\panels\attachments.rs`
- `crates\ui-egui\src\chrome\view_rail.rs`
- `crates\engine\src\bookmarks.rs`
- `crates\engine\src\comments.rs`
- `crates\engine\src\field_table.rs`
- `crates\engine\src\layers.rs`

**Pascal targets:**
- `pascal-port\src\desktop\pcmain.pas`
- `pascal-port\src\desktop\pcbookmarktree.pas` *(preserve incoming dirty edits cleanly)*
- `pascal-port\src\desktop\pcreviewpanel.pas`
- `pascal-port\src\desktop\pcgrid.pas`
- `pascal-port\src\core\pcforms.pas`
- `pascal-port\src\core\pcformdata.pas`
- `pascal-port\src\core\pcformtags.pas`
- `pascal-port\src\core\pcannotdata.pas`
- `pascal-port\src\core\pcedits.pas`
- `pascal-port\src\automation\pccommands.pas`

**Concrete requirements:**
- Implement all 6 Rust inspector tabs (Pages, Bookmarks, Comments, Fields, Layers, Attachments) with P0 dark chrome, thin overlay scrollbars, fast smooth scroll, item counts, live filtering, nested bookmark keyboard tree, comment threading/status/history/replies, form field visibility/editability, real layer visibility toggles, attachment listing/add/extract/delete, selection restoration, and reveal-on-selection behavior.
- Hidden or read-only objects must be visibly distinguished and cannot be activated as if editable.

### [ ] P1.4 — Edit text, format text, content objects, images, and artwork selection

**Rust source:**
- `crates\ui-egui\src\panels\edit.rs`
- `crates\ui-egui\src\panels\format_text_ui.rs`
- `crates\ui-egui\src\tools\edit_text_tool.rs`
- `crates\ui-egui\src\tools\edit_text_ui.rs`
- `crates\ui-egui\src\tools\edit_text_ui\background.rs`
- `crates\ui-egui\src\tools\edit_text_ui\draft.rs`
- `crates\ui-egui\src\tools\edit_text_ui\image.rs`
- `crates\ui-egui\src\tools\edit_text_ui\layout.rs`
- `crates\ui-egui\src\tools\content_ui.rs`
- `crates\ui-egui\src\tools\object_ui.rs`
- `crates\ui-egui\src\canvas\image_pick.rs`
- `crates\ui-egui\src\canvas\pictures.rs`
- `crates\ui-egui\src\canvas\selection.rs`
- `crates\engine\src\edit.rs`
- `crates\engine\src\edit\labels.rs`
- `crates\engine\src\edit\run.rs`
- `crates\engine\src\pictures.rs`
- `crates\engine\src\object_clip.rs`
- `crates\engine\src\text_fonts.rs`
- `crates\engine\src\text_preview.rs`
- `crates\engine\src\text_script.rs`

**Pascal targets:**
- `pascal-port\src\desktop\pcinlineedit.pas`
- `pascal-port\src\desktop\pceditpanel.pas`
- `pascal-port\src\desktop\pcview.pas`
- `pascal-port\src\desktop\pcmain.pas`
- `pascal-port\src\desktop\pcmain_extras.inc`
- `pascal-port\src\core\pccontent.pas`
- `pascal-port\src\core\pcmpedittext.pas`
- `pascal-port\src\core\pcartwork.pas`
- `pascal-port\src\core\pcdocument.pas`
- `pascal-port\src\automation\pccommands.pas`

**Concrete requirements:**
- Port on-canvas paragraph and image marquee selection, multi-select, keyboard nudge/delete, double-click direct inline editing, font/style/size/color/alignment formatting controls, text wrapping/reflow, and add-text draft/apply/cancel without modal-only substitutes.
- Port full image manipulation: move, resize handles, rotate, flip, replace, interactive crop, remove crop, ungroup, z-order reorder, export, source-generation checks, and undoable command results verified via `qpdf` + `pdftotext` / `pdftoppm`.

### [ ] P1.5 — Page organization, page selection, crop, page boxes, labels and thumbnails

**Rust source:**
- `crates\ui-egui\src\canvas\organize.rs`
- `crates\ui-egui\src\canvas\page_select.rs`
- `crates\ui-egui\src\canvas\page_box_drag.rs`
- `crates\ui-egui\src\canvas\crop.rs`
- `crates\ui-egui\src\canvas\page_menu.rs`
- `crates\ui-egui\src\panels\organize_panel.rs`
- `crates\ui-egui\src\dialogs\page_dialogs.rs`
- `crates\ui-egui\src\dialogs\pageboxes.rs`
- `crates\ui-egui\src\dialogs\page_props.rs`
- `crates\engine\src\page_filter.rs`
- `crates\engine\src\document.rs`
- `crates\engine\src\actions.rs`

**Pascal targets:**
- `pascal-port\src\desktop\pcgrid.pas`
- `pascal-port\src\desktop\pcmain.pas`
- `pascal-port\src\desktop\pcmain_extras.inc`
- `pascal-port\src\desktop\pcnumberpages.pas`
- `pascal-port\src\core\pcpages.pas`
- `pascal-port\src\core\pcpagelabels.pas`
- `pascal-port\src\core\pcdocument.pas`
- `pascal-port\src\automation\pccommands.pas`

**Concrete requirements:**
- Port thumbnail drag-reorder, multi-page selection (Shift/Ctrl/marquee), duplicate, replace, insert, delete, extract, split, reverse, rotate, interactive on-canvas crop box drag, crop/reset/MediaBox/CropBox dialogs, page properties, Roman/alpha/decimal page labels & numbering, selection preservation after edits, keyboard reorder, and visible progress/error reporting for large page jobs.

### [ ] P1.6 — Comments, markup, annotation tools and annotation properties

**Rust source:**
- `crates\ui-egui\src\tools\comments.rs`
- `crates\ui-egui\src\tools\comments\tool.rs`
- `crates\ui-egui\src\tools\comments\composer.rs`
- `crates\ui-egui\src\tools\comments\menu.rs`
- `crates\ui-egui\src\tools\comments\popups.rs`
- `crates\ui-egui\src\tools\comments\geometry.rs`
- `crates\ui-egui\src\tools\comments\colours.rs`
- `crates\ui-egui\src\tools\comments\overlay.rs`
- `crates\ui-egui\src\tools\comments\state.rs`
- `crates\ui-egui\src\dialogs\comment_props.rs`
- `crates\ui-egui\src\dialogs\marks_ui.rs`
- `crates\ui-egui\src\dialogs\hairlines_ui.rs`
- `crates\ui-egui\src\dialogs\printer_marks_ui.rs`
- `crates\engine\src\comments.rs`
- `crates\engine\src\actions.rs`

**Pascal targets:**
- `pascal-port\src\desktop\pcview.pas`
- `pascal-port\src\desktop\pcreviewpanel.pas`
- `pascal-port\src\desktop\pcmain.pas`
- `pascal-port\src\desktop\pcdialogs.pas`
- `pascal-port\src\core\pcannotdata.pas`
- `pascal-port\src\core\pcannotobjects.pas`
- `pascal-port\src\core\pcedits.pas`
- `pascal-port\src\automation\pccommands.pas`

**Concrete requirements:**
- Port on-canvas creation and editing for sticky note, text box, ink, freehand highlight, text highlight, underline, strikeout, line, rectangle, ellipse, polygon, callout, stamp, hairlines, printer marks, and measurement annotations.
- Port dark properties popover (colors, opacity, stroke width, author), replies, status/mark/history/lock, keyboard selection, drag/resize handles, context menus, import/export comments, and exact failure behavior for locked/read-only annotations.

### [ ] P1.7 — Fill & Sign, signatures and certificate signing

**Rust source:**
- `crates\ui-egui\src\tools\fill_sign.rs`
- `crates\ui-egui\src\tools\fill_sign\scan.rs`
- `crates\ui-egui\src\tools\fill_sign\type_box.rs`
- `crates\ui-egui\src\tools\sign_ui.rs`
- `crates\ui-egui\src\tools\sign_ui\dialog.rs`
- `crates\ui-egui\src\tools\sign_ui\panel.rs`
- `crates\ui-egui\src\tools\sign_ui\tool.rs`
- `crates\ui-egui\src\tools\sign_ui\cert_viewer.rs`
- `crates\ui-egui\src\dialogs\signature.rs`
- `crates\ui-egui\src\canvas\signature_drag.rs`
- `crates\engine\src\fill_sign.rs`
- `crates\engine\src\signature_image.rs`
- `crates\engine\src\signature_scan.rs`
- `crates\engine\src\protection.rs`

**Pascal targets:**
- `pascal-port\src\desktop\pcfillpanel.pas`
- `pascal-port\src\desktop\pcfilldialog.pas`
- `pascal-port\src\desktop\pcsignatureview.pas`
- `pascal-port\src\desktop\pcview.pas`
- `pascal-port\src\desktop\pcmain_extras.inc`
- `pascal-port\src\core\pcfillmarks.pas`
- `pascal-port\src\core\pcsignaturephoto.pas`
- `pascal-port\src\core\pcsign.pas`
- `pascal-port\src\automation\pccommands.pas`

**Concrete requirements:**
- Bring the Fill & Sign workspace and signature dialogs to full P0 dark visual parity and live-GUI screenshot proof.
- Port saved typed/drawn/image signatures, signature photo scanning, initials, inline type box/date/check/cross/dot/line placement, on-canvas selection/drag/resize/edit/delete/lock/flatten, cancellation, saved-signature preferences, and digital certificate viewer/signing verification without presenting ordinary Fill & Sign marks as digital certificates.

### [ ] P1.8 — Forms: filling, authoring, widgets, calendars, choice lists and calculation order

**Rust source:**
- `crates\ui-egui\src\tools\forms_ui.rs`
- `crates\ui-egui\src\tools\forms_ui\calendar.rs`
- `crates\ui-egui\src\tools\forms_ui\choice_list.rs`
- `crates\ui-egui\src\tools\forms_ui\editor.rs`
- `crates\ui-egui\src\tools\prepare.rs`
- `crates\ui-egui\src\tools\prepare\dialog.rs`
- `crates\ui-egui\src\tools\prepare\draft.rs`
- `crates\ui-egui\src\tools\prepare\properties.rs`
- `crates\ui-egui\src\tools\prepare\tabs.rs`
- `crates\ui-egui\src\tools\prepare\tool.rs`
- `crates\ui-egui\src\tools\bulk_fields.rs`
- `crates\ui-egui\src\tools\calc_order_ui.rs`
- `crates\ui-egui\src\tools\field_table_ui.rs`
- `crates\engine\src\field_table.rs`
- `crates\engine\src\xfa.rs`
- `crates\engine\src\xfa_form.rs`
- `crates\engine\src\text_links.rs`

**Pascal targets:**
- `pascal-port\src\core\pcforms.pas`
- `pascal-port\src\core\pcformappearance.pas`
- `pascal-port\src\core\pcformdata.pas`
- `pascal-port\src\core\pcformcalc.pas`
- `pascal-port\src\core\pcformtags.pas`
- `pascal-port\src\core\pcfieldedit.pas`
- `pascal-port\src\core\pcfieldnotation.pas`
- `pascal-port\src\desktop\pcmain.pas`
- `pascal-port\src\desktop\pcdialogs.pas`
- `pascal-port\src\automation\pccommands.pas`

**Concrete requirements:**
- Port in-place on-canvas text/password/multiline/comb/calendar date-picker editing with caret/selection/IME, checkbox/radio/list/combo keyboard behavior, hidden/read-only/required/multiselect/max-length/password flags, Prepare Form bulk field creation & tabbed properties, calculation order dialog, import/export/reset form data, tab order, XFA refusal/fallback messaging, and exact form-button actions (reset, named commands, page destinations, confirmed HTTP(S) links).

### [ ] P1.9 — Links, JavaScript, live actions and embedded content

**Rust source:**
- `crates\ui-egui\src\tools\link_ui.rs`
- `crates\ui-egui\src\app\links.rs`
- `crates\ui-egui\src\workflows\js_dialogs.rs`
- `crates\ui-egui\src\workflows\js_ui.rs`
- `crates\engine\src\links.rs`
- `crates\engine\src\links\tests.rs`
- `crates\engine\src\link_javascript_tests.rs`
- `crates\engine\src\js.rs`
- `crates\engine\src\live_scripts.rs`
- `crates\engine\src\live_scripts_tests.rs`
- `crates\engine\src\model3d.rs`

**Pascal targets:**
- `pascal-port\src\core\pccontent.pas`
- `pascal-port\src\core\pcannotdata.pas`
- `pascal-port\src\core\pcedits.pas`
- `pascal-port\src\desktop\pcmain.pas`
- `pascal-port\src\desktop\pcdialogs.pas`
- `pascal-port\src\automation\pccommands.pas`

**Concrete requirements:**
- Create/edit/delete page and web links with displayed-coordinate rectangles, validate and confirm HTTP(S) navigation, refuse unsafe URI schemes, report unsupported JavaScript actions explicitly, port supported document-open/submit/reset/print/navigation actions, and inspect/handle 3D annotations with explicit bounded unsupported reporting rather than silently dropping embedded content.

### [ ] P1.10 — Redaction and redaction verification

**Rust source:**
- `crates\ui-egui\src\tools\redact_ui.rs`
- `crates\ui-egui\src\tools\redact_ui\dialogs.rs`
- `crates\ui-egui\src\tools\redact_ui\tool.rs`
- `crates\engine\src\edit.rs`
- `crates\engine\src\object_clip.rs`
- `crates\engine\src\object_clip_tests.rs`

**Pascal targets:**
- `pascal-port\src\desktop\pcredactview.pas`
- `pascal-port\src\desktop\pcmain_extras.inc`
- `pascal-port\src\core\pcredact.pas`
- `pascal-port\src\core\pcredactsearch.pas`
- `pascal-port\src\core\pcannotdata.pas`
- `pascal-port\src\automation\pccommands.pas`

**Concrete requirements:**
- Port area/text/pattern/whole-page redaction marking, case/whole-word/regex search options, mark list/clear, preview fill color, permanent apply with TRUE content removal (NOT a black overlay rectangle), raster redaction mode, validation before apply, preservation of unmarked links/forms/comments, and independent post-apply `pdftotext` + `qpdf` checks confirming redacted text is permanently gone.

### [ ] P1.11 — OCR recognition, OCR review, OCR web/batch, and scan enhancement

**Rust source:**
- `crates\ui-egui\src\workflows\ocr_route.rs`
- `crates\ui-egui\src\workflows\ocr_ui.rs`
- `crates\ui-egui\src\workflows\ocr_verify.rs`
- `crates\ui-egui\src\workflows\ocr_verify\panes.rs`
- `crates\ui-egui\src\workflows\ocr_verify\screen.rs`
- `crates\ui-egui\src\workflows\ocr_verify\source.rs`
- `crates\ui-egui\src\workflows\ocr_web.rs`
- `crates\ui-egui\src\workflows\scan_clean_ui.rs`
- `crates\ui-egui\src\tools\camera_ui.rs`
- `crates\engine\src\ocr.rs`
- `crates\engine\src\ocr\dictionary.rs`
- `crates\engine\src\ocr\layer.rs`
- `crates\engine\src\scan_clean.rs`
- `crates\engine\src\scan_clean\tests.rs`
- `crates\engine\src\camera.rs`
- `crates\engine\src\camera_clean.rs`
- `crates\engine\src\camera_edges.rs`
- `crates\engine\src\scan_colours.rs`
- `crates\engine\src\scan_fields.rs`

**Pascal targets:**
- `pascal-port\src\desktop\pcocrview.pas`
- `pascal-port\src\desktop\pcocroptions.pas`
- `pascal-port\src\desktop\pcscancleanview.pas`
- `pascal-port\src\desktop\pccameraview.pas`
- `pascal-port\src\core\pcocr.pas`
- `pascal-port\src\core\pcocrreview.pas`
- `pascal-port\src\core\pcocrjobs.pas`
- `pascal-port\src\core\pcscanclean.pas`
- `pascal-port\src\core\pccamera.pas`
- `pascal-port\src\core\pcartwork.pas`
- `pascal-port\src\automation\pccommands.pas`

**Concrete requirements:**
- Port persisted language/engine/merge/output/preprocessing/skip settings, all/current/range page scopes, live progress/cancel, text-page detection, batch output naming, interactive OCR verification screen with per-word confidence/bounding boxes/corrections, accept/discard/separate editable output, dictionary handling, deskew/auto-rotate/denoise/adaptive-binarize, scan cleanup, camera corner detection/straightening, and truthful failure reporting.

### [ ] P1.12 — Protection, passwords, sanitization, metadata and document properties

**Rust source:**
- `crates\ui-egui\src\dialogs\protect.rs`
- `crates\ui-egui\src\dialogs\properties.rs`
- `crates\ui-egui\src\dialogs\standards_ui.rs`
- `crates\ui-egui\src\tools\tags_ui.rs`
- `crates\engine\src\protection.rs`
- `crates\engine\src\document.rs`
- `crates\engine\src\autotag.rs`
- `crates\engine\src\sources.rs`
- `crates\engine\src\optimizer.rs`

**Pascal targets:**
- `pascal-port\src\core\pcpassword.pas`
- `pascal-port\src\core\pcdocument.pas`
- `pascal-port\src\core\pcsource.pas`
- `pascal-port\src\core\pcstructure.pas`
- `pascal-port\src\core\pcdecorative.pas`
- `pascal-port\src\desktop\pcmain.pas`
- `pascal-port\src\desktop\pcdialogs.pas`
- `pascal-port\src\desktop\pcextradialogs.pas`
- `pascal-port\src\automation\pccommands.pas`

**Concrete requirements:**
- Port dark-themed Protect/Properties/Standards/Tags dialogs: user/owner password creation & validation, granular permission toggles, encrypted save/reopen, security-information display, metadata & initial-view editing, sanitize/remove hidden metadata & actions, optimize/reduce size reporting, document language, tagged-PDF/structure checks, alternate text, standards/profile validation, and explicit refusal for signed or unsupported documents.

### [ ] P1.13 — Combine, create, compare, extract, split and file workflows

**Rust source:**
- `crates\ui-egui\src\workflows\create_ui.rs`
- `crates\ui-egui\src\workflows\create_multiple_ui.rs`
- `crates\ui-egui\src\workflows\combine_ui.rs`
- `crates\ui-egui\src\workflows\combine_ui\actions.rs`
- `crates\ui-egui\src\workflows\combine_ui\files.rs`
- `crates\ui-egui\src\workflows\combine_ui\parts.rs`
- `crates\ui-egui\src\workflows\combine_ui\session.rs`
- `crates\ui-egui\src\workflows\combine_ui\table.rs`
- `crates\ui-egui\src\workflows\combine_ui\view.rs`
- `crates\ui-egui\src\workflows\compare_ui.rs`
- `crates\engine\src\sources.rs`
- `crates\engine\src\compare.rs`
- `crates\engine\src\document.rs`

**Pascal targets:**
- `pascal-port\src\desktop\pcmain.pas`
- `pascal-port\src\desktop\pcdialogs.pas`
- `pascal-port\src\desktop\pcextradialogs.pas`
- `pascal-port\src\core\pcsource.pas`
- `pascal-port\src\core\pccomparetext.pas`
- `pascal-port\src\core\pccomparereport.pas`
- `pascal-port\src\core\pcdocument.pas`
- `pascal-port\src\automation\pccommands.pas`

**Concrete requirements:**
- Port dark-themed Create/Combine/Compare workflows: source cards, file/open/recent validation, ordered Combine table with per-source page ranges, drag reorder, duplicate/delete source, output naming, create-from-text/image/clipboard, Compare side-by-side & report output, extract/split progress, bookmark preservation, and atomic failure behavior.

### [ ] P1.14 — Export, copy, office formats, images and source reporting

**Rust source:**
- `crates\ui-egui\src\workflows\export_ui.rs`
- `crates\ui-egui\src\workflows\files.rs`
- `crates\engine\src\export.rs`
- `crates\engine\src\copy_image.rs`
- `crates\engine\src\rich_copy.rs`
- `crates\engine\src\text_preview.rs`
- `crates\engine\src\text_fonts.rs`
- `crates\engine\src\word_count.rs`

**Pascal targets:**
- `pascal-port\src\core\pcoffice.pas`
- `pascal-port\src\core\pcofficeimport.pas`
- `pascal-port\src\core\pcraster.pas`
- `pascal-port\src\core\pccontent.pas`
- `pascal-port\src\core\pcmptext.pas`
- `pascal-port\src\core\pcfind.pas`
- `pascal-port\src\automation\pccommands.pas`
- `pascal-port\src\desktop\pcmain.pas`

**Concrete requirements:**
- Port dark Export dialog and engine parity: text, HTML, RTF, Markdown, DOCX, PPTX export options, rich/plain copy, page image export with transparency/JPEG preservation, office warnings, font fallback reporting, word/Unicode counts, output collision refusal, output validation, and clear warnings distinguishing generated content from consumer-accepted office files.

### [ ] P1.15 — Search, find/replace, selection, navigation, zoom and presentation

**Rust source:**
- `crates\ui-egui\src\panels\search_ui.rs`
- `crates\ui-egui\src\canvas\find.rs`
- `crates\ui-egui\src\canvas\navigation.rs`
- `crates\ui-egui\src\canvas\selection.rs`
- `crates\ui-egui\src\canvas\presenter.rs`
- `crates\ui-egui\src\canvas\xform.rs`
- `crates\ui-egui\src\canvas\zoom.rs`
- `crates\ui-egui\src\canvas\zoom_snap.rs`
- `crates\engine\src\find_replace.rs`
- `crates\engine\src\text_preview.rs`

**Pascal targets:**
- `pascal-port\src\desktop\pcfind.pas`
- `pascal-port\src\desktop\pcview.pas`
- `pascal-port\src\desktop\pcmain.pas`
- `pascal-port\src\core\pcfind.pas`
- `pascal-port\src\core\pccomparetext.pas`
- `pascal-port\src\automation\pccommands.pas`

**Concrete requirements:**
- Port asynchronous find counts, match navigation, replace-one/replace-all, case/whole-word/regex semantics, cross-page text selection, copy/search accessibility, zoom snaps/fit modes/rotation/right-binding, continuous/two-up/cover layouts, full presentation mode navigation, and responsive wheel/keyboard behavior.

### [ ] P1.16 — Redact, stamps, measurement, prepare-form and accessibility tools

**Rust source:**
- `crates\ui-egui\src\tools\stamps_ui.rs`
- `crates\ui-egui\src\tools\measure_ui.rs`
- `crates\ui-egui\src\tools\prepare.rs`
- `crates\ui-egui\src\tools\prepare\dialog.rs`
- `crates\ui-egui\src\tools\prepare\draft.rs`
- `crates\ui-egui\src\tools\prepare\properties.rs`
- `crates\ui-egui\src\tools\prepare\tabs.rs`
- `crates\ui-egui\src\tools\prepare\tool.rs`
- `crates\ui-egui\src\workflows\a11y_ui.rs`
- `crates\ui-egui\src\tools\tags_ui.rs`
- `crates\engine\src\autotag.rs`
- `crates\engine\src\comments.rs`

**Pascal targets:**
- `pascal-port\src\desktop\pcredactview.pas`
- `pascal-port\src\desktop\pcdialogs.pas`
- `pascal-port\src\desktop\pcextradialogs.pas`
- `pascal-port\src\desktop\pcview.pas`
- `pascal-port\src\core\pcredact.pas`
- `pascal-port\src\core\pcstructure.pas`
- `pascal-port\src\core\pcannotdata.pas`
- `pascal-port\src\automation\pccommands.pas`

**Concrete requirements:**
- Port reusable/custom stamps, stamp palette/import, distance/area/perimeter measurement with units and calibration, prepare-form field palette and property tabs, accessibility report/alternate text/tag checks, keyboard placement, and explicit unsupported-result handling.

### [ ] P1.17 — Camera, scan cleanup, signatures and image processing

**Rust source:**
- `crates\ui-egui\src\tools\camera_ui.rs`
- `crates\ui-egui\src\workflows\scan_clean_ui.rs`
- `crates\ui-egui\src\dialogs\signature.rs`
- `crates\engine\src\camera.rs`
- `crates\engine\src\camera_clean.rs`
- `crates\engine\src\camera_edges.rs`
- `crates\engine\src\scan_clean.rs`
- `crates\engine\src\scan_colours.rs`
- `crates\engine\src\signature_image.rs`
- `crates\engine\src\signature_scan.rs`

**Pascal targets:**
- `pascal-port\src\desktop\pccameraview.pas`
- `pascal-port\src\desktop\pcscancleanview.pas`
- `pascal-port\src\desktop\pcfilldialog.pas`
- `pascal-port\src\core\pccamera.pas`
- `pascal-port\src\core\pcscanclean.pas`
- `pascal-port\src\core\pcsignaturephoto.pas`
- `pascal-port\src\core\pcraster.pas`

**Concrete requirements:**
- Port preview-before-apply, eight-corner/automatic camera edge detection, perspective correction, straighten/deskew, shadow/despeckle/contrast/color cleanup, bounded signature photo processing, cancellation, and preservation of original image dimensions/metadata when an operation fails.

### [ ] P1.18 — About, credits, licensing, updates, diagnostics and error surfaces

**Rust source:**
- `crates\ui-egui\src\dialogs\about.rs`
- `crates\ui-egui\src\dialogs\summarize.rs`
- `crates\ui-egui\src\notices.rs`
- `crates\ui-egui\src\frame_guard.rs`
- `crates\ui-egui\src\hooks.rs`
- `crates\ui-egui\src\platform\updates.rs`
- `crates\ui-egui\src\brand.rs`
- `crates\ui-egui\src\credits_data.rs`
- `crates\engine\src\build_info.rs`
- `crates\engine\src\error.rs`

**Pascal targets:**
- `pascal-port\src\desktop\pcdialogs.pas`
- `pascal-port\src\desktop\pcextradialogs.pas`
- `pascal-port\src\desktop\pcmain.pas`
- `pascal-port\src\desktop\pcicons.pas`
- `pascal-port\src\core\pcbase.pas`
- `pascal-port\src\core\pcsession.pas`

**Concrete requirements:**
- Port dark About/version/build/license/credits display, summarize dialog, update checks with explicit network failure reporting, status/live-region notices, cancellation/error boundaries, repair warnings, crash-safe recovery notices, and consistent user-facing error messages across GUI, CLI, and automation.

### [ ] P1.19 — Native platform, clipboard, font, DPI and accessibility integration

**Rust source:**
- `crates\ui-egui\src\platform.rs`
- `crates\ui-egui\src\platform\ui_scale.rs`
- `crates\ui-egui\src\platform\open_worker.rs`
- `crates\ui-egui\src\app\clipboard.rs`
- `crates\ui-egui\src\app\clipboard\wayland.rs`
- `crates\ui-egui\src\fonts.rs`
- `crates\ui-egui\src\i18n.rs`
- `crates\ui-egui\src\control.rs`
- `crates\ui-egui\src\control\host.rs`
- `crates\ui-egui\src\control\requests.rs`

**Pascal targets:**
- `pascal-port\src\desktop\pcmain.pas`
- `pascal-port\src\desktop\pcchrome.pas`
- `pascal-port\src\desktop\pcwindowframe.pas`
- `pascal-port\src\desktop\pcview.pas`
- `pascal-port\src\desktop\pccontrol.pas`
- `pascal-port\src\core\pcbase.pas`
- `pascal-port\src\core\pcocrglyph.pas`

**Concrete requirements:**
- Port DPI-aware layout/font scaling (`100%`–`200%`), system/portable font selection, clipboard text/image behavior, file-open worker cancellation, keyboard focus movement, accessibility roles/names/states/editability, control-channel parity, and strict enforcement of automation root boundaries.

### [ ] P1.20 — Engine edit domains not yet represented as complete Pascal user workflows

**Rust source:**
- `crates\engine\src\actions.rs`
- `crates\engine\src\bookmarks.rs`
- `crates\engine\src\camera.rs`
- `crates\engine\src\compare.rs`
- `crates\engine\src\export.rs`
- `crates\engine\src\find_replace.rs`
- `crates\engine\src\js.rs`
- `crates\engine\src\links.rs`
- `crates\engine\src\live_scripts.rs`
- `crates\engine\src\model3d.rs`
- `crates\engine\src\object_clip.rs`
- `crates\engine\src\ocr.rs`
- `crates\engine\src\optimizer.rs`
- `crates\engine\src\pictures.rs`
- `crates\engine\src\protection.rs`
- `crates\engine\src\rich_copy.rs`
- `crates\engine\src\scan_clean.rs`
- `crates\engine\src\scan_colours.rs`
- `crates\engine\src\scan_fields.rs`
- `crates\engine\src\spooler.rs`
- `crates\engine\src\text_links.rs`
- `crates\engine\src\text_preview.rs`
- `crates\engine\src\text_script.rs`
- `crates\engine\src\word_count.rs`
- `crates\engine\src\xfa.rs`
- `crates\engine\src\xfa_form.rs`

**Pascal targets:**
- `pascal-port\src\core\pcdocument.pas`
- `pascal-port\src\core\pcedits.pas`
- `pascal-port\src\core\pccontent.pas`
- `pascal-port\src\core\pcartwork.pas`
- `pascal-port\src\core\pcforms.pas`
- `pascal-port\src\core\pcocr.pas`
- `pascal-port\src\core\pcscanclean.pas`
- `pascal-port\src\core\pccamera.pas`
- `pascal-port\src\core\pcredact.pas`
- `pascal-port\src\core\pcprinting.pas`
- `pascal-port\src\core\pcoffice.pas`
- `pascal-port\src\core\pccomparetext.pas`
- `pascal-port\src\core\pccomparereport.pas`
- `pascal-port\src\core\pcstructure.pas`
- `pascal-port\src\core\pcxfa.pas`
- `pascal-port\src\automation\pccommands.pas`

**Concrete requirements:**
- Audit every Rust engine edit against a registered Pascal command and a real desktop route; for each missing domain add the command, permission gate, atomic session history entry, save/reopen proof (`qpdf` + Poppler), hostile-input limits, and explicit unsupported result. No feature is complete merely because a parser or helper exists.

---

## Queue discipline

- Execute strictly in order: `P0.1 -> P0.2 -> P0.3 -> P0.4 -> P1.1 -> ... -> P1.20`. Work ONE milestone per tick (or a complete verified vertical slice marked `[~]` if a large P0 milestone spans 2 ticks).
- Read ALL listed Rust files completely before editing Pascal code; reproduce exact layout, visuals, scroll physics, animations, and behavior cleanly in Pascal.
- Every UI milestone MUST pass `scripts\build.ps1 -LazarusDir C:\lazarus -Tests -Zip`, live-boot `dist\pdfcraft-pas.exe`, capture `build\tick-verify.png` of the modified UI, and pass `Read(build\tick-verify.png)` visual inspection before being marked `[x]`.
- Every PDF-mutating milestone MUST pass `qpdf --check` and Poppler (`pdftotext` / `pdftoppm`) verification on the saved output and verify reopen + failure/cancellation behavior.
- Preserve `src\desktop\pcbookmarktree.pas` and all unrelated pre-existing dirty files; NEVER run `git stash --include-untracked`; stage ONLY files modified for the active milestone plus `PARITY_QUEUE.md`.
- Push every tick's commit directly to `origin main` (NO Pull Requests, NO side branches) and verify remote SHA matches `HEAD`.