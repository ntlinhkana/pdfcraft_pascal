# Fill & Sign subsystem design

## Intent

Rebuild PdfCraft-Pascal's Fill & Sign desktop workflow as one complete user-facing subsystem, using the Rust implementation in `crates/ui-egui/src/tools/fill_sign.rs`, `tools/sign_ui.rs`, `dialogs/signature.rs`, `canvas/signature_drag.rs`, and the shared comments/editing code as the behavioral specification.

The goal is that a user can choose a Fill & Sign item from the normal toolbar, place it on a PDF page, see its appearance, move or resize it, undo and redo it, save it, reopen the saved PDF in a fresh process, and independently verify both the stored annotation and its visible rendering.

## Goals

- Make the Fill & Sign command family direct and discoverable from the rebuilt toolbar and command palette.
- Support the existing product contract for typed text, date, checkmark, cross, dot, line, typed signature, drawn signature, image signature, and initials.
- Make placement work with mouse and keyboard, including Enter placement where the existing viewer contract supports it.
- Preserve editable marks until the user explicitly locks/ flattens them.
- Support selecting, moving, resizing, deleting, locking, undoing, redoing, saving, and reopening placed items.
- Preserve form fields and unrelated review comments when marks are flattened, matching the existing automation/core contract.
- Keep all state changes available through the automation command table as well as the desktop UI.
- Use translated user-facing labels and theme tokens; expose accessible names, roles, focus, and state for controls and drawn surfaces.
- Verify stored data and rendered appearance independently with qpdf, Poppler text extraction, and Poppler raster output.

## Non-goals

- Rebuilding the entire comments/annotation framework; reuse the existing annotation model and only add missing Fill & Sign-specific wiring.
- Replacing the MuPDF bridge or PDF object model unless a Fill & Sign acceptance case proves a concrete bridge defect.
- Implementing certificate-based digital signatures; those remain a separate subsystem.
- Enabling or repairing the Windows Print Spooler.
- Claiming that other editor tools, forms authoring, artwork editing, or the full Rust feature inventory are complete.
- Modifying the user's unstaged `src/desktop/pcbookmarktree.pas` edit.

## Anti-goals

- A UI that merely changes the selected toolbar icon without creating a stored PDF annotation.
- A success message when placement, save, flattening, or reopening did not change the expected document.
- A screenshot-only acceptance check.
- A rewrite that drops existing form fields, comments, attachments, links, metadata, or unrelated annotations.
- A hidden or desktop-only path that cannot be driven through automation.
- Repeated GUI smoke loops; the finished subsystem gets one batched GUI run after headless checks.

## Constraints

- Rust reference: `F:\Pdfcraft\pdfcraft`, current behavioral baseline `7e5dc9b62657248b8ee39702f518f5aee5da2673`.
- Pascal target: `F:\Pdfcraft\pdfcraft\pascal-port`.
- Build with Lazarus `C:\lazarus`, FPC 3.2.2, using `scripts/build.ps1 -LazarusDir C:\lazarus -Tests -Zip` and `-HeapTrace`.
- Push directly to `origin/100x/full-editor-recovery`; do not open a pull request.
- Preserve `pcbookmarktree.pas` and stage only subsystem-owned files.
- GUI launches are limited to one batched run for this major subsystem. Headless compilation, CLI automation, qpdf, Poppler and core tests do the majority of verification.
- The Windows Spooler is stopped and disabled; printer submission is not an acceptance prerequisite for Fill & Sign.
- Existing core APIs and automation commands are preferred over speculative new dependencies.

## Approaches

### 1. Reuse the existing annotation/automation core and rebuild only the desktop Fill & Sign route (chosen)

Keep `pcfillmarks.pas`, `pccommands.pas`, `pcview.pas`, `pcmain_extras.inc`, and the existing save/undo machinery as the base. Trace every desktop action from the Rust tool catalog to the Pascal action, then repair the toolbar placement mode, draft/signature dialog, selection/move/resize route, and flatten/save status. Add focused headless acceptance fixtures around the existing automation commands.

**Trade-off:** fastest path to a complete, independently verifiable subsystem; any latent core defect is discovered rather than hidden, but the core model is not replaced wholesale.

### 2. Replace Fill & Sign with a new annotation package and new UI

Create a new Pascal module that owns item types, appearance generation, placement transforms, selection, and persistence, then connect it to the existing session and writer.

**Trade-off:** cleaner isolated design if the current core is fundamentally wrong, but it duplicates PDF annotation and undo semantics, risks dropping existing forms/comments, and expands the proof surface substantially. Not chosen unless a headless acceptance case proves the current core cannot satisfy the Rust contract.

### 3. Implement Fill & Sign through an external worker

Serialize page geometry and mark data to the Python or native worker, let it produce a rewritten PDF, then reopen it in Pascal.

**Trade-off:** useful for specialized image/signature processing, but it makes interactive placement, undo, cancellation, and durable state harder and creates a second source of truth. Not chosen for the primary path.

## Behavioral contract

### Tool and state model

- The active Fill & Sign tool is one of the Rust `FillTool` equivalents: text, check, cross, dot, line, date, signature, or initials.
- A placed item is an editable annotation/fill mark with page, displayed rectangle, kind, content or image/strokes, appearance style, author, and lock state.
- A draft or pending placement is not saved until placement is committed.
- The saved PDF contains the mark and its appearance; a fresh process reconstructs the same mark list and page rendering.

### Placement

- Selecting a tool changes the viewer into Fill & Sign placement mode and focuses the page canvas.
- Clicking or pressing the supported placement key produces one item at the requested page coordinates.
- Typed text and date use the configured text size/color/border settings; signature and initials use the selected saved/drawn/image signature.
- A cancelled dialog or incomplete signature does not create an item and does not dirty the document.
- Coordinates are transformed consistently with page rotation and the displayed top-left coordinate contract used by automation.

### Editing

- Selecting an unlocked mark exposes its editable bounds and the appropriate move/resize route.
- Move and resize update the same item rather than creating a duplicate.
- Delete removes the selected item and is undoable.
- Lock prevents move/delete/style changes through both UI and automation; attempted changes return an error or leave state unchanged according to the existing command contract.
- Undo and redo restore the mark list, item rectangles, lock state, and document dirty state.

### Save and flatten

- Normal save retains editable Fill & Sign annotations.
- Lock/flatten applies the visible marks to page content while retaining form fields and unrelated review comments as specified by the existing `fill_sign_flatten` implementation.
- Save validates output before replacing the target and does not report success for invalid bytes.
- Reopening in a fresh process preserves the expected editable or flattened result.

## Reuse and expected code boundaries

### Rust specification

- `crates/ui-egui/src/tools/fill_sign.rs`: FillTool catalog, validation bounds, typed text appearance, signatures, image/stroke conversion, and placement semantics.
- `crates/ui-egui/src/tools/sign_ui.rs` and `dialogs/signature.rs`: typed/drawn/image signature acquisition, saved signature behavior, and cancellation.
- `crates/ui-egui/src/canvas/signature_drag.rs` and canvas/page tools: move, resize, selection, keyboard, and pointer behavior.
- `crates/ui-egui/src/editing.rs` and comments modules: undoable annotation edits, appearance persistence, and locking.

### Pascal implementation candidates

- `src/desktop/pcmain.pas` and `src/desktop/pcmain_extras.inc`: action routing, Fill & Sign dialogs, placement callbacks, status/error reporting, save behavior.
- `src/desktop/pcview.pas`: page coordinate conversion, mode switching, drag path, selection focus, keyboard placement, and pointer events.
- `src/core/pcfillmarks.pas`: item model, appearance data, list/move/flatten behavior.
- `src/automation/pccommands.pas`: `fill_sign_add`, `fill_sign_list`, `fill_sign_move`, `fill_sign_flatten`, and `doc_save` integration.
- `src/core/pcedits.pas`, `src/core/pcsession.pas`, `src/core/pcdocument.pas`: undo/redo, atomic save, validation, and reopen behavior.
- `src/desktop/pctoolbaredit.pas`: direct tool commands only; do not reintroduce list-selection-only behavior.

## Acceptance fixtures and evidence

Create disposable fixtures under ignored `build/` paths only. Use the existing `tests/parity_fixtures.py` input plus a generated page with enough whitespace for several mark kinds and an interactive B fixture containing fields, links, bookmarks, layers, and an attachment.

Headless checks must cover:

1. `fill_sign_add` for text, date, check, cross, dot, line, typed signature/initials, and at least one image or drawn-stroke signature.
2. `fill_sign_list` reports stable IDs, kinds, rectangles, and lock state.
3. `fill_sign_move` changes exactly the requested item rectangle and rejects a locked item.
4. `fill_sign_flatten` preserves fields/comments/links while changing visible page content and removing editable fill marks as specified.
5. `doc_save` and fresh `doc_open` preserve the expected state.
6. Undo/redo through automation restores the exact mark set and rectangles.
7. qpdf accepts each saved output; Poppler text extraction proves typed text; Poppler raster output proves visible marks and flattening.
8. Failure cases leave the source and previous saved output unchanged.

One GUI run, after all production code and headless checks pass, must exercise: open fixture, choose each representative tool from the direct toolbar, place text and a signature, move/resize one item, undo/redo, save, reopen or use a fresh process, and lock/flatten. Capture the accessibility tree with each screenshot. No second GUI run is allowed for micro-fixes; failures return to source/headless work first.

## Success criteria

The subsystem is a milestone only when the normal desktop route and automation route both mutate the same PDF-backed state; typed/drawn/image marks render and reopen; move/resize/undo/redo/lock/flatten are durable; independent qpdf/Poppler checks pass; release/tests/ZIP and HeapTrace builds pass; one batched GUI run confirms the integrated route; and the production source is committed and pushed directly while `pcbookmarktree.pas` remains unstaged.

## Open builder calls

- Choose the smallest coherent first fixture set that covers all mark families; the builder may add cases when a failure reveals a missing invariant.
- Prefer existing `pcfillmarks` and `pccommands` until a concrete independent check proves their representation cannot preserve Rust behavior.
- Keep image/signature decoding bounded by existing hostile-input and max-byte rules.
- Do not introduce a new dependency without checking repository licence rules.
