# PdfCraft Pascal Port Parity Queue

This queue is derived from the current Rust implementation under `F:\Pdfcraft\pdfcraft\crates\ui-egui\src` and `F:\Pdfcraft\pdfcraft\crates\engine\src`, compared with the current Pascal implementation under `F:\Pdfcraft\pdfcraft\pascal-port\src`. Rust paths below are the behavioral source of truth; Pascal paths are the implementation boundaries to change. Each milestone must preserve automation parity: anything exposed in the desktop UI must also be callable through the registered Pascal command table.

## P0 — Broken Core UI/UX & Theme Crimes (MUST BE FIRST)

### P0.1 — Custom dark LCL controls and Win32 dark chrome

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

**Concrete requirements:**
- Apply `DwmSetWindowAttribute` attribute 20, falling back to attribute 19, to every modal and main form when dark mode is active; restore the light titlebar attribute when the theme changes.
- Replace raw LCL scrollbars with one reusable 4–6 logical-pixel dark scrollbar whose thumb is rounded, theme-colored, keyboard-scrollable, DPI-scaled, and visible on hover/focus.
- Replace raw white `TComboBox`, dropdown lists, native buttons, list rows, and edit backgrounds with theme-aware controls; dark mode must contain no white scrollbar track, dropdown popup, button face, or list selection rectangle.
- Reuse theme tokens for surface, workspace, border, text, muted text, selected state, accent, disabled state, focus ring, and primary-button text; do not hard-code a second palette in individual dialogs.
- Expose accessible role, name beginning with the visible label, enabled/disabled state, checked/selected state, editable/read-only state, and keyboard focus for each custom control.

### P0.2 — Global scroll physics and transitions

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
- `pascal-port\src\desktop\pcbookmarktree.pas`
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
- One mouse-wheel notch must move a panel or page by approximately 90–120 logical pixels, scaled for DPI, rather than the current tiny native-list increment.
- Accumulate fractional wheel deltas, use a 16 ms timer for smooth easing/momentum, stop animation on a direct pointer drag or keyboard navigation, and preserve page-turn behavior at vertical edges.
- Apply the same scroll behavior to toolbar drawers, left tools, right inspector, pages/bookmarks/comments/fields/layers/attachments lists, OCR and redaction views, dialogs, and the page canvas.
- Add animated but keyboard-safe transitions for panel open/close, drawer changes, accordion rows, active-tab indicators, hover state and focus state; disabling animation must not disable the state change.
- Announce focus and selection changes through the status/live-region control rather than only painting a highlight.

### P0.3 — Edit Toolbar 1:1 Rust parity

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

**Concrete requirements:**
- Render flat command rows with a subtle hover/focus background, not bordered cards around every command.
- Map every command to its unique vector icon and action label; remove repeated placeholder page icons and expose the same icon/label mapping in the command palette.
- Render right-aligned shortcut labels for the registered bindings, including `V`, `H`, `Ctrl+K`, `Ctrl+3`, `Ctrl++`, and the current platform notation.
- Implement real drag-and-drop from the available-command shelf to the fixed/pinned shelf and back, with insertion position, keyboard reorder alternative, cancellation, and persisted order.
- Replace fake pin/up/down behavior with the same fixed/pinned model used by Rust; `Restore Defaults` must be a pill-shaped themed button that atomically restores both shelves.
- Use the P0 scrollbar and wheel physics; toolbar search, selection, pinning, reordering, command execution, and accessibility tree must all work without a mouse.

### P0.4 — Print dialog and print engine 1:1 parity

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

**Concrete requirements:**
- Build a fully dark dialog with dark titlebar, dark inputs, dark dropdowns, dark buttons, keyboard focus, and no raw white controls.
- Implement real printer enumeration and printer properties; report the current Windows Spooler state explicitly instead of presenting preview/export as successful printer submission.
- Wire copies, collate, grayscale, duplex, printer paper sizes, custom paper/page setup, match-page sizing, PDF dimensions, and printer-specific setup persistence.
- Wire pages all/current/range/more-options/reverse, `Size`/`Poster`/`Multiple`/`Booklet`/`Label` handling tabs, fit/actual/shrink/custom scale, orientation, comments/forms, and advanced options.
- Match the Rust live preview: dark framed sheet, sheet counter, page range, paper size, calculated scale, and reset/print actions; every preview option must affect the generated imposed PDF.
- Keep headless `doc_print_preview` and `doc_print` output, qpdf validation, Poppler text/raster verification, and actual printer submission as separate reported outcomes.

## P1 — Every Remaining Broken, Half-Baked, Modal-Hacked, or Missing Panel, Tool, Inspector Tab, Workflow, and Engine Domain

### P1.1 — Application shell, tabs, navigation, command catalog, persistence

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

**Concrete requirements:** port the Rust command registry into one Pascal catalog used by menus, toolbar, palette, automation and enablement; make tab close/reopen, recovery, reload, save-as, conflict detection, recent files, last view, session restore and keyboard shortcuts report every refusal and preserve drafts instead of silently discarding state.

### P1.2 — Home, all-tools, tool groups, preferences and shortcuts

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

**Concrete requirements:** port home cards, recent/folder actions, grouped tool discovery, preference sections, shortcut editing/reset, viewer layout/zoom/scroll preferences, and hotbar persistence as direct controls; every preference must update the live window and survive restart without replacing valid user settings with defaults.

### P1.3 — Right inspector: pages, bookmarks, comments, fields, layers, attachments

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
- `pascal-port\src\desktop\pcbookmarktree.pas`
- `pascal-port\src\desktop\pcreviewpanel.pas`
- `pascal-port\src\desktop\pcgrid.pas`
- `pascal-port\src\core\pcforms.pas`
- `pascal-port\src\core\pcformdata.pas`
- `pascal-port\src\core\pcformtags.pas`
- `pascal-port\src\core\pcannotdata.pas`
- `pascal-port\src\core\pcedits.pas`
- `pascal-port\src\automation\pccommands.pas`

**Concrete requirements:** implement the same inspector tabs, counts, filtering, nested bookmark keyboard tree, comment threading/status/history/replies, form field visibility/editability, layer visibility, attachment listing/saving, selection restoration, and reveal-on-selection behavior; hidden/read-only objects must be visibly distinguished and cannot be activated as if editable.

### P1.4 — Edit text, format text, content objects, images, and artwork selection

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

**Concrete requirements:** port paragraph and image marquee selection, multi-select, keyboard nudge/delete, double-click inline editing, font/style/size/color/alignment formatting, text wrapping/reflow, add-text draft/apply/cancel, image move/resize/rotate/flip/replace/crop/remove-crop/ungroup/reorder/export, source-generation checks, and undoable command results without modal-only substitutes.

### P1.5 — Page organization, page selection, crop, page boxes, labels and thumbnails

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

**Concrete requirements:** port thumbnail drag reorder, multi-page selection, duplicate/replace/insert/delete/extract/split/reverse, rotate, crop/reset/media/crop boxes, page properties, labels/numbering, selection preservation after edits, keyboard reorder, and visible progress/error results for large page jobs.

### P1.6 — Comments, markup, annotation tools and annotation properties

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

**Concrete requirements:** port note/text-box/ink/freehand-highlight/highlight/underline/strikeout/line/rectangle/ellipse/polygon/callout/stamp/measurement creation, colors/opacity/width/author properties, replies, status/mark/history/lock, keyboard selection, drag handles, context menus, import/export, and exact failure behavior for locked/read-only annotations.

### P1.7 — Fill & Sign, signatures and certificate signing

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

**Concrete requirements:** finish native GUI proof of the already headless Fill & Sign lifecycle, then port saved typed/drawn/image signatures, signature photo scanning, initials, type box/date/check/cross/dot/line placement, selection/move/resize/delete/lock/flatten, cancellation, saved-signature preferences, and certificate signature verification without presenting ordinary Fill & Sign marks as digital certificates.

### P1.8 — Forms: filling, authoring, widgets, calendars, choice lists and calculation order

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

**Concrete requirements:** port in-place text/password/multiline/comb/calendar editing with caret/selection/IME, checkbox/radio/list/combo keyboard behavior, hidden/read-only/required/multiselect/max-length/password flags, bulk field creation/properties, calculation order, import/export/reset, tab order, XFA refusal/fallback messaging, and exact form-button actions including reset, named commands, page destinations and confirmed HTTP(S) links.

### P1.9 — Links, JavaScript, live actions and embedded content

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

**Concrete requirements:** create/edit/delete page and web links with displayed-coordinate rectangles, validate and confirm HTTP(S) navigation, refuse unsafe schemes, report unsupported JavaScript actions explicitly, port supported document-open/submit/reset/print/navigation actions, and either render/inspect 3D or state a bounded unsupported result rather than silently dropping embedded content.

### P1.10 — Redaction and redaction verification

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

**Concrete requirements:** port area/text/pattern/whole-page marking, case/word/regex options, mark list/clear, preview fill color, apply with content removal rather than an overlay, raster mode, validation before apply, preservation of unmarked links/forms/comments, and independent post-apply text/object checks.

### P1.11 — OCR recognition, OCR review, OCR web/batch, and scan enhancement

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

**Concrete requirements:** port persisted language/engine/merge/output/preprocessing/skip settings, all/current/range page scopes, progress/cancel, text-page detection, batch output naming, OCR verification with per-word confidence/boxes/corrections, accept/discard/separate editable output, dictionary handling, deskew/auto-rotate/denoise/adaptive-binarize, scan cleanup, camera corner detection/straightening and failure reporting.

### P1.12 — Protection, passwords, sanitization, metadata and document properties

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

**Concrete requirements:** port user/owner password creation and validation, permission toggles, encrypted save/reopen, security-information display, metadata and initial-view editing, remove hidden metadata/actions, optimize/reduce reporting, document language, tagged-PDF/structure checks, alternate text, standards/profile validation, and explicit refusal for signed or unsupported documents.

### P1.13 — Combine, create, compare, extract, split and file workflows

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

**Concrete requirements:** port source cards, file/open/recent validation, ordered combine table, page-range selection per source, drag reorder, duplicate/delete source, output naming, create-from-text/image/clipboard, compare side-by-side or report output, extract/split progress, bookmark preservation, and atomic failure behavior.

### P1.14 — Export, copy, office formats, images and source reporting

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

**Concrete requirements:** port text/HTML/RTF/Markdown/DOCX/PPTX export options, rich/plain copy, page image export with transparency/JPEG preservation, office warnings, font fallback reporting, word counts and Unicode counts, output collision refusal, output validation, and warnings that distinguish generated content from consumer-accepted office files.

### P1.15 — Search, find/replace, selection, navigation, zoom and presentation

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

**Concrete requirements:** port asynchronous find counts, match navigation, replace-one/all, case/whole-word/regex semantics, cross-page text selection, copy/search accessibility, zoom snaps/fit modes/rotation/right binding, continuous/two-up/cover layouts, presentation navigation, and responsive wheel/keyboard behavior.

### P1.16 — Redact, stamps, measurement, prepare-form and accessibility tools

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

**Concrete requirements:** port reusable/custom stamps, stamp palette/import, distance/area/perimeter measurement with units/calibration, prepare-form field palette and property tabs, accessibility report/alternate text/tag checks, keyboard placement, and explicit unsupported-result handling.

### P1.17 — Camera, scan cleanup, signatures and image processing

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
- `pascal-port\src\core\pcsignaturephoto.pas`
- `pascal-port\src\core\pcraster.pas`

**Concrete requirements:** port preview-before-apply, eight-corner/automatic camera edge detection, perspective correction, straighten/deskew, shadow/despeckle/contrast/color cleanup, bounded signature photo processing, cancellation, and preservation of original image dimensions/metadata when the operation fails.

### P1.18 — About, credits, licensing, updates, diagnostics and error surfaces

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

**Concrete requirements:** port version/build/license/credits display, update checks with explicit network failure, status/live-region notices, cancellation/error boundaries, repair warnings, crash-safe recovery notices, and consistent user-facing error messages across GUI, CLI and automation.

### P1.19 — Native platform, clipboard, font, DPI and accessibility integration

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

**Concrete requirements:** port DPI-aware layout/font scaling, system/portable font selection, clipboard text/image behavior, file-open worker cancellation, keyboard focus movement, accessibility roles/names/states/editability, control-channel parity, and no access outside automation roots.

### P1.20 — Engine edit domains not yet represented as complete Pascal user workflows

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

**Concrete requirements:** audit every Rust engine edit against a registered Pascal command and a real desktop route; for each missing domain add the command, permission gate, atomic session history entry, save/reopen proof, hostile-input limits, and explicit unsupported result. No feature is complete merely because a parser/helper exists.

## Queue discipline

- Work only one self-contained milestone at a time, beginning with P0.1 and P0.2 before visual feature parity.
- Read the listed Rust files completely enough to reproduce behavior; do not copy Rust wording or code into the Pascal implementation.
- Each milestone must have a real automation path, a behavior regression, an independent PDF check where applicable, and a live desktop check when `src\desktop` changes.
- Preserve `src\desktop\pcbookmarktree.pas` and all other incoming dirty files unless a separately scoped ownership decision is recorded by the operator.
- A generated PDF, nonempty export, screenshot, or source compilation is not proof of the feature unless the stored document state, visible result, reopen behavior, and failure/cancellation behavior are checked.
