# Dependency and fixture provenance

PdfCraft-Pas uses the PdfCraft repository's MIT or Apache-2.0 terms. `scripts/make_resources.ps1` draws the application icon for the Windows resources. The icon is original to this port.

The build uses files from these pinned runtime packages. The fetch and build scripts verify the source archives and record their hashes.

| Component | Version and source | Licence |
| --- | --- | --- |
| MuPDF | Artifex Software MuPDF 1.28.7, built from the verified [source archive](https://mupdf.com/downloads/archive/mupdf-1.28.7-source.tar.gz). `scripts/build_mupdf.ps1` applies `src/native/patches/jbig2-intermediate-regions.patch`, links it into `pdfcraft_mupdf.dll`, and packages the patch with MuPDF's third-party and font notices. | AGPL-3.0-or-later for MuPDF. See `licenses/mupdf/` in the portable build. |
| CPython and Pillow | [CPython 3.13.17](https://www.python.org/downloads/release/python-31317/) and [Pillow 13.0.0](https://pypi.org/project/pillow/13.0.0/), pinned and bundled offline by `scripts/fetch_scan_worker.ps1`. The scan cleanup worker is original to this port. | PSF and MIT-CMU with embedded Python and Pillow licence notices. |
| PDFium | `deps/pdfium/` retains the previous Chromium 8193 Windows x64 [pdfium-binaries](https://github.com/bblanchon/pdfium-binaries/releases/tag/chromium%2F8193) dependency for legacy comparison. | MIT for the package, BSD-3-Clause for PDFium, and third-party notices under `deps/pdfium/licenses/` |
| qpdf | `deps/qpdf/qpdf-12.4.2-msvc64/bin/` retains qpdf 12.4.2 MSVC x64 as an independent QA verifier from [qpdf releases](https://github.com/qpdf/qpdf/releases/tag/v12.4.2). | Apache-2.0, with the upstream notice under `deps/notices/` |
| Visual C++ runtime | `scripts/fetch_dlls.ps1` can restore Microsoft's x64 runtime DLLs locally from the upstream qpdf Windows archive. | Microsoft Visual C++ Redistributable terms |
| Tesseract and Leptonica | `deps/tesseract/x64/` contains x64 DLLs from Charles Weld's [Tesseract NuGet package 5.2.0](https://www.nuget.org/packages/Tesseract/5.2.0). The DLL reports Tesseract 5.0.0 at runtime. The bundled Leptonica version is 1.82.0. | Apache-2.0 and BSD-2-Clause respectively, with texts under `deps/notices/` |
| OCR language and orientation models | `deps/tessdata/` contains the Tesseract project's Arabic, Chinese (Simplified), English, French, German, Hebrew, Japanese, vertical Japanese, Spanish, Vietnamese and orientation data from [tessdata_fast 4.1.0](https://github.com/tesseract-ocr/tessdata_fast/tree/4.1.0). | Apache-2.0 |
| Inter UI fonts | `deps/fonts/` contains the Inter Project Authors' upright Inter faces from the pinned [PdfCraft font assets](https://github.com/storytold/pdfcraft/tree/7e5dc9b62657248b8ee39702f518f5aee5da2673/assets/fonts). The fetch script verifies the font files and licence before embedding. | OFL-1.1 |
| Interface icons | Lucide 0.468.0 from [lucide-icons/lucide](https://github.com/lucide-icons/lucide/tree/0.468.0). `scripts/make_icon_atlas.ps1` verifies the upstream archive and renders the selected icons as `src/desktop/art/workbench-icons.png`. The license accompanies the atlas. | ISC and MIT notices |

Free Pascal and the Lazarus Component Library are build inputs from the local Lazarus installation. Integration tests use the PdfCraft form and signature fixtures under `crates/ui-egui/tests/data/` and `crates/sign/tests/data/`. `tests/core_tests.lpr` generates its other PDF, form, image, and redaction inputs. `tests/corpus.ps1` checks the repository's pinned [PDF.js test corpus](https://github.com/mozilla/pdf.js/tree/5d923c9600b1da6772cca2e167356b13b8a9aa9e/test/pdfs). Generated inputs, corpus files, and screenshots go in `build/`.
