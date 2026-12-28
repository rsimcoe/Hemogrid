# Hemogrid Product Guide

This is the canonical product and design reference for Hemogrid. Read it before changing the language, file format, command surface, engine or user interface.

It defines the intended product contract. It does not claim that every capability is implemented. When implementation and this guide disagree, resolve the difference in the same change rather than allowing silent drift.

## 1. What Hemogrid is

Hemogrid is a local-first, keyboard-first spreadsheet for people and AI agents.

It combines:

- Modal, Vim-inspired editing for navigation, selection and commands.
- A practical subset of Excel formula syntax and A1 references.
- A plain-text workbook format that people and language models can read, write and diff.
- A headless command interface with the same capabilities as the application interface.
- One implementation in Blood, from the calculation engine through the native UI.

A Hemogrid session has no mouse-operated interface. Navigation, selection, editing, formatting, file management and help all work from the keyboard. Named commands are the primary interface; keybindings are shortcuts to those commands.

The product is not a claim of complete Microsoft Excel compatibility. It is a precise, testable subset with predictable behaviour.

## 2. Identity and vocabulary

| Term | Meaning |
|---|---|
| **Hemogrid** | The product. One word, capital H. |
| `hemo` | The command name and headless CLI. Lowercase. |
| `.grid` | The native workbook file extension. |
| **Workbook** | One `.grid` document. |
| **Sheet** | A grid of cells inside a workbook. |
| **Cell** | An address such as `B3` or `$B$3`, with an input, a displayed result and optional formatting. |
| **Command** | A named semantic operation, written with `:` in the interface and available through the CLI. |
| **Keybinding** | A keyboard shortcut that invokes a command. |
| **Agent** | A person or program operating Hemogrid through files, commands or the CLI. |

Rules:

- Keep the blood theme in the name and visual identity. Do not put "Excel" in the product, package or command names.
- Use "formula" for expressions such as `=SUM(B2:B10)` and "value" for the result of evaluating a cell.
- Use "clear" for removing cell contents. Do not describe clearing a selection as deleting rows.
- The native format begins with `hemo 1`. Its schema version is independent of the application release.
- Data is called a workbook, never a database. Hemogrid is not a general SQL product.

## 3. Design principles

These are invariants. A feature that violates one of them does not fit Hemogrid without a deliberate revision of this guide.

### 3.1 Keyboard only

- No workflow requires a pointer. The application does not depend on mouse clicks, hover, drag selection, drag-to-resize, right-click menus, a ribbon or a toolbar.
- File opening and saving use commands and paths as the primary interface (preserving headless CLI parity). An optional keyboard-invoked Explorer path picker (`Ctrl+B` in Command mode) may populate the command line path, but never replaces text-command file operations.
- Cell editing and formula entry use existing Blood UI text-editing controls. Text editing, selection and input-method composition are not reimplemented from scratch.
- Keyboard access does not replace semantic accessibility. The grid exposes an active cell and its value, position and mode to assistive technology.
- Keyboard-invoked Help (`?`, the Help menu, or `:docs`) may open local HTML reference guides (`shortcuts.html`, `functions.html`) in the system browser through an explicit host effect, without replacing the in-app keyboard reference.

### 3.2 Agent parity

- Every capability has a named command and is available headlessly.
- There are no human-only features hidden behind key sequences and no agent-only features inaccessible from the interface.
- The UI, command line, scripts and headless CLI use the same engine and the same semantic operations.
- A command log records semantic actions, such as setting `B3` to a formula, not raw keystrokes. It is suitable for undo, traces and future macro recording.
- Agents never need to scrape a terminal screen or interpret rendered pixels to understand workbook state. They read files or structured query results.

### 3.3 Plain text and derived state

- `.grid` files are UTF-8, line-oriented and human-readable.
- Persisted state records inputs and layout. Calculated values are derived on load and are never authoritative on disk.
- Load accepts declarations in any order. Save writes a canonical order and formatting.
- Unknown format versions and declarations fail loudly. They are never silently ignored.
- Writes are atomic. A save never leaves a partially written workbook as the only copy.

### 3.4 One semantic core

- One Blood implementation owns cell inputs, formulas, dependency tracking, recalculation, reference translation, formatting and undo.
- The interface does not calculate formulas, translate references or format numbers independently.
- The CLI and UI do not have separate business logic.
- In-process calls are used directly. There is no cross-language engine boundary or external service in the application architecture.
- The complete application is implemented in Blood. No second UI framework or Rust shell is part of the product.

### 3.5 Commands before convenience

- A feature is complete only when it has a semantic command, help text, argument completion and a headless test.
- A keybinding is optional and is added only after the command exists.
- Menu-like functions are commands. Examples include `:format`, `:width`, `:height`, `:sort`, `:import` and `:export`.
- Prefer clear, predictable command names over cryptic abbreviations. Reserve Vim's established names for their established meanings, such as `:w`, `:e` and `:q`.

### 3.6 Incremental capability, fixed foundations

- Add capabilities one operation at a time. Each addition must preserve the file format rules, command parity and engine invariants.
- Do not add two paths for the same operation, such as a UI-only sort and a CLI-only sort.
- Do not add speculative commands or keybindings before their semantics and tests exist.
- Breadth is not correctness. The supported formula subset is explicit, documented and covered by conformance tests.

## 4. Interaction model

The interface is a modal editor over a grid. A small number of modes is preferable to overlapping shortcuts.

| Mode | Purpose | Representative input |
|---|---|---|
| **Normal** | Navigate and issue commands | `h j k l`, arrows, `gg`, `G`, `v`, `y`, `d`, `p`, `u`, `Ctrl+r`, `:`, `/`, `?` |
| **Insert** | Edit the active cell | Ordinary text entry; `Enter` and `Tab` commit and move; `Esc` commits and returns to Normal |
| **Visual** | Select a rectangular range | Motions extend the selection; commands operate on that range |
| **Command** | Run named operations, including file operations and settings | `:w`, `:e path`, `:goto B42`, `:width 20`, `:format currency`, `:help` |
| **Search** | Find values or formulas | `/text`, then `n` and `N` |

Required behaviour:

- The initial mode is Normal. Letters are commands, so entering cell content begins with a command that enters Insert, such as `i` or `Enter`.
- `Esc` in Insert commits the edit and returns to Normal. Cancelling an edit is an explicit, separate operation. Pressing `Esc` does not discard typed content.
- `Enter` and `Tab` in Insert commit the edit and move vertically or horizontally. Opposite directions use their shifted forms.
- Paste places the clipped rectangle with its top-left cell at the active cell. It does not use Vim's paste-after-position convention.
- `d` clears the contents of the selected cells. It does not delete rows or columns.
- Column widths and row heights are changed by commands. They are not changed by dragging.
- The status line shows the current mode, active address, relevant pending input, errors and command feedback. `?` opens a searchable key reference. `:` provides command completion.
- In Insert mode, key routing sends ordinary typing to the cell editor. Single-letter global shortcuts must not intercept text entry.
- The application does not expose pointer-only context menus. File operations, formatting and settings are reachable through commands.

The initial interaction set should remain compact. Exotic editor features such as registers, marks, macros, sentence motions and an embedded scripting language are not MVP requirements.

## 5. Workbook format

A `.grid` workbook is the durable, inspectable source of truth. A minimal example:

```text
hemo 1
sheet "Budget"

A1: text "Monthly budget"
A2: text "Rent"
B2: number 1200
B3: formula "=SUM(B2:B2)"
format B2 currency
format B3 currency
width A 24
```

The spelling of every declaration is defined by the format specification and parser. The following properties are fixed:

- **One declaration per line.** There are no multi-line records and no dependence on column alignment.
- **Explicit types.** Text, numbers, booleans and formulas are distinguishable without guessing. Formula source is stored as a quoted string and parsed by the formula engine.
- **Quoted payloads use one documented escaping rule.** Spaces, delimiters, quotes, backslashes and line breaks in text or formulas cannot change the structure of a declaration.
- **Cell declarations use A1 addresses.** Cells are sparse; blank cells are not written.
- **Style and layout declarations refer to cells, ranges or columns by address.** They are separate from cell input where possible.
- **Load is order-independent. Save is canonical.** A canonical save sorts declarations deterministically and emits one representation for equivalent documents.
- **Inputs are preserved.** A save/load cycle does not silently rewrite a formula or change a literal. Computed values, diagnostics and cached calculation state are not persisted.
- **The file carries an explicit schema version.** A loader that does not understand a newer version rejects it with a clear diagnostic.

### File coordination

- The file on disk is the shared source of truth between a running interface and other tools.
- A save records the document revision it was based on. If the file changed on disk, `:w` refuses to overwrite it. Reload and overwrite are explicit commands, consistent with Vim's `:e` and forced-write behaviour.
- CLI mutations are atomic read-modify-write operations with the same revision check.
- The open interface detects external file changes. It prompts for an explicit reload or write decision instead of silently discarding either side's work.
- Concurrent writers never rely on last-write-wins as the default.

### Interchange formats

- CSV import and export are data interchange for values. Formulas and formatting do not survive CSV.
- Text clipboard interchange uses tab-separated values. Internal copy/paste preserves formulas and translates relative references in the calculation engine.
- One-way deliverable export from `.grid` to `.xlsx` is supported through `:export-xlsx <path>` and `hemo export-xlsx <file> <out.xlsx>`. The native format remains `.grid`; the exported `.xlsx` contains all sheets with live formulas and cached values, supported styles and layout, and is never imported back. XLSX import is not supported; any future import must define its supported subset and be validated against real spreadsheet implementations. It is a separate milestone, not a serialization detail.

## 6. Agent interface

An agent can work with Hemogrid in two complementary ways.

### 6.1 Direct file work

An agent may read or edit a `.grid` file with ordinary file tools. This is suitable for creating a workbook, reviewing a diff or making a small precise change. The agent validates the result with `hemo check` or another headless command before relying on it.

### 6.2 Headless commands

The `hemo` executable provides non-interactive operations corresponding to the command surface. The required capability set is:

| Capability | Contract |
|---|---|
| Validate | Parse the workbook and formulas; report syntax, reference, dependency and circularity problems with file, cell and formula location. |
| Read | Return inputs, computed values, display strings and errors for a bounded range or workbook summary. |
| Inspect | Return one cell's formula, value, precedents and dependents. |
| Explain | Trace why a cell has its value, including evaluation dependencies and the origin of an error. |
| Mutate | Apply one or more semantic commands as an atomic transaction, with normal validation and revision checking. |
| Format | Rewrite a valid workbook in canonical form. |
| Interchange | Import and export the documented data formats. |

Interface rules:

- Headless output is structured and versioned. JSON output is the default contract for machine consumption; formatted human output is a presentation layer over the same data.
- Diagnostics include a stable code, a human-readable message and a precise location. They do not consist only of a rendered snippet.
- Success and failure are distinguishable by exit status. Data goes to standard output; diagnostics and logs go to standard error.
- No operation requires an interactive prompt when its arguments already determine the result. Destructive or conflicting writes require an explicit force option or command.
- Large workbooks are queried by bounded ranges. Agents are not expected to load an entire workbook into context to answer a local question.
- Agents use known conventions wherever possible: Excel-compatible formulas, A1 addresses and TSV clipboard data, plus Vim's established file commands. Hemogrid-specific grammar is kept small and documented.

### 6.3 Command and feature completion

When adding a capability:

1. Define the semantic operation in the engine.
2. Give it a named command with argument validation.
3. Add it to command help and completion.
4. Expose it through the headless executable where applicable.
5. Add focused engine tests, command tests and an end-to-end scripted interface test.
6. Add a keybinding only if the operation is frequent and the binding is clear.
7. Update this guide if the product contract changed.

## 7. Architecture

Hemogrid is one Blood application built in layers.

```text
Blood UI: modes, viewport, cells, status line, editor overlay
        │
        ▼
Command layer: parse, validate and dispatch named commands
        │
        ▼
Engine: workbook, formulas, dependencies, values, formatting, undo, file codec
        │
        ▼
Effect boundary: file system, environment, standard I/O where required
```

### Engine

- The engine is UI-free Blood code with no host capabilities. Parsing, editing, calculation, formatting and serialization are deterministic functions over explicit state.
- File-system, clock and standard-I/O access live behind Blood's effect declarations and providers. Tests use in-memory file systems and deterministic providers; they do not touch the user's real files.
- The workbook is sparse. Empty regions consume no per-cell storage.
- Cell inputs, computed values, display strings, errors and styles are separate data.
- Formula syntax trees, dependency records and undo entries are data. Stored closures are not part of the design.
- Styles and number formats are interned identifiers, not duplicated data on every cell.
- A transaction is a semantic change with enough recorded before/after state to undo and redo it. Multi-cell paste and compound edits produce one undo entry.

### Command layer

- A command definition supplies its name, argument grammar, validation, help and handler.
- The interface command line and the headless CLI both dispatch to this layer.
- Command execution returns a transaction result, structured diagnostics and enough state change for the UI to refresh.
- Commands are semantic. A `set` command replaces a cell input; it is not a replay of typed characters.

### Interface

- The UI owns transient presentation state: current mode, active cell, selection anchor, viewport origin, editor buffer and status feedback.
- The document, computed values and document-level undo state belong to the engine.
- The grid is a custom two-dimensional virtualized surface. Work done per frame depends on visible rows and columns, not the populated size of the sheet. One-dimensional list virtualization is insufficient on its own.
- Horizontal and vertical scrolling, headers, selection and an editor overlay are keyboard-controlled. The grid remains a single logical focus target with an active-cell model rather than a tab stop per cell.
- The visible grid can be represented as plain data for tests: viewport origin, size, visible cell inputs and display strings, selection, mode and status. Golden text views and scripted key sequences provide deterministic interface tests without a window.
- Headless interface tests drive the same state machine and commands as the real window.

## 8. Calculation model

### 8.1 Syntax and values

- Formulas start with `=`. The expression language uses Excel-compatible syntax for the supported subset: A1 references, rectangular ranges, absolute and relative markers, function calls, parentheses and ordinary arithmetic, comparison and text-concatenation operators.
- Values are empty, number, text, boolean or error. A number is an IEEE-754 double for Excel-compatible arithmetic. Formatting controls its display; it does not change the stored value.
- Dates that later become supported are stored as spreadsheet serial numbers with a date format, not as a distinct string type.
- Exact decimal arithmetic is not mixed silently with binary floating-point calculation. Any future exact-money mode is an explicit workbook calculation mode.
- Errors are values. Supported errors include division by zero, invalid value, invalid reference, unknown name, numeric overflow and unavailable value.
- A syntactically invalid formula is rejected as an input edit with a diagnostic. It does not become a silent cell value or erase a previously valid formula without an explicit command.

### 8.2 Dependencies and recalculation

- Direct references create cell dependency edges.
- Range references create range subscriptions. A formula over a large range does not materialise an edge for every cell in that range.
- Replacing a formula removes its old dependencies before registering new ones.
- An edit dirties affected formulas. Incremental recalculation evaluates the affected subgraph in dependency order and reads cached values outside it.
- Circular dependencies are detected and reported explicitly. Circular cells receive `#CIRC!` (a documented Hemogrid extension) and that error propagates to dependents.
- Incremental recalculation must produce exactly the same values as a full recalculation.
- Deep dependency chains and deeply nested formulas are processed with explicit limits and without relying on unbounded call-stack recursion.
- Volatile functions and dynamic dependency construction are outside the initial subset. Functions such as `RAND`, `NOW`, `INDIRECT` and `OFFSET` require an explicit volatility and dependency policy before they are added.

### 8.3 Formula subset

The MVP targets roughly twenty-five functions chosen from these families:

- Aggregation: `SUM`, `AVERAGE`, `MIN`, `MAX`, `COUNT`, `COUNTA`, conditional aggregation.
- Logic: `IF`, `IFERROR`, `AND`, `OR`, `NOT`.
- Arithmetic: `ABS`, `ROUND`, `INT`, `MOD`.
- Text: `LEN`, `LEFT`, `RIGHT`, `MID`, `TRIM`, `CONCAT`, `UPPER`, `LOWER`.
- Lookup: exact-match `VLOOKUP`.

The supported list is explicit. Each function has documented argument coercion, blank handling, range behaviour and error propagation, with tests drawn from a conformance corpus. Unsupported functions produce a clear error; they are not approximated silently.

Reference translation for copy and paste belongs to the engine. Relative references move with the copied formula; absolute markers keep the referenced row or column fixed. The UI never rewrites formula text.

### 8.4 Correctness properties

At minimum, automated tests establish:

- Incremental recalculation equals full recalculation after any edit sequence.
- Undo and redo restore the exact prior document state, including formulas and formatting.
- A canonical save followed by load preserves inputs and evaluated results.
- Copy/paste translation preserves references relative to the copied origin.
- Invalid references, dependency cycles, malformed files and parser limits produce controlled diagnostics, never crashes or silent data loss.
- Viewport and grid operations depend only on the visible window, not the total sheet size.

Property-based tests, seeded generation and bounded model checking are preferred where they provide stronger coverage than hand-written examples.

## 9. MVP scope

### Included

- One local workbook with multiple sheets, an active sheet index and cross-sheet formula references (`Sheet2!A1`, `'Q1 Budget'!B2:B10`).
- A sparse grid with keyboard-controlled, two-dimensional virtualization.
- Text, number, boolean and formula cells.
- The documented Excel-compatible formula subset, incremental recalculation, errors and circular-reference reporting.
- Normal, Insert, Visual, Command and Search modes.
- Cell and range navigation, editing, range selection, copy/paste, formula reference translation and undo/redo.
- Basic formatting: number formats, bold, fill and alignment.
- Column width and row height through commands.
- Row and column insertion and deletion with reference rewriting (`:row-insert`, `:row-delete`, `:col-insert`, `:col-delete`).
- Native `.grid` open/save with canonical formatting, atomic writes and external-change detection.
- CSV import/export and TSV clipboard interchange.
- One-way `.grid -> .xlsx` deliverable export (`:export-xlsx`, `hemo export-xlsx`) preserving all sheets, formulas with cached values, styles and layout.
- Headless validation, reading, inspection, explanation, mutation and formatting.
- Keyboard and assistive-technology access to the active cell and document state.
- Scripted, windowless interface tests and deterministic viewport snapshots.

### Deferred

- Mouse or pointer interaction.
- Merged cells, tables, named ranges and dynamic arrays.
- Cut with reference updates and autofill.
- Charts, pivots, images, comments and conditional formatting.
- Fonts, borders and rich text beyond the MVP formatting set.
- Iterative calculation, macros, scripting, VBA and external function execution.
- Array formulas and complete Excel coercion and locale parity.
- XLSX import or round-trip interchange (only one-way deliverable export is supported).
- Cloud sync, collaboration, mobile, browser and localization.

The initial platform target is Windows. Other platforms are enabled only after the editor, grid, clipboard and file workflows are proven there.

## 10. Guidance for contributors and coding agents

- Read this guide before proposing changes to behaviour, commands, modes or the file format.
- Inspect the code and tests to determine current capabilities. The guide describes the product contract, not implementation status.
- Keep the engine independent of the UI and of host effects. Add an edit to the engine and command layer before wiring a keystroke.
- Do not add mouse-only features, hidden shortcuts, UI-only calculations or a second formula evaluator.
- Do not add a new syntax, file declaration or command when an existing concept can carry the requirement. Give every new concept one canonical name.
- Preserve plain-text diffs. Do not add opaque identifiers, binary blobs or cached calculated values to the native format.
- Prefer deterministic outputs and providers. Time, randomness, environment and file-system behaviour enter through explicit effects.
- Respect Blood's ownership and effect rules rather than working around them. Do not add unsafe code or an undeclared dependency in the UI or engine.
- Treat every command as both a human operation and an agent API. Test it through both the interface state machine and the headless surface.
- Update this guide and the command help in the same change whenever the product contract changes.

## 11. One-sentence contract

Hemogrid is a keyboard-only, local-first Blood spreadsheet whose formulas, commands, plain-text workbooks and native interface are equally usable by a person at a keyboard and by an agent through files and a CLI.
