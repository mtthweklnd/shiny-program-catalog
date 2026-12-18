# Actuarial Program Catalog — Prototype Specification

**Status:** Draft v1.0 (Aligned in Design Discovery)  
**Target Stack:** R 4.6.1 · Shiny (`1.14.0`) · `bslib` (`0.12.0`, Bootstrap 5) · `sass` (`0.4.10`) · SQLite (`DBI` + `RSQLite`)  
**Workspace:** `shiny-program-catalog/`  

---

## 1. Overview & Goals

The **Actuarial Program Catalog** is a bare-bones, clean Shiny application prototype enabling actuaries to manage, monitor, and update insurance programs that feed automated downstream systems.

### Core Objectives
1. **Current & Historical Status Updates:** Maintain a dated actuarial narrative update log per program, surfacing the newest update as current while preserving historical context.
2. **Separated Program Knowledge:** Keep ongoing program notes (Markdown) separate from dated status updates.
3. **Filtering, Search & Sorting:** Search, filter, and sort programs by flags, categories, and program details.
4. **List Management:** Provide a dedicated tab to manage Flags, Categories, Profit Centers, and Assigned Actuaries without breaking existing program links.
5. **Clean Corporate Presentation:** Use native `bslib` (Bootstrap 5) components with restrained custom SCSS refinements and zero additional R package installs.

### Non-Goals (Explicitly Deferred)
- Downstream export buttons (CSV/JSON) and downstream SQL views (normalized SQLite tables only for this prototype).
- Enterprise authentication, SSO, or role-based access control (replaced by a lightweight "Acting as" actuary selector for attribution).
- Permanent deletion of programs (programs are marked `Inactive` instead so historical runs and records stay intact).
- Automatic audit-log entries on attribute/flag edits (status update history is an explicit actuarial narrative log with optional health transitions).
- Dark mode toggle (crisp corporate light theme only).

---

## 2. Runtime Environment & Dependencies

The prototype must run strictly on packages already verified in the local **R 4.6.1** library (`C:\Program Files\R\R-4.6.1\bin\x64\Rscript.exe`) with **zero external package installations**:

| Package | Role |
|---|---|
| `shiny` (`1.14.0`) | Core reactive application & modular server architecture |
| `bslib` (`0.12.0`) | Bootstrap 5 layouts (`page_navbar`, `layout_sidebar`, `card`, `navset_underline`), `bs_theme()` |
| `sass` (`0.4.10`) | Compiling `www/custom.scss` via `bslib::bs_add_rules(sass::sass_file(...))` |
| `htmltools` (`0.5.9`) | Native Bootstrap 5 table, semantic badges/chips, offcanvas drawer markup |
| `fontawesome` | Lightweight crisp UI icons (replaces `bsicons`) |
| `commonmark` | Safe Markdown-to-HTML rendering for persistent Knowledge Notes |
| `DBI` (`1.3.0`) + `RSQLite` (`3.53.3`) | Normalized local SQLite persistence and parameterized queries |
| `dplyr`, `tibble`, `purrr`, `stringr`, `tidyr`, `glue`, `lubridate` | Data wrangling, date formatting, and string helpers |

**Explicitly Excluded (Not Installed):** `DT`, `reactable`, `bsicons`, `shinyWidgets`, `shinymanager`, `gt`, `pool`, `shinyjs`, `duckdb`.

---

## 3. Data Model & SQLite Persistence

### 3.1 Database Configuration
- **File Path:** `data/programs.sqlite` (created automatically on first launch if absent; gitignored).
- **Pragmas applied on every connection:**
  - `PRAGMA foreign_keys = ON;`
  - `PRAGMA journal_mode = WAL;`
  - `PRAGMA busy_timeout = 5000;`
- **Query Safety:** All reads and writes must use parameterized `DBI::dbGetQuery()` / `DBI::dbExecute()` calls. Multi-table mutations (e.g., creating a program with flags, posting a status update that also changes Program Health) must execute inside `DBI::dbWithTransaction()`.
- **Enterprise Readiness:** All persistence logic is encapsulated in `R/db.R` so SQLite can later be swapped for an enterprise RDBMS with minimal changes outside the data access layer.

### 3.2 Entity-Relationship Diagram

```mermaid
erDiagram
    profit_centers ||--o{ programs : "assigned_to"
    actuaries ||--o{ programs : "manages"
    categories ||--o{ programs : "classifies"
    programs ||--o{ program_flags : "tagged_with"
    flags ||--o{ program_flags : "applied_to"
    programs ||--o{ status_updates : "has_history"
    actuaries ||--o{ status_updates : "authors"
    programs ||--|| program_knowledge : "has_notes"
    actuaries ||--o{ program_knowledge : "last_edited_by"

    programs {
        TEXT program_id PK "Auto-generated immutable UID"
        TEXT name
        INTEGER profit_center_id FK
        INTEGER managing_actuary_id FK
        INTEGER category_id FK
        TEXT status "Active | Inactive"
        TEXT program_health "High | Medium | Low"
        TEXT created_at
        TEXT updated_at
    }

    program_knowledge {
        TEXT program_id PK,FK
        TEXT content_md
        TEXT updated_at
        INTEGER updated_by_id FK
    }

    status_updates {
        INTEGER id PK
        TEXT program_id FK
        INTEGER author_id FK
        TEXT body
        TEXT health_before "Nullable"
        TEXT health_after "Nullable"
        TEXT created_at
        TEXT edited_at "Nullable"
    }

    flags {
        INTEGER id PK
        TEXT name UK
        TEXT tone "Semantic badge color key"
        INTEGER is_archived
        INTEGER sort_order
    }

    categories {
        INTEGER id PK
        TEXT name UK
        INTEGER is_archived
        INTEGER sort_order
    }

    profit_centers {
        INTEGER id PK
        TEXT name UK
        INTEGER is_archived
        INTEGER sort_order
    }

    actuaries {
        INTEGER id PK
        TEXT name UK
        INTEGER is_archived
        INTEGER sort_order
    }

    program_flags {
        TEXT program_id PK,FK
        INTEGER flag_id PK,FK
    }
```

### 3.3 SQLite Schema (DDL)

```sql
-- Controlled Reference Lists
CREATE TABLE IF NOT EXISTS profit_centers (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  name        TEXT NOT NULL COLLATE NOCASE UNIQUE,
  is_archived INTEGER NOT NULL DEFAULT 0 CHECK (is_archived IN (0, 1)),
  sort_order  INTEGER NOT NULL DEFAULT 0,
  created_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
  updated_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
);

CREATE TABLE IF NOT EXISTS actuaries (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  name        TEXT NOT NULL COLLATE NOCASE UNIQUE,
  is_archived INTEGER NOT NULL DEFAULT 0 CHECK (is_archived IN (0, 1)),
  sort_order  INTEGER NOT NULL DEFAULT 0,
  created_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
  updated_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
);

CREATE TABLE IF NOT EXISTS categories (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  name        TEXT NOT NULL COLLATE NOCASE UNIQUE,
  is_archived INTEGER NOT NULL DEFAULT 0 CHECK (is_archived IN (0, 1)),
  sort_order  INTEGER NOT NULL DEFAULT 0,
  created_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
  updated_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
);

CREATE TABLE IF NOT EXISTS flags (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  name        TEXT NOT NULL COLLATE NOCASE UNIQUE,
  tone        TEXT NOT NULL DEFAULT 'slate'
              CHECK (tone IN ('slate', 'navy', 'teal', 'amber', 'rose', 'indigo', 'sage')),
  is_archived INTEGER NOT NULL DEFAULT 0 CHECK (is_archived IN (0, 1)),
  sort_order  INTEGER NOT NULL DEFAULT 0,
  created_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
  updated_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
);

-- Core Program Table
-- ProgramId is an auto-generated, immutable SQLite UUID v4.
CREATE TABLE IF NOT EXISTS programs (
  program_id          TEXT PRIMARY KEY DEFAULT (
    lower(
      hex(randomblob(4)) || '-' ||
      hex(randomblob(2)) || '-4' ||
      substr(hex(randomblob(2)), 2) || '-' ||
      substr('89ab', abs(random()) % 4 + 1, 1) ||
      substr(hex(randomblob(2)), 2) || '-' ||
      hex(randomblob(6))
    )
  ),
  name                TEXT NOT NULL,
  profit_center_id    INTEGER NOT NULL REFERENCES profit_centers(id) ON DELETE RESTRICT,
  managing_actuary_id INTEGER NOT NULL REFERENCES actuaries(id) ON DELETE RESTRICT,
  category_id         INTEGER NOT NULL REFERENCES categories(id) ON DELETE RESTRICT,
  status              TEXT NOT NULL DEFAULT 'Active' CHECK (status IN ('Active', 'Inactive')),
  program_health      TEXT NOT NULL DEFAULT 'High' CHECK (program_health IN ('High', 'Medium', 'Low')),
  created_at          TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
  updated_at          TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
);

-- Enforce ProgramId immutability at the database level
CREATE TRIGGER IF NOT EXISTS trg_programs_immutable_id
BEFORE UPDATE OF program_id ON programs
WHEN NEW.program_id != OLD.program_id
BEGIN
  SELECT RAISE(ABORT, 'program_id is immutable and cannot be modified');
END;

-- Program <-> Flag Many-to-Many Junction
CREATE TABLE IF NOT EXISTS program_flags (
  program_id TEXT NOT NULL REFERENCES programs(program_id) ON DELETE RESTRICT,
  flag_id    INTEGER NOT NULL REFERENCES flags(id) ON DELETE RESTRICT,
  PRIMARY KEY (program_id, flag_id)
);

-- Dated Actuarial Status Update History (Append-Only; newest = current)
CREATE TABLE IF NOT EXISTS status_updates (
  id            INTEGER PRIMARY KEY AUTOINCREMENT,
  program_id    TEXT NOT NULL REFERENCES programs(program_id) ON DELETE RESTRICT,
  author_id     INTEGER NOT NULL REFERENCES actuaries(id) ON DELETE RESTRICT,
  body          TEXT NOT NULL,
  health_before TEXT CHECK (health_before IS NULL OR health_before IN ('High', 'Medium', 'Low')),
  health_after  TEXT CHECK (health_after IS NULL OR health_after IN ('High', 'Medium', 'Low')),
  created_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
  edited_at     TEXT
);

CREATE INDEX IF NOT EXISTS idx_status_updates_program_latest
  ON status_updates (program_id, created_at DESC, id DESC);

-- Persistent Targeted Program Knowledge (1:1 Markdown Wiki per Program)
CREATE TABLE IF NOT EXISTS program_knowledge (
  program_id    TEXT PRIMARY KEY REFERENCES programs(program_id) ON DELETE RESTRICT,
  content_md    TEXT NOT NULL DEFAULT '',
  updated_at    TEXT,
  updated_by_id INTEGER REFERENCES actuaries(id) ON DELETE RESTRICT
);
```

### 3.4 Field Semantics & Cardinality Rules

| Field | Cardinality | Source | Mutable? | Visibility & Query Rules |
|---|---|---|---|---|
| `ProgramId` | Single (PK) | Auto-generated SQLite UID | **Immutable** (DB trigger + read-only UI) | Shown in Program Detail Drawer only; **excluded** from main table columns, table sorting, and free-text search |
| `Program Name` | Single | Free text (required) | Yes (explicit Save) | Main table column (sortable), searchable |
| `Profit Center` | Single-select | `profit_centers` (Manage Lists) | Yes (explicit Save) | Main table column (sortable), filterable |
| `Managing Actuary` | Single-select | `actuaries` (Manage Lists) | Yes (explicit Save) | Main table column (sortable), filterable |
| `Category` | Single-select | `categories` (Manage Lists) | Yes (explicit Save) | Main table column (sortable), filterable |
| `Status` | Single-select | Fixed: `Active`, `Inactive` | Yes (soft-deactivate only) | Filterable (default `Active`); subtle badge on Inactive rows |
| `Program Health` | Single-select | Fixed: `High` (Green), `Medium` (Yellow/Amber), `Low` (Red) | Yes (via Attributes tab OR optional selection when posting a Status Update) | Main table pill (sortable by severity), filterable |
| `Flags` | Multi-select | `flags` (Manage Lists, with badge tone) | Yes (explicit Save) | Main table chips, filterable with `Any / All` toggle |
| `Status Updates` | 1-to-many chronological log | `status_updates` | Append-only (typo edit allowed on latest entry only) | Newest entry shown as current in table & drawer; latest body is searchable |
| `Knowledge Notes` | 1-to-1 Markdown doc | `program_knowledge` | Editable with explicit Save | Separate tab in drawer; searchable |

---

## 4. Application Layout & User Interface

### 4.1 Top-Level Navigation (`bslib::page_navbar`)
- **Brand / Title:** `Program Catalog` (with subtle actuarial icon).
- **Navigation Tabs:**
  1. `Programs` — primary monitoring, search/filter, and program detail workspace.
  2. `Manage Lists` — controlled vocabulary administration.
- **Right-Aligned Navbar Utility (`bslib::nav_spacer()` + `bslib::nav_item()`):**
  - Compact **"Acting as"** dropdown populated with active `actuaries`.
  - Used to attribute new status updates, latest-update typo edits, and knowledge note edits.
  - Defaults to the first active actuary on session start; persists across tab switches.

---

### 4.2 `Programs` Tab

Structured with `bslib::layout_sidebar()` (collapsible left filter sidebar + scrollable main workspace).

#### A. Filter Sidebar (`bslib::sidebar`)
1. **Search Input:** Free-text case-insensitive substring search across:
   - `Program Name`
   - Latest status update narrative text
   - Persistent `Knowledge Notes` text
   - *(Explicitly excludes `ProgramId`.)*
2. **Status Filter:** `Active` (default), `Inactive`, `All`.
3. **Profit Center Filter:** Multi-select (`selectizeInput`, placeholder `All profit centers`).
4. **Managing Actuary Filter:** Multi-select (`selectizeInput`, placeholder `All actuaries`).
5. **Category Filter:** Multi-select (`selectizeInput`, placeholder `All categories`).
6. **Program Health Filter:** Multi-select or checkbox pills (`High`, `Medium`, `Low`).
7. **Flags Filter:**
   - Multi-select (`selectizeInput`) of flags.
   - Paired inline **`Any` / `All`** match toggle (`radioButtons` / segmented toggle):
     - `Any` (default): program has at least one selected flag (`OR`).
     - `All`: program has every selected flag (`AND`).
8. **Reset Filters Button:** Clears search, all attribute/flag filters, KPI quick-filter, resets Flag mode to `Any`, and restores `Status = Active`.

#### B. Clickable 4-Metric Summary Bar
Compact horizontal strip (`bslib::layout_column_wrap(width = 1/4, fill = FALSE)`) above the table. Counts are anchored to the **Active** portfolio so users can pivot smoothly between presets:

| Metric Card | Definition | Click Quick-Filter Action |
|---|---|---|
| **Active Programs** | Total programs with `status == 'Active'` | Sets `Status = Active`, clears KPI quick-filter |
| **Low Health** | Active programs with `program_health == 'Low'` | Toggles quick-filter: `Status = Active` + `Health = Low` |
| **Flagged** | Active programs with ≥ 1 assigned flag | Toggles quick-filter: `Status = Active` + `flag_count >= 1` |
| **Stale > 30d** | Active programs whose latest status update is > 30 days old (or has no updates) | Toggles quick-filter: `Status = Active` + stale condition |

- Clicking the currently active KPI card toggles the quick-filter off.
- Active KPI card displays a crisp navy border/ring indicator.

#### C. Table Toolbar & Native Bootstrap 5 Program Table
- **Toolbar:** Left shows live count (`Showing X of Y programs`) plus an active quick-filter dismiss pill if a KPI quick-filter is engaged; right shows primary **`+ New Program`** button.
- **Table Engine:** Native Bootstrap 5 `<table>` constructed with `htmltools`, styled via `www/custom.scss`, with lightweight JS (`www/app.js`) sending sort and row-click events via `Shiny.setInputValue`.
- **Columns (all sortable except `Flags` sorted by count; `ProgramId` excluded):**
  1. **Program Name** — primary bold text; appends a muted `Inactive` tag when `status == 'Inactive'`.
  2. **Profit Center** — text.
  3. **Managing Actuary** — text.
  4. **Category** — subtle neutral tag/text.
  5. **Health** — muted semantic pill (`High` = Green, `Medium` = Amber, `Low` = Red); sorts by severity rank (`Low` → `Medium` → `High`).
  6. **Flags** — inline muted semantic chips colored by each flag's configured `tone` (displays up to 3 chips inline + `+N` overflow badge if more).
  7. **Latest Update** — single-line clamped snippet of the newest status update body + formatted date (`YYYY-MM-DD` / relative age in tabular numerals, amber indicator if > 30d stale, muted `No updates yet` if none). Sorts by latest update timestamp.
- **Row Interaction:** Clicking any row highlights it and opens the **Slide-Over Program Detail Drawer** for that `program_id`.
- **Empty State:** Friendly centered message when filters match 0 programs, with a one-click **Reset Filters** link.

#### D. `+ New Program` Modal (`shiny::modalDialog`)
- Fields:
  - `Program Name` (required)
  - `Profit Center` (active options only, required)
  - `Managing Actuary` (active options only, required)
  - `Category` (active options only, required)
  - `Status` (`Active` default, or `Inactive`)
  - `Program Health` (`High` default, `Medium`, `Low`)
  - `Flags` (multi-select, active options only, optional)
  - `Initial Status Update` (optional textarea; if non-empty, inserts the first `status_updates` row attributed to the current "Acting as" actuary)
- Explicit **Create Program** and **Cancel** buttons.
- On submit: SQLite auto-generates the immutable `program_id`, creates an empty `program_knowledge` row, saves flags and optional initial update in a single transaction, closes modal, shows a confirmation notification, and opens the newly created program in the drawer.

---

### 4.3 Slide-Over Program Detail Drawer (Bootstrap 5 Offcanvas)

Right-aligned Bootstrap 5 offcanvas drawer (`width: min(55vw, 820px)` on desktop; `100vw` on `< 992px`).

#### Drawer Header (Always Visible Across Inner Tabs)
- **Program Name** (heading)
- **Status Badge** (`Active` / `Inactive`) + **Health Pill** (`High` / `Medium` / `Low`)
- **Immutable `ProgramId` UID:** Rendered in compact monospace muted metadata (`ID: <uuid>`) with a subtle click-to-copy icon button. Clearly read-only.
- **Close (`×`)** button.

#### Inner Tabs (`bslib::navset_underline` / Bootstrap underline tabs)

##### Tab 1: `Status & Updates`
1. **Current Status Card** (highlighted top callout):
   - Displays the newest `status_updates` record: formatted date/time, author name, optional health change pill (e.g., `Medium → Low`), full narrative text, and `(edited <date>)` tag if modified.
   - Includes a subtle **`Edit latest`** button (typo fix allowance). Clicking switches the current card into an inline edit textarea with explicit **Save Edit** and **Cancel** buttons. Server enforces that only the exact latest `status_updates.id` for the program can be edited, preserving `created_at` and setting `edited_at`.
   - If the program has no updates yet, shows a clean empty callout prompting the user to post the first update.
2. **Post New Update Form:**
   - Narrative textarea (required, whitespace-trimmed).
   - Optional **`Program Health`** selector defaulting to `Keep current (<Current Health>)`, allowing the actuary to optionally transition health (`High` / `Medium` / `Low`) alongside the update.
   - Displays subtle attribution caption: `Posting as <Acting as Actuary>`.
   - Explicit **`Post Update`** button.
   - Transaction behavior: inserts into `status_updates` (recording `health_before` and `health_after` if health changed) and updates `programs.program_health` + `programs.updated_at` atomically.
3. **Update History Timeline:**
   - Reverse-chronological vertical timeline of all prior status updates (excluding the newest entry already spotlighted above, or clearly delineated below a "Previous Updates" divider).
   - Strictly read-only (append-only). Displays date/time, author, health transition badge (if any), and narrative text.

##### Tab 2: `Knowledge Notes`
- Visually and structurally separate from dated status updates.
- **Header Bar:** Displays `Last updated <YYYY-MM-DD HH:MM> by <Author>` (or `No knowledge notes recorded yet`) on the left, and an **`Edit Notes`** button on the right.
- **View Mode (default):** Renders `content_md` to safe HTML via `commonmark::markdown_html(text, extensions = TRUE)` (with `unsafe = FALSE`, preventing raw HTML/script execution) inside a clean typographic prose container.
- **Edit Mode:** Replaces preview with a full-width Markdown `<textarea>` (with subtle syntax hint: `Supports Markdown: headings, lists, **bold**, links`), attribution caption (`Saving as <Acting as Actuary>`), and explicit **`Save Notes`** / **`Cancel`** buttons.

##### Tab 3: `Program Attributes`
- **Read-Only Program ID:** Program ID shown in a locked field with helper text (`Assigned automatically when created; cannot be edited`).
- **Editable Controlled Fields:**
  - `Program Name` (text input, required)
  - `Profit Center` (single-select)
  - `Managing Actuary` (single-select)
  - `Category` (single-select)
  - `Status` (`Active` / `Inactive` — inline note explaining that `Inactive` programs are hidden from active views while keeping history)
  - `Program Health` (`High` / `Medium` / `Low`)
  - `Flags` (multi-select)
- **Archived Reference Preservation:** If a program currently references an archived Profit Center, Actuary, Category, or Flag, that value remains present in that program's dropdown labeled `<Name> (Archived)` so saving unrelated changes never silently drops existing assignments.
- **Actions:** Explicit **`Save Changes`** and **`Reset`** buttons (no silent auto-save).

---

### 4.4 `Manage Lists` Tab

Central administrative workspace for controlled lists. Uses clean sub-navigation (`Flags`, `Categories`, `Profit Centers`, `Managing Actuaries`).

#### Behavior Across All 4 Lists
- **Add New Item:** Inline header form with Name input (plus **Label Color** dropdown for `Flags` and `Categories` with a live preview) and explicit **`Add`** button. Enforces non-empty, case-insensitive uniqueness (`COLLATE NOCASE`).
- **List Table Columns:**
  - `Name` (for `Flags`, displays live styled pill preview)
  - `Status` (`Active` or muted `Archived` badge)
  - `Programs` (live count of programs referencing this item; for `Managing Actuaries`, also tracks historical authorship count in status updates / knowledge notes)
  - `Actions`:
    - **Edit / Rename:** Opens inline editor or compact modal to update `name` (and `tone` for Flags) with explicit **Save**. Renaming or recoloring an item updates it automatically across all existing programs and history.
    - **Archive / Restore:**
      - *Archive* sets `is_archived = 1`. Archived items remain intact on existing programs and historical records, remain filterable if referenced, and are hidden from dropdowns when creating or editing programs (and from the navbar "Acting as" switcher if an Actuary).
      - *Restore* sets `is_archived = 0`.
    - **Delete (Hard-Delete Guardrail):**
      - Enabled **only when total references == 0** (0 programs reference it; and for Actuaries, 0 `status_updates` or `program_knowledge` authorship records).
      - Disabled with a descriptive tooltip (`In use — archive instead`) whenever references > 0.
      - Clicking Delete asks for explicit confirmation before executing `DELETE`.
- **Filter Toggle:** `Show archived` toggle (default ON so admins can inspect and restore archived items).

---

## 5. Visual Design & SCSS Refinements

Built on `bslib::bs_theme(version = 5, preset = "shiny", ...)` combined with `bslib::bs_add_rules(sass::sass_file("www/custom.scss"))`.

### 5.1 Color System (Crisp Corporate Light Theme)

| Token | Hex | Usage |
|---|---|---|
| Canvas Background | `#F8FAFC` | Main app background (`bg`) |
| Surface / Card | `#FFFFFF` | Cards, table container, offcanvas drawer |
| Subtle Surface | `#F1F5F9` | Sidebar tint, table header fill, hover states |
| Border / Hairline | `#E2E8F0` | Card borders, table row dividers, section rules |
| Primary Ink | `#0F172A` | Headings, program names, key figures |
| Secondary Ink | `#475569` | Body copy, table cells |
| Muted Ink | `#64748B` | Labels, timestamps, `ProgramId` metadata |
| Brand Accent (Deep Navy) | `#1E3A5F` | Primary buttons, active nav/KPI rings, links |
| Brand Accent Hover | `#152943` | Primary button hover state |

### 5.2 Semantic Health Pills (`Program Health`)

| Level | Background | Text | Border |
|---|---|---|---|
| **High** (Green) | `#ECFDF5` | `#065F46` | `#A7F3D0` |
| **Medium** (Yellow/Amber) | `#FFFBEB` | `#92400E` | `#FDE68A` |
| **Low** (Red) | `#FEF2F2` | `#991B1B` | `#FECACA` |

### 5.3 Controlled Flag Badge Tones
Flags select from 7 curated muted corporate tones (`slate`, `navy`, `teal`, `amber`, `rose`, `indigo`, `sage`), each pairing a soft tint background, readable dark foreground (≥ 4.5:1 WCAG AA contrast), and subtle 1px border.

### 5.4 Typography & Layout Details
- **Font Stack:** System sans (`-apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif`) for instant zero-latency rendering without external font CDNs; monospace stack (`ui-monospace, SFMono-Regular, Menlo, Consolas, monospace`) for `ProgramId`.
- **Tabular Figures:** `font-variant-numeric: tabular-nums;` applied to KPI counts, usage counts, and all update dates.
- **Custom SCSS Components (`www/custom.scss`):**
  - `.program-table` with sticky header, comfortable row height, subtle row hover, active-selected row left navy bar, and sortable header chevrons.
  - `.kpi-card` interactive clickable summary cards with hover lift and `.is-active` navy outline.
  - `.program-offcanvas` custom width (`min(55vw, 820px)` desktop, `100vw` mobile) and pinned header with internal scrolling body.
  - `.status-timeline` clean vertical rail + timestamped cards for historical status updates.
  - `.knowledge-prose` refined typography for rendered Markdown headings, lists, tables, and code spans.

---

## 6. Code Organization & Architecture

```text
shiny-program-catalog/
├── SPEC.md                 # This specification document
├── app.R                   # Top-level UI (page_navbar), theme, shared triggers, module wiring
├── R/
│   ├── db.R                # SQLite schema init, triggers, parameterized CRUD & query functions
│   ├── seed.R              # Idempotent realistic actuarial seed dataset (run once if DB empty)
│   ├── ui_helpers.R        # htmltools builders: pills, chips, dates, empty states, Markdown render
│   ├── mod_programs.R      # Programs tab: sidebar filters, clickable KPIs, table, New Program modal
│   ├── mod_program_drawer.R# Right offcanvas drawer: Status & Updates, Knowledge Notes, Attributes
│   └── mod_manage_lists.R  # Manage Lists tab: CRUD, archive/restore, guarded delete
├── www/
│   ├── custom.scss         # Corporate light theme overrides & component SCSS
│   └── app.js              # Offcanvas show/hide handlers, table sort/row-click bridge, UID copy
├── data/                   # Runtime directory (gitignored)
│   └── programs.sqlite     # Auto-created and seeded on first run
└── .gitignore
```

### Reactive Invalidation Pattern
To keep all modules tightly synchronized without tight coupling:
- `app.R` maintains lightweight reactive version counters (`rv_programs_ver <- reactiveVal(0L)`, `rv_lists_ver <- reactiveVal(0L)`) and a selected program reactive (`rv_selected_program_id <- reactiveVal(NULL)`), plus the navbar's `acting_actuary_id` reactive.
- Any mutation to programs, flags, status updates, or knowledge notes increments `rv_programs_ver`.
- Any mutation in `Manage Lists` increments `rv_lists_ver` (and `rv_programs_ver` so renamed labels/colors refresh in the main table and open drawer immediately).
- Dropdown updates preserve the user's current filter selections wherever still valid.

---

## 7. Seed Data Specification (`R/seed.R`)

On first run (when `programs` table is empty), seed realistic actuarial insurance program data to exercise every UI state immediately:
- **Profit Centers (4):** `Commercial Property`, `Casualty & Specialty`, `Public Sector`, `Excess & Surplus`
- **Managing Actuaries (5):** Realistic full names (e.g., `Sarah Chen`, `David Morales`, `Priya Nair`, `Thomas Lindholm`, `Elena Kowalski`)
- **Categories (5):** `CAT`, `Niche`, `Public Entity`, `Specialty Casualty`, `Workers Comp`
- **Flags (5):**
  - `Carrier Update` (`navy`)
  - `Adverse Development` (`rose`)
  - `Pending Rate Change` (`amber`)
  - `New Program` (`teal`)
  - `Rate Change Filed` (`indigo`)
- **Programs (12–15 total):**
  - Mix of `Active` (~11–12) and `Inactive` (~2–3) programs.
  - Mix of `High`, `Medium`, and `Low` Program Health.
  - Multi-flag combinations (including programs with 0 flags, 1 flag, and 3+ flags) to exercise `Any / All` filtering.
  - Multi-entry `status_updates` histories (2–5 entries per program) including health transitions, at least 2–3 active programs with latest updates > 30 days old (to populate the **Stale > 30d** KPI), and 1 program with no updates yet.
  - Rich Markdown `program_knowledge` notes on several programs (e.g., downstream feed timing, treaty quirks, key underwriting contacts) to verify Markdown rendering and search matching.

---

## 8. Acceptance Criteria

The prototype is complete when all of the following are verified end-to-end:

1. **Zero-Install Startup:** Launching `shiny::runApp()` with the existing R 4.6.1 environment initializes `data/programs.sqlite`, seeds realistic data, compiles `www/custom.scss`, and renders without R errors or browser console errors.
2. **ProgramId Guardrails:** Every program has an auto-generated SQLite UID visible in the Program Detail Drawer, immutable in both UI and DB, and excluded from main table columns, table sorting, and free-text search.
3. **Search, Filter & Sort:**
   - Free-text search matches `Program Name`, latest status update text, and `Knowledge Notes`, and does **not** match `ProgramId`.
   - Status defaults to `Active`; all dropdown filters and `Flags` (`Any` vs `All`) filter accurately; **Reset Filters** restores defaults.
   - Clicking any of the 4 KPI summary cards filters the table and highlights the active card; clicking again clears it.
   - All sortable columns toggle ascending/descending cleanly.
4. **Program Lifecycle:**
   - Creating a program via `+ New Program` persists to SQLite with an auto-generated UID and explicit Save.
   - Editing attributes and toggling `Active` / `Inactive` requires explicit Save; programs cannot be hard-deleted.
5. **Status Update History Semantics:**
   - Posting an update appends a dated entry attributed to the navbar "Acting as" actuary and immediately updates the current status preview in both drawer and table.
   - Optionally changing `Program Health` while posting atomically updates `programs.program_health` and records the transition on the update entry.
   - Only the newest entry offers an **Edit latest** typo-fix action; older entries are strictly read-only.
6. **Separated Knowledge Notes:**
   - Markdown notes render safely (HTML/script tags escaped), live on their own tab, save explicitly with timestamp and "Acting as" author attribution, and never mix into the status update timeline.
7. **Manage Lists Safety:**
   - Adding, renaming/recoloring, archiving, and restoring work across Flags, Categories, Profit Centers, and Managing Actuaries.
   - Renaming a list item updates it immediately across all linked programs.
   - Archiving hides the item from new dropdowns while keeping it on existing programs.
   - Permanent deletion is allowed **only** when an item is unused (usage count is 0) and blocked otherwise.
