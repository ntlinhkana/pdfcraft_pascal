# AUTONOMOUS 6-HOUR RUST-TO-PASCAL PORTING CONTRACT (12 TICKS x 30 MIN)

## 1. MISSION & NON-NEGOTIABLE STANDARDS
You are porting `F:\Pdfcraft\pdfcraft\crates\` (working Rust reference implementation) into `F:\Pdfcraft\pdfcraft\pascal-port\src\` (Lazarus / Free Pascal Windows desktop app + CLI/automation host).
- **The Rust codebase is 100% present on disk.** NEVER guess UI layout, icon geometry, color tokens, keyboard shortcuts, scroll speeds, animation timings, or engine behavior. Read the exact `.rs` files listed in `PARITY_QUEUE.md` before writing Pascal code.
- **Zero visual or functional regressions ("looks okay to me" is banned):**
  - No white Win32 titlebars, white OS scrollbars, white `TComboBox`/dropdowns, white native `TButton`s, or white selection rectangles in dark mode.
  - No boxed card borders around flat command rows, no repeated blank-page placeholder icons, no missing right-aligned keyboard shortcuts, no fake `Pin tool` + up/down arrow hacks where Rust uses real drag-and-drop.
  - No 1950s glacial scrolling (5s to scroll what Rust scrolls in 0.2s) and no stripped-out UI animations.
  - No castrated dialogs (e.g. a Print dialog missing Printer selector, Copies, Collate, Grayscale, Two-sided, Paper setup, Size/Poster/Multiple/Booklet/Label tabs, Custom scale %, Orientation, Comments & Forms, Advanced accordion, or live calculated scale preview).
  - No dead buttons, no-op handlers, `// TODO` stubs, or modal-only hacks where Rust has direct inline/panel workflows.

## 2. ABSOLUTE BANS — ANY VIOLATION FAILS THE TICK
1. **NO SKILLS:** NEVER invoke, load, or follow `superpowers:*`, `code-review`, `systematic-debugging`, `test-driven-development`, `verification-before-completion`, or any workflow-theater skill.
2. **NO SUBAGENTS:** NEVER call `Agent(...)` or spawn background code-review subagents (gateway `codex.del4yowo.id.vn` hits Cloudflare HTTP 524 at 120s and stalls the session for 30+ minutes).
3. **NO BUREAUCRACY:** NEVER create or modify `docs/superpowers/*`, specs, plans, SDD ledgers, "Rulings", or standalone progress markdown files. The ONLY tracking file is `F:\Pdfcraft\pdfcraft\pascal-port\PARITY_QUEUE.md`.
4. **NO FILLER OR FAKE WORK:** NEVER waste a tick on HeapTrace / memory-leak hunts, micro-optimizations, algorithm tweaks, toy isolated hidden-form `*_contract.lpr` tests that skip `TMainWindow`, or trivial 15-line commits (like arrow-key nudging) while ANY P0 or P1 milestone in `PARITY_QUEUE.md` is unchecked.
5. **NO PYTHON HUNK-STAGING SCRIPTS:** Use direct `git add <exact files you edited>`. NEVER create `build\stage-*.py` scripts.
6. **NO STASHING RULE FILES:** NEVER run `git stash push --include-untracked` or `git clean`. `LOOP_RULES.md` and `PARITY_QUEUE.md` must stay intact on disk and tracked in Git at all times.
7. **PROTECT PRE-EXISTING DIRTY FILES:** Do NOT revert, overwrite, or accidentally stage unrelated pre-existing dirty files (especially `src/desktop/pcbookmarktree.pas`, incoming `src/core/*`, `src/native/*`) unless the active ticket explicitly targets that file and preserves existing edits cleanly.
8. **NO NO-OP / BAILOUT TICKS:** Every 30-minute tick MUST produce real, substantial, compiled, live-booted production code pushed directly to GitHub `main`. Never pause to ask permission.

## 3. GIT WORKFLOW & DIRECT PUSH TO `origin main` (NO PULL REQUESTS)
The operator has full GitHub admin rights and explicitly forbids pushing to side branches or forcing manual Pull Requests.
- **Repo path & ownership:** Always run git in `F:/Pdfcraft/pdfcraft/pascal-port` (pass `-c safe.directory=F:/Pdfcraft/pdfcraft/pascal-port` if Git complains about `dubious ownership`).
- **Default branch:** `main` (`origin/main`). NEVER push to `100x/full-editor-recovery` or create new feature branches.
- **One-time alignment check (Tick 1, only if not already synced on `main`):**
  1. Ensure `git branch --show-current` is `main`.
  2. Run `git fetch origin`. If local `main` is behind `origin/main` or diverged, integrate `origin/main` cleanly (`git merge --no-edit origin/main` or fast-forward) without dropping any real ported code and without touching `LOOP_RULES.md` / `PARITY_QUEUE.md`.
  3. Commit `LOOP_RULES.md` and `PARITY_QUEUE.md` onto `main` so they are permanently tracked.
- **Every tick commit & direct push:**
  1. Inspect `git status --short`.
  2. Stage ONLY the production files you modified/created for the active milestone PLUS `PARITY_QUEUE.md` (`git add <file1> <file2> ... PARITY_QUEUE.md`).
  3. Commit with a clear message: `[P0.x / P1.x] <concrete summary> (Rust parity: <key .rs files>)`.
  4. Push DIRECTLY to GitHub default branch:
     `git push origin main`
  5. If rejected as non-fast-forward: run `git fetch origin && git merge --no-edit origin/main`, re-verify build if merge touched code, and run `git push origin main` again.
  6. Verify remote parity: confirm `git rev-parse HEAD` equals `git ls-remote origin refs/heads/main`.
  7. NEVER open a Pull Request and NEVER silently fall back to pushing to a side branch. If GitHub genuinely blocks direct push with a server-side hook or branch-protection error (`GH006` etc.), print the EXACT stderr verbatim in your report.

## 4. WIN32 / LCL IMPLEMENTATION STANDARDS (MANDATORY FOR ALL UI CODE)
When porting Rust `egui` UI to Lazarus LCL on Windows:
1. **Universal Dark Titlebar (`ApplyDarkWindowFrame`):**
   - Call Win32 `DwmSetWindowAttribute(Handle, 20, @UseDark, SizeOf(UseDark))` with fallback to attribute `19` (`DWMWA_USE_IMMERSIVE_DARK_MODE`) on EVERY `TForm` descendant (`pcmain`, `pcprintview`, `pcdialogs`, `pcextradialogs`, `pcpreferences`, `pcfilldialog`, `pcsignatureview`, `pcocrview`, `pcocroptions`, `pcredactview`, `pccameraview`, `pcscancleanview`, `pcnumberpages`, etc.) during `Create`, `CreateWnd`, and live theme changes.
2. **Custom Dark Controls in `pcchrome.pas` (Eliminate All White Win32 Artifacts):**
   - Raw Win32 `TScrollBox` / `TListBox` scrollbars, `TComboBox` dropdowns, standard `TButton`, and default `TEdit` backgrounds stay glaring white in dark mode. Do NOT ship raw white controls in dark mode.
   - Build and reuse shared, DPI-scaled (`Scale96ToForm`), double-buffered custom-painted controls in `pcchrome.pas` driven by one unified theme token record (`Surface`, `Workspace`, `Panel`, `Border`, `BorderFocus`, `Hover`, `Selected`, `Accent`, `AccentHover`, `Text`, `TextMuted`, `TextDisabled`, `PrimaryButtonText`, `Danger`):
     - **Thin Overlay Scrollbar (`TDarkScrollContainer` / `TDarkOverlayScrollbar`):** Hide native Win32 scrollbars (`ShowScrollBar(Handle, SB_BOTH, False)` / suppress `WS_VSCROLL` & `WS_HSCROLL` painting), paint a 4–6 logical-pixel rounded thumb matching Rust `egui`, show clearly on hover/scroll/focus, support mouse-drag thumb, click-track paging, keyboard Up/Down/PgUp/PgDn/Home/End, and fast smooth wheel scrolling.
     - **Dark Combobox / Dropdown (`TDarkComboBox`):** Custom-painted dark box + chevron + custom dark borderless popup list window with thin dark scrollbar and keyboard navigation.
     - **Dark Buttons / Pills / Segmented Tabs / Checkboxes / Radios / Inputs / Collapsible Accordions:** Rounded geometry matching Rust `egui` screenshots (e.g., pill `Restore Defaults`, blue pill `Print`, dark outline pill `Reset`, 5-tab segmented `Size | Poster | Multiple | Booklet | Label`, rounded dark search box with magnifying-glass icon).
3. **Scroll Physics & 60fps Animations (`pcscrollclock.pas` + `pcchrome.pas`):**
   - **Wheel Responsiveness:** 1 wheel notch (`WHEEL_DELTA = 120`) MUST travel **90–120 logical px** (DPI-scaled), accumulating fractional trackpad/high-res deltas. Scrolling a 25-item toolbar or panel must feel crisp (~0.2–0.4s), never sluggish.
   - **Smooth Easing (`16ms TTimer`):** Drive scroll target interpolation (`pos := pos + (target - pos) * 0.28`, snap when `Abs(target - pos) < 0.5`) and immediately cancel momentum on direct pointer drag, thumb drag, or keyboard navigation. Preserve page-turn edge semantics on the document canvas.
   - **Real 60fps Transitions:** Drive smooth hover fade (100–140ms), panel/drawer/popover open & close transitions (140–180ms), accordion height expand/collapse (140ms), and active tab/segment indicator slide. State changes must remain instant/deterministic for keyboard/automation even if animation is mid-flight or disabled.
4. **Startup Safety (Zero Access Violations):**
   - Audit field construction order in `TMainWindow.Create` and every dialog constructor before invoking `PopulateTools`, `SetTheme`, `ChangeVisibility`, `UpdateCommands`, or `Resize`. Guard every method that can run during construction against `nil` sibling controls.
5. **Automation Parity:**
   - Every user-visible desktop action or option must also remain wired through the registered Pascal command table (`src\automation\pccommands.pas`) and core engine (`src\core\`).

## 5. MANDATORY BUILD, LIVE BOOT & VISUAL SCREENSHOT GATE (ANTI-SLOP)
"Compiled cleanly" or "hidden-form test passed" is NEVER sufficient proof for desktop UI milestones.
1. **Full Build & Core Tests:**
   - Run `scripts\build.ps1 -LazarusDir C:\lazarus -Tests -Zip` in `F:\Pdfcraft\pdfcraft\pascal-port`.
   - Fix EVERY compiler warning/error and EVERY failing core test before moving on.
2. **Mandatory Live Boot of `dist\pdfcraft-pas.exe` (whenever ANY file under `src\desktop\` changed):**
   - Launch the freshly built `F:\Pdfcraft\pdfcraft\pascal-port\dist\pdfcraft-pas.exe` ONCE for this tick.
   - Confirm ZERO startup Access Violation / crash dialog, confirm real top-level window handle exists and stays alive.
3. **Mandatory Visual Self-Inspection (for P0 and ALL UI milestones):**
   - While `dist\pdfcraft-pas.exe` is running, open/navigate to the UI surface modified in this tick (e.g., main dark chrome, Edit Toolbar drawer, Print dialog, Inspector panel, Edit/Fill panel) using keyboard shortcut, command line, or automation channel.
   - Capture the live window rectangle to `F:\Pdfcraft\pdfcraft\pascal-port\build\tick-verify.png` via PowerShell (`System.Drawing.Graphics.CopyFromScreen` / `PrintWindow`).
   - Close `pdfcraft-pas.exe` cleanly (exit code 0, zero hanging processes).
   - **CALL THE `Read` TOOL ON `F:\Pdfcraft\pdfcraft\pascal-port\build\tick-verify.png` AND AUDIT EVERY PIXEL RUTHLESSLY:**
     - Any white OS titlebar in dark mode? -> **FAIL. FIX IMMEDIATELY.**
     - Any white OS scrollbar track/thumb covering or sitting beside dark panels? -> **FAIL. FIX IMMEDIATELY.**
     - Any white `TComboBox`, white `TButton`, or white input box in dark mode? -> **FAIL. FIX IMMEDIATELY.**
     - Any boxy borders around flat toolbar rows, repeated blank-page icons, missing right-aligned shortcuts, or leftover fake `Pin tool` buttons? -> **FAIL. FIX IMMEDIATELY.**
     - Any clipped text, overlapping controls, broken DPI layout, or missing Print Dialog sections? -> **FAIL. FIX IMMEDIATELY.**
   - For PDF-mutating milestones (Print imposition, Edit text, Redaction, Fill & Sign, Forms, OCR, Protect, Export, Combine), also run independent `qpdf --check` and `pdftotext` / `pdftoppm` verification on the saved output PDF.
   - **Delete or leave `build\tick-verify.png` untracked** (never commit scratch PNGs to Git).

## 6. EXECUTION SCHEDULE & 12-TICK (6-HOUR) BUDGET
- **Tick cadence:** 30 minutes per tick, maximum **12 ticks (6 hours total)**.
- **Tick counter:** Track `Ticks completed: X / 12` at the top of `PARITY_QUEUE.md`. Increment by 1 at the end of every tick.
- **Strict order:** Pick the FIRST `[~]` milestone in `PARITY_QUEUE.md`, or if none, the FIRST `[ ]` milestone (`P0.1 -> P0.2 -> P0.3 -> P0.4 -> P1.1 -> P1.2 -> ... -> P1.20`). NEVER skip P0 to work on P1.
- **Time budget per tick (~20–25 min active work so the next 30m cron tick never collides):**
  - 3–5 min: Read ALL listed Rust `.rs` files and current Pascal `.pas` targets.
  - 12–15 min: Port real, complete Pascal implementation (UI + engine + command wiring).
  - 4–6 min: Run `scripts\build.ps1 -LazarusDir C:\lazarus -Tests -Zip`, live-boot `dist\pdfcraft-pas.exe`, capture & `Read` `build\tick-verify.png`, fix any defect caught, update `PARITY_QUEUE.md`, commit & `git push origin main`, verify remote SHA.
- **Partial progress rule for huge milestones (e.g. P0.1 or P0.4):**
  - NEVER mark `[x]` unless 100% of that milestone's concrete requirements pass code, build, live boot, and visual screenshot inspection.
  - If a milestone legitimately requires 2 ticks, finish a complete, compiling, visually verified vertical slice in Tick 1, mark it `[~]`, write a concise `Remaining for next tick:` bullet list directly under that milestone in `PARITY_QUEUE.md`, commit & push to `main`, and finish it on the next tick.
- **End-of-tick output (strict 7 lines, no essay):**
  - `Tick:` `X / 12`
  - `Milestone:` `ID` + `[~]` or `[x]`
  - `Rust read:` exact `.rs` files inspected
  - `Pascal changed:` exact `.pas`/`.inc` files modified
  - `Build & Visual Audit:` build/test status + concrete findings from `Read(build\tick-verify.png)`
  - `Git Push:` `origin/main` + verified remote SHA
  - `Next tick:` exact next milestone ID (or `STOPPED — 12/12 ticks complete`)
- **HARD AUTO-STOP:** Once `Ticks completed` reaches `12 / 12` (or all P0 + P1 milestones are `[x]`), immediately call `CronDelete` on the active recurring loop job so the 6-hour run terminates cleanly and stops API usage.