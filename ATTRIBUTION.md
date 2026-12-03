# Dependency and fixture provenance

PdfCraft-Pas uses the PdfCraft repository's MIT or Apache-2.0 terms. `scripts/make_resources.ps1` draws the application icon for the Windows resources. The icon is original to this port.

The build uses these unmodified, pinned runtime packages. `scripts/fetch_dlls.ps1` records the source URL and SHA-256 for each archive, model and separately downloaded notice.

| Component | Version and source | Licence |
| --- | --- | --- |
| PDFium | Chromium 8193 Windows x64 from [pdfium-binaries](https://github.com/bblanchon/pdfium-binaries/releases/tag/chromium%2F8193) | BSD-3-Clause and third-party notices packaged with the binary |
| qpdf | 12.4.2 MSVC x64 from [qpdf releases](https://github.com/qpdf/qpdf/releases/tag/v12.4.2) | Apache-2.0, with qpdf's bundled third-party notices |
| Visual C++ runtime | Microsoft-signed x64 runtime DLLs from the upstream qpdf Windows archive | Microsoft Visual C++ Redistributable terms |
| Tesseract and Leptonica | Tesseract 5.2.0 and Leptonica 1.82.0 x64 DLLs from the [Tesseract NuGet package](https://www.nuget.org/packages/Tesseract/5.2.0) | Apache-2.0 and BSD-2-Clause respectively |
| OCR language and orientation models | Arabic, Chinese (Simplified), English, French, German, Hebrew, Japanese, vertical Japanese, Spanish, Vietnamese and orientation data from [tessdata_fast 4.1.0](https://github.com/tesseract-ocr/tessdata_fast/tree/4.1.0) | Apache-2.0 |
| Inter UI fonts | Upright Inter faces from the pinned [PdfCraft font assets](https://github.com/storytold/pdfcraft/tree/7e5dc9b62657248b8ee39702f518f5aee5da2673/assets/fonts). The fetch script verifies the font files and licence before embedding. | OFL-1.1 |
| Interface icons | Lucide 0.468.0 from [lucide-icons/lucide](https://github.com/lucide-icons/lucide/tree/0.468.0). `scripts/make_icon_atlas.ps1` verifies the upstream archive and renders the selected icons as `src/desktop/art/workbench-icons.png`. The license accompanies the atlas. | ISC and MIT notices |

Free Pascal and the Lazarus Component Library are build inputs from the local Lazarus installation. Integration tests use the PdfCraft form and signature fixtures under `crates/ui-egui/tests/data/` and `crates/sign/tests/data/`. `tests/core_tests.lpr` generates its other PDF, form, image, and redaction inputs. `tests/corpus.ps1` checks the repository's pinned [PDF.js test corpus](https://github.com/mozilla/pdf.js/tree/5d923c9600b1da6772cca2e167356b13b8a9aa9e/test/pdfs). Generated inputs, corpus files, and screenshots go in `build/`.
