# PdfCraft-Pas

PdfCraft-Pas is a native Windows x64 build of PdfCraft using Lazarus and Free Pascal. It uses the Rust workspace as its behaviour specification. The desktop and command-line programs share the same document model, commands and undo history implementation.

## Run

Extract the portable archive into a writable folder and start `pdfcraft-pas.exe`. Keep `pdfcraft_mupdf.dll`, the OCR DLLs, `tessdata`, and `scan-runtime` beside the programs. `portable.txt` keeps preferences and recovery data in the local `data` folder. Without that marker the desktop uses the Windows user data folder. Rendering, PDF editing, and OCR run offline.

~~~powershell
.\pdfcraft-pas.exe --two-paged .\manual.pdf
.\pdfcraft-pas-cli.exe info .\manual.pdf --fonts
.\pdfcraft-pas-cli.exe text .\manual.pdf --pages 1-3
.\pdfcraft-pas-cli.exe edit .\manual.pdf --rotate 1:90 --out .\rotated.pdf
.\pdfcraft-pas-cli.exe combine .\manual.pdf .\appendix.pdf --out .\book.pdf
.\pdfcraft-pas-cli.exe extract .\book.pdf --pages 1,3-5 --out .\selections.pdf
.\pdfcraft-pas-cli.exe split .\book.pdf --every 4 --out-dir .\parts
~~~

Open the desktop command palette with `Ctrl+K`. Use `F4` for the Tools panel, `Shift+F4` for the Inspector and `Ctrl+G` for the next search match.

Use the caption gear or **File → Preferences** to search and change the theme, opening and page display settings, scroll speed, form highlights, comment author and Fill & Sign defaults. **OK** saves the settings. **Cancel** discards changes made in the dialog.

Under **General & Interface**, set **Tools panel side** and **Navigation rail side** independently. The inspector follows the navigation rail. Scroll over the rail to reach its lower controls in a short window.

Use **View → Full screen mode** or `Ctrl+L` for the reading presentation. It hides the application chrome and fits one page or spread. `Esc` returns to the previous display, and the presentation options are in Preferences.

Use **View → Scroll speed** to choose Slow, Normal, or Fast for the mouse wheel and arrow keys. By default, wheel animation follows the Windows animation setting and the display refresh rate.

Use the gear at the bottom of **Quick tools** to open **Edit Toolbar**. Search for a command and drag it onto the toolbar or select **Pin tool**. Drag pinned commands to reorder them or drop them back in the list to remove them. The move buttons and **Remove tool** work from the keyboard. **Restore Defaults** clears your pins.

Use **Freehand-Highlight** from the Review tools or the command palette to draw a translucent, editable highlight. Drag on a page, then save or undo as you would for an ink comment.

Save validates the temporary PDF in a separate process with the MuPDF bridge before replacing the destination. During a longer check, **Cancel save** keeps the previous file and the pending edits. Saving in place reserves the original file against other writers while validation runs.

Open **Combine files** from Home or the command palette. Browse for files from one or more folders or paste a file path. Use **Move earlier** and **Move later** to set their order. **Combine** opens the result in a new tab, where **Save** gives it a filename.

Open **Compare files** from Home or the **File** menu. Pick both versions in the same dialog. You can select open tabs, browse for PDFs, or enter file paths. From an open document, that tab starts as the newer version. To limit the comparison to specific pages of the newer file, enter a range such as `2,5-7` and click **Compare**. **Visual** compares corresponding pages. **Text** lists inserted, removed, and replaced words across page boundaries. Select a result to see its position in both versions. **Mark differences** adds review comments to the newer PDF as one undoable step. **Create PDF report** opens a separate, selectable report ready to save. **Report** shows the same results as JSON.

Use **Scan & OCR → Enhance scanned file** to reduce shadows or speckles in full-page scans without clearing their searchable text, links, or comments. Choose the pages and apply the cleanup. Undo restores the source scans.

Open **Convert → Enhance camera image** to straighten a photographed document. Adjust the four corners in the preview, choose the appearance, then click **Enhance page**. Save keeps the change and Undo restores the original page. Automation exposes the same operation as `page_enhance_camera`.

**Recognize text** supports Arabic, Chinese (Simplified), English, French, German, Hebrew, Japanese, vertical Japanese, Spanish and Vietnamese. Hold Ctrl when choosing languages for a multilingual scan. In automation, pass a language such as `eng+vie` to `ocr_recognize`.

OCR skips pages that already contain text by default. Verify opens at the first page with recognized words and marks skipped pages in its page list. Use region OCR in Verify or set `allow_existing_text: true` in automation to recognize text on those pages. Each requested language model must load before recognition begins.

**Cancel** in OCR Verify discards pending recognition and corrections. In folder OCR, **Cancel** finishes the current file and keeps completed outputs. Choose an output folder separate from the input folder.

Choose **Editable text PDF** in OCR to save verified words as editable page text in a separate PDF. Unicode output embeds the required glyph outlines when the bundled fonts provide them. Use **Searchable PDF** to retain the original scan appearance. **Dictionary** in OCR Verify saves accepted words for the selected language and skips them when navigating uncertain words. In automation, pass `output: "editable"` with `out` pointing to a new PDF, or pass `verify_only: true` with a `dictionary` array to see which words need review.

**Fill & Sign** places text, dates, checkmarks and other marks on the page. Type a signature, draw one, or choose a PNG or JPEG. Click the PDF or press Enter to place the item. Drag to move it and use a corner to resize it. **Lock Fill & Sign items** bakes the marks into the page while retaining form fields and review comments. Set `flatten_fill_sign: true` in `doc_save` to lock marks when saving through automation.

Choose **Place signature → Scan** to remove paper and shadows from a signature photo. Adjust the crop and ink sensitivity, then choose **Use scan** and **Use signature**. The background stays transparent when placed on the page. Automation accepts `scan: true` with a photo `path` and an optional `sensitivity` from 0 to 100.

**Print** previews each output sheet. Choose a Windows printer or save an imposed PDF with selectable text. **Print selected area** accepts a rectangle drawn on the page or entered in points and previews it before printing or saving it as an image PDF.

Office import uses a separately installed LibreOffice. To select a specific installation, set `PDFCRAFT_SOFFICE` to the full path to `soffice.com` or `soffice.exe`.

The **Comments** panel searches text, authors and review states. Its actions menu records review status and checkmarks, locks comments, and imports or exports comment threads. Choose XFDF or FDF to exchange comments and their appearances, or import the comments of another PDF.

The **Fields** panel opens properties for the selected field. On PDFs with XFA, **Import form data** and **Export form data** support XML and XDP datasets. The reader displays the PDF's fallback pages. A viewer with dynamic XFA support is required to lay out those datasets.

Use **Add alternate text** in the command palette to choose a tagged figure and edit its description. For decorative page artwork, choose **Mark as decorative** to keep it visible and remove it from the document’s tag tree. Save the PDF to keep the change. Automation exposes both options through `accessibility_figures` and `accessibility_set_alt`.

Open **Accessibility properties** to review the document checks. Select a failed language, title, tab order, or form field tag check and choose **Fix selected check**. Each fix can be undone before or after saving. Automation exposes the same fixes through `accessibility_fix` and `accessibility_autotag_form_fields`.

**Edit a PDF → Edit text and images** selects artwork on the page. Drag it or a corner, or press `Shift+F10` for transforms, reversible cropping, export and other actions. **Choose artwork** reaches the same menu from the keyboard. **Document properties → Initial View** controls how the saved PDF opens.

Press `Ctrl+Shift+H` to open **Find and replace**. Select a match with `Ctrl+G` or choose **Replace all**. Replacement uses the original text object's font. The result counts skipped matches, including text saved as scanned overlays or matches spanning unsupported text objects. Undo restores one replacement or the entire batch. Automation exposes the operation as `text_replace`.

**Edit existing text** also groups aligned rows from the same paragraph. The editor preserves the original font and style, wraps a longer replacement at the source width, and keeps the change editable after reopening. Automation can request this behavior with `paragraph: true` on `content_list` and `text_edit`.

**Export a PDF** writes editable DOCX text, HTML with inline images, Markdown, RTF, or a PowerPoint presentation with one page image per slide. **Redact a PDF** marks rectangles or text matches. **Export redacted copy → Preserve unmarked text** removes marked content from a new file and retains text outside those areas. Choose **Image-only copy** when the source uses shared or partly covered graphics that cannot be removed without changing surrounding content. Image-only copies contain page pixels.

## Automation

`tools` lists the supported tools and their argument schemas. A script is a JSON array of tool calls. A failed call stops execution and marks later steps as skipped in the report.

~~~json
[
  {"tool":"doc_open","args":{"path":"manual.pdf"}},
  {"tool":"page_rotate","args":{"doc":1,"pages":"1","degrees":90}},
  {"tool":"doc_save","args":{"doc":1,"path":"rotated.pdf"}}
]
~~~

~~~powershell
.\pdfcraft-pas-cli.exe run --script .\steps.json --root .\work --report
.\pdfcraft-pas-cli.exe mcp --automation-read-root .\inputs --automation-write-root .\outputs --compact
.\pdfcraft-pas.exe --control 4242 --control-token-file .\control.token
.\pdfcraft-pas-cli.exe ui --control 4242 --control-token-file .\control.token inspect
~~~

The MCP server uses standard input and output. The two automation roots must already exist. The desktop control endpoint binds to loopback and creates an owner-only token file. Run it from a folder only your account can write to.

## Build and verify

Use Windows x64 with Lazarus 4.8, Free Pascal 3.2.2 for Win64, and 7-Zip. Pass `-LazarusDir` if Lazarus is outside `C:\lazarus`. The first build fetches and verifies the pinned MuPDF source, Windows C toolchain, scan worker runtime, and the Microsoft runtime files used by Tesseract. Later builds can use the local caches.

~~~powershell
.\scripts\build.ps1 -Zip
.\scripts\build.ps1 -HeapTrace
~~~

The standalone bridge can be rebuilt with `.\scripts\build_mupdf.ps1`. The script records the exact MuPDF source URL and SHA-256 under `licenses/mupdf`. MuPDF 1.28.7 is used under the AGPL-3.0-or-later option. Keep the matching corresponding source, build scripts, and notices available when conveying a MuPDF-linked build.

The release build writes `dist/` and the archive is `build/pdfcraft-pas-win-x64.zip`. The checked build is in `build/heap-dist/`. Open `src/desktop/pdfcraft_pas.lpi` in Lazarus after building the resources once through the build script. Use `-Tests` inside the workspace with the local tests, original PdfCraft fixtures, and the independent qpdf verifier.

See [PARITY.md](PARITY.md) for the implementation status and [ATTRIBUTION.md](ATTRIBUTION.md) for the dependency sources. The portable package carries notices under `licenses/` and the OCR model licence under `tessdata/`.
