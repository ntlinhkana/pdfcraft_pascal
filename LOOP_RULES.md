# AUTONOMOUS 6-HOUR RUST-TO-PASCAL PORTING RULES (12 x 30m TICKS)

## 1. ABSOLUTE BANS (ZERO TOLERANCE)
- **NO SKILLS:** NEVER invoke or follow any `superpowers:*`, `code-review`, or workflow-theater skills.
- **NO SUBAGENTS:** NEVER spawn background `Agent(...)` or code-review subagents (gateway Cloudflare HTTP 524 times out at 120s and stalls the tick).
- **NO BUREAUCRACY:** NEVER write `docs/superpowers/*`, specs, plans, SDD ledgers, "Rulings", or progress markdown files.
- **NO FAKE WORK:** NEVER waste a tick on memory-leak hunts, HeapTrace micro-optimizations, algorithm tweaks, toy hidden-form `*_contract.lpr` tests, or tiny 15-line filler commits (like keyboard-nudge tweaks) while P0/P1 items remain open.
- **NO PYTHON HUNK-STAGING SCRIPTS:** Use standard `git add <files you edited>` directly. Do NOT revert or stage unrelated pre-existing dirty files (keep `src/desktop/pcbookmarktree.pas` untouched until P1.3).
- **NO NO-OP / BAILOUT TICKS:** Every 30-minute tick MUST ship substantial, real, compiled, live-booted production code pushed directly to GitHub. Never stop early to ask permission or wait for review.

## 2. MANDATORY DIRECT PUSH TO GITHUB DEFAULT BRANCH (NO PULL REQUESTS)
The operator has full Git admin access and does NOT want to manually open or merge Pull Requests on GitHub.
- Determine the repo's default branch on origin (`git symbolic-ref refs/remotes/origin/HEAD` — e.g., `main` or `master`).
- **STOP pushing to side branches like `100x/full-editor-recovery`.**
- On Tick 1 (one-time branch alignment): if currently on a side branch (e.g., `100x/full-editor-recovery`), preserve any dirty working-tree files cleanly, switch to the default branch (`main`/`master`), fast-forward or merge the existing recovery commits into the default branch, and push directly to `origin <default-branch>`.
- On EVERY tick:
  1. Stage ONLY the production files you modified/added for this tick (`git add ...`) plus `PARITY_QUEUE.md`.
  2. Commit with a clear message citing the milestone ID and Rust source files ported.
  3. Push DIRECTLY to the default branch (`git push origin HEAD:<default-branch>` / `git push origin main`) bypassing PRs via configured Git admin credentials.
  4. If rejected for non-fast-forward, `git pull --rebase origin <default-branch>` (handling dirty files safely) and push again.
  5. Verify `git rev-parse HEAD` equals `git ls-remote origin refs/heads/<default-branch>`.
  6. NEVER open a PR. NEVER silently push to a feature branch as a fallback; if GitHub genuinely blocks direct push with a server-side hook/protection error, print the exact stderr verbatim.

## 3. QUEUE TRACKING (`F:\Pdfcraft\pdfcraft\pascal-port\PARITY_QUEUE.md`)
- On Tick 1, if headings lack checkboxes, add `[ ]` to every `### P0.x` and `### P1.x` heading (e.g., `### [ ] P0.1 — ...`).
- Strictly work top-to-bottom: **P0.1 -> P0.2 -> P0.3 -> P0.4 -> P1.1 -> ... -> P1.20**.
- Pick the FIRST `[~]` (in-progress) item, or if none, the FIRST `[ ]` item.
- Mark `[x]` ONLY when 100% of that milestone's concrete requirements from Rust are visibly implemented, wired, compiled, and live-boot verified.
- If a huge milestone (like P0.1 or P0.4) spans 2 ticks, complete a full working vertical slice in Tick 1, mark it `[~]`, and append a concrete `Remaining from Rust:` sub-list under that heading so the next tick finishes it immediately.

## 4. EXECUTION PROTOCOL PER 30-MINUTE TICK
1. **READ RUST FIRST (MANDATORY — DO NOT GUESS):**
   - Open and read the exact Rust source files listed under the active milestone in `F:\Pdfcraft\pdfcraft\crates\`.
   - Extract exact layout geometry, dark/light color tokens, vector icon paths, shortcut bindings, scroll delta/easing math, animation timings, widget states, and backend/engine logic.
2. **PORT COMPLETE REAL CODE INTO `F:\Pdfcraft\pdfcraft\pascal-port\src\`:**
   - **P0.1 Dark Chrome Standard:** Apply Win32 `DwmSetWindowAttribute` (attr 20 with attr 19 fallback) to EVERY `TForm` (main window + Print + Settings + Preferences + all dialogs). Zero raw white OS scrollbars, zero white `TComboBox`/dropdowns, zero white native buttons, zero ugly white list highlight boxes in dark mode. Reusable 4–6px rounded dark overlay scrollbar in `pcchrome.pas`.
   - **P0.2 Scroll & Animation Standard:** Override `WM_MOUSEWHEEL` / `OnMouseWheel` globally so 1 wheel notch scrolls ~90–120 logical px (DPI-scaled) with 16ms `TTimer` smooth easing/momentum across Edit Toolbar, side panels, inspector, dialogs, and canvas. Smooth 60fps hover/panel/drawer/accordion transitions.
   - **P0.3 Edit Toolbar Standard:** 1:1 with Rust `ui-egui` — flat hover rows (NO boxy bordered cards per row), unique vector icon per tool (zero repeated blank-page placeholder icons), right-aligned keyboard shortcuts (`V`, `H`, `Ctrl+K`, `Ctrl+3`, `Ctrl++`, etc.), pill-shaped `Restore Defaults`, and REAL drag-and-drop to/from toolbar (remove fake `Pin tool` + up/down arrows hack).
   - **P0.4 Print Dialog Standard:** 1:1 with Rust `print_ui` + `spooler` — full dark dialog, real Win32 printer enumeration & Properties, Copies, Collate, Grayscale, Two-sided, Paper size + Custom/Page Setup/Match page at 100%, PDF page size readout, Pages (All/Current/Range/More options/Reverse), segmented tabs (`Size`, `Poster`, `Multiple`, `Booklet`, `Label`), Fit/Actual/Shrink/Custom scale %, Orientation, Comments & Forms, Advanced accordion, dark-framed live preview with `< Sheet X of Y >` and calculated `PDF scale: XX.XX%`, real `Print` + `Reset`.
   - **All P1 Milestones:** Replace modal hacks and stubs with real Rust-parity UI + real `pccommands.pas` automation wiring + real engine logic (use native MuPDF/qpdf/Poppler/Win32 APIs where appropriate). Ban no-op buttons and TODO stubs.
3. **BUILD & MANDATORY LIVE BOOT CHECK:**
   - Run `scripts\build.ps1 -LazarusDir C:\lazarus -Tests -Zip` in `F:\Pdfcraft\pdfcraft\pascal-port`. Fix EVERY compiler error and failing core test.
   - Whenever `src\desktop\` was touched, launch the freshly built `dist\pdfcraft-pas.exe` once briefly (wait ~3–4s, confirm process stays alive with a real window handle and ZERO Access Violation / crash dialog, then close cleanly). NEVER commit or push a crashing binary.
4. **COMMIT, DIRECT PUSH & REPORT:**
   - Update `PARITY_QUEUE.md` (`[~]` or `[x]`).
   - Commit and push directly to `origin <default-branch>` and verify remote SHA.
   - Finish within ~20–25 minutes so the next 30m tick starts cleanly. Output a strict 6-line summary:
     - `Milestone:` ID + status (`[~]` or `[x]`)
     - `Rust read:` exact `.rs` files read
     - `Pascal changed:` exact `.pas`/`.inc` files modified
     - `Build & Live Boot:` pass/fail + exe check result
     - `Git Push:` `<default-branch>` + verified remote SHA
     - `Next tick:` exact next target