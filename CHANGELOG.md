# Changelog

All notable changes to Gridka will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.4.0] - 2026-12-12

### Added
- **Copy Selection as table** (⌃⌘C) and **Copy Selection (with column headers) as
  table** (⌃⇧⌘C) in the Edit menu. They copy all selected rows as tab-separated text,
  which pastes into a spreadsheet as a rectangular range. The rows are queried from
  DuckDB in the current sort and filter order, so the copy is not limited to cached
  pages. The status bar shows progress while a copy runs. A copy is limited to
  1,000,000 rows or 256 MB of text; use Save As for anything larger.
  (#15, #16, #19, thanks @lassevk)
- **Clickable web links.** `http://` and `https://` cell values can be opened with
  ⌘-click. A plain click still selects the cell and a double-click still edits it.
  This is off by default; turn it on in Settings → "Make web links clickable". Links
  that contain a username or password need a second opt-in.
  (#8, #18, thanks @therealmarv)
- **Setting: "Show column headers in uppercase".** Turn it off to show header names
  exactly as they appear in the file. (#10, #17, thanks @voke)
- **Setting: "Use monospaced font for cells".** (#7, #17, thanks @gingerbeardman)

### Fixed
- **Quick Look previews.** Gridka's Quick Look extension now shows its table preview
  for TSV files. The extension did not expose its preview entry point to Quick Look,
  and its content-type keys were in the wrong part of Info.plist.
  (#11, #12, thanks @hyein-cbio, and @dzg for the push)
- **Sorting by a column with repeated values.** Rows could be duplicated or skipped
  while scrolling, and the same applied to the new multi-row copy. Sorts now break
  ties by original row order, and Group By summary tabs do the same. (#19)
- **Column sorting shortcuts.** Corrected in the README and in-app help.
  (#14, thanks @gavinmorrison)
- Auto-fit column widths now measure with the font that cells are actually drawn in.
  (#17)

### Distribution
- Gridka is also available through Homebrew:
  `brew install --cask ceesaxp/tap/gridka`.
  The cask now also removes the app's sandbox containers on `zap`. (#9)

## [1.3.1] - 2026-08-19

### Fixed
- Cut/Copy/Paste (and Undo/Redo) now work inside a cell being edited — the Edit menu
  used a hard-targeted "Copy Cell" item for ⌘C and had no Cut/Paste items at all, so
  the field editor never saw the standard editing commands. ⌘C still copies the
  selected cell when the grid has focus.
- Saving no longer fails with "IO Error: Cannot open file .../tmp_<name>.csv:
  Operation not permitted". DuckDB's `COPY TO` wrote a sibling `tmp_` file and renamed
  it over the target, which the App Sandbox denies — the app only holds permission for
  the file the user picked. All exports now pass `USE_TMP_FILE false`. Affected Save,
  Save As, computed-column export and summary export.
- Save As encoding/delimiter accessory view no longer gets clipped in the narrower
  macOS 27 save panel — it now lays out as two flexible rows instead of one fixed
  476pt-wide row.

## [1.3.0] - 2026-04-23

### Added
- **Open Recent** submenu in File menu — tracks previously opened files across sessions

### Fixed
- Row number gutter overlapping first column when toggling View options in certain order
- Column header clicks (sort) blocked by row number overlay

## [1.2.1] - 2026-04-20

### Fixed
- Row number gutter overlapping first column when toggling View options in certain order
- Column header clicks (sort) blocked by row number overlay

## [1.2.0] - 2026-02-27

### Security
- Unified computed-expression validator — rejects multi-statement SQL payloads while allowing semicolons inside string literals

### Fixed
- SparklineHeaderCell teardown crash during tab/window close (4 crash signatures resolved)
- FileSession shutdown guards — async callbacks safely no-op when session is deallocated
- Deadlock from `DispatchQueue.main.sync` in summary computation replaced with non-blocking atomic check
- Stale page reload clamping — out-of-bounds row indexes from stale fetch callbacks safely ignored
- Queue ownership enforcement — main-thread config snapshotted before dispatch to queryQueue
- DuckDB engine lifecycle — force unwraps replaced with guarded error handling
- Bounds-safe DuckDB result accessors — row/column index validation before C API calls
- Summary counter synchronization — atomic counter prevents temp table name collisions

### Added
- 78 new crash-focused regression tests (teardown, shutdown, concurrency, reload clamping, injection)
- 172 total unit tests

## [1.1.0] - 2026-02-27

### Added
- Save group-by summary results to CSV via File > Save As
- Close prompt for summary tabs — warns before discarding group-by results
- Toggle sparklines on/off in Settings

### Fixed
- SparklineHeaderCell crash from NSCopyObject bitwise copy of Swift stored properties
- Silent save failures from `[weak self]` in async closures
- Sandbox entitlement changed from read-only to read-write for user-selected files

## [0.6] - 2026-02-27

### Added
- UI test infrastructure with XCUITest target and env-var based file auto-open hook
- Shared test helpers (`GridkaTestHelpers.swift`) with `#filePath`-based portable fixture paths
- Regression tests for async invalidation, stale fetch discard, and scroll stress (20 tests)
- Crash regression tests for FileSession under concurrent load (3 tests)
- Accessibility identifiers on status bar, filter bar, search bar for UI test coverage
- Empty state launch test and data-load verification in UI tests

### Changed
- Test fixture paths use `#filePath` resolution instead of hardcoded absolute paths
- UI tests use coordinate-based scroll gestures instead of scroll bar adjustment
- Bundle ID prefix updated to `org.ceesaxp.gridka`

### Fixed
- `cb-companies.csv` fixture path pointed to `~/Downloads/` instead of `Tests/`

## [0.5] - 2026-02-15

### Added
- Column sparklines — mini distribution charts rendered in every column header
- Column profiler sidebar (`Shift+Cmd+P`) — statistics, distribution histogram, and top values
- Value frequency panel — histogram and sortable value-count table with click-to-filter
- Computed columns (`Option+Cmd+F`) — user-defined formula columns using DuckDB SQL expressions with live preview
- Group By aggregation (`Option+Cmd+G`) — visual builder with column zones, multiple aggregation functions (COUNT, SUM, AVG, MIN, MAX, STDDEV), results open as a new tab
- Analysis toolbar (`Option+Cmd+T`) — quick access to frequency, profiler, computed column, and group by features
- Click-to-filter from frequency panel and column profiler
- Column type badges (color-coded: green=INTEGER, blue=VARCHAR, orange=FLOAT, purple=BOOLEAN, red=DATE)
- Read-only enforcement on summary/group-by tabs (blocks editing, column mutation, and computed column operations)

### Fixed
- View-state generation token prevents stale page fetch results from corrupting row cache
- Single-thread ownership assertions enforce main-thread/serial-queue boundaries
- SparklineHeaderCell summary lifetime hardened — clears state before column removal
- Force unwrap/cast crash points eliminated in 6 hot paths (replaced with optional chaining)
- Row count updates use deterministic completion callbacks instead of timing-based delays
- Fetch page completions always fire, even for stale generations, preventing fetchingPages bookkeeping leaks

## [0.4] - 2025-12-15

### Fixed
- Settings window exclusivity (multiple settings windows could open simultaneously)
- CSV quoting edge cases when saving edited files
- Edit menu column operations (copy column was not working correctly)
- Cell edit cursor jumping to unexpected positions

## [0.3] - 2025-11-20

### Added
- Multi-tab interface for opening multiple files simultaneously
- Cell editing with inline editor
- Column operations: insert, delete, rename, reorder
- Row operations: insert, delete
- Save edited files back to CSV
- Memory management improvements for large files

### Fixed
- Tab close crash caused by NSWindow release-when-closed and ARC conflict
- App icon updated with transparent background

## [0.2] - 2025-10-15

### Added
- Settings window with customizable preferences
- Status bar with file info (row count, column count, file size)
- Help window with keyboard shortcuts
- Row numbers column
- Cell highlight on selection
- App icon and CSV file association
- Quick Look preview extension for CSV files

### Fixed
- Search/filter bar visibility on file reload
- Status bar layering issues

## [0.1] - 2025-09-01

### Added
- Initial release
- Open any CSV/TSV file with auto-detection of delimiter, encoding, headers, and column types
- Virtual scrolling powered by DuckDB for files of any size (100M+ rows)
- Column sorting (click header) and multi-column sort (Shift+click)
- Type-aware column filtering (text, numeric, date, boolean operators)
- Global search across all columns with match highlighting (Cmd+F)
- Column management: resize, reorder, hide/show, pin, auto-fit
- Detail pane for inspecting long text, URLs, and JSON content
- Drag-and-drop file opening
- Filter bar with visual filter chips
- DuckDB-powered SQL engine for all data operations
