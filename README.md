# Actuarial Program Catalog

An R Shiny application prototype for actuaries to monitor, update, and govern insurance programs that feed automated downstream systems.

> **Status:** Local Prototype (v1.0) — saves data to a local SQLite database and uses a simulated `"Acting as"` user switcher. Target production stack is **Posit Connect** + **Azure SQL Database**; see [Production Readiness](#production-readiness-what-to-swap--consider) before deploying.

---

## Overview

Actuarial teams need a single source of truth for active insurance programs—combining standardized program details, dated status updates, and ongoing program knowledge—without breaking downstream system links.

### Key Capabilities

- **Program Monitoring (`Programs` tab):** Collapsible filter sidebar (search across program name, profit center code, latest update, and knowledge notes; filter by Status, Profit Center, Assigned Actuary, Category, Health, and Flags with `Any`/`All` matching), clickable 4-metric KPI bar (`Active Programs`, `Low Health`, `Flagged`, `Stale > 30d`), and a sortable table.
- **Slide-Over Program Detail Panel:** Clicking any row opens a 3-tab side panel showing the locked Program ID:
  - **Status & Updates:** Highlights the current update, allows typo edits on the newest entry only, lets users update `Program Health` in the same step when posting a new update, and keeps a read-only reverse-chronological history.
  - **Knowledge Notes:** Ongoing program notes formatted with Markdown, kept separate from dated status updates.
  - **Program Attributes:** Edit program details with explicit Save/Reset buttons, mark programs `Inactive` (hidden from active views while keeping history), and retain archived list selections on existing programs.
- **List Management (`Manage Lists` tab):** Add, edit, archive, and restore **Flags** (14 label colors), **Categories** (14 label colors), **Profit Centers** (unique 3-digit business codes), and **Assigned Actuaries**. Renames update across all programs automatically, archiving hides items from new dropdowns without affecting existing records, and permanent deletion is allowed only when an item is unused.
- **Theming & Branding:** Custom brand colors and typography configured in `_brand.yml`, plus a light/dark mode toggle in the top bar.

---

## Local Development Setup

### Prerequisites

- **R** (tested on R 4.6.1)
- Required R packages:
  - **UI & Theming:** `shiny`, `bslib`, `sass`, `htmltools`, `fontawesome`, `commonmark`
  - **Data & Persistence:** `DBI`, `RSQLite`, `dplyr`, `tibble`, `purrr`, `stringr`, `tidyr`, `glue`, `lubridate`
  - **Optional (Branding):** `brand.yml` (if absent, `R/brand.R` falls back to `yaml::read_yaml()` or built-in color defaults)

### Running Locally

From the project root:

```r
shiny::runApp()
```

Or from a terminal:

```bash
Rscript -e "shiny::runApp(port = 3838, launch.browser = TRUE)"
```

On first launch, `app.R` automatically:
1. Creates `data/programs.sqlite` with the full schema, foreign keys (`PRAGMA foreign_keys = ON`), WAL journaling, and immutability trigger (`R/db.R`).
2. Seeds realistic actuarial programs, status histories, knowledge notes, and controlled lists if the `programs` table is empty (`R/seed.R`).

### Resetting Local Demo Data

To wipe local changes and regenerate the default seed dataset, stop the app and delete the SQLite files (`data/programs.sqlite`, `-wal`, `-shm`), then relaunch:

```powershell
Remove-Item data\programs.sqlite* -ErrorAction SilentlyContinue
Rscript -e "shiny::runApp()"
```

---

## Architecture

### Project Structure

| Path | Purpose |
|---|---|
| `app.R` | Entry point: DB init/seed, `_brand.yml` theme build, `page_navbar` layout, shared reactive triggers, and module wiring |
| `_brand.yml` | Brand metadata (app titles), color palette, and font stack |
| `R/brand.R` | `_brand.yml` loader with graceful fallback when the `brand.yml` R package is not installed |
| `R/db.R` | All persistence logic: SQLite connection config, DDL, in-place schema migration, and parameterized CRUD queries |
| `R/seed.R` | Idempotent demo dataset loader (`db_seed_if_empty()`) |
| `R/ui_helpers.R` | Reusable `htmltools` builders (health pills, flag/category chips, UTC/relative dates, safe Markdown renderer) |
| `R/mod_programs.R` | `Programs` tab: filter sidebar, KPI summary cards, native Bootstrap 5 table, and `+ New Program` modal |
| `R/mod_program_drawer.R` | Right offcanvas drawer: `Status & Updates`, `Knowledge Notes`, and `Program Attributes` tabs |
| `R/mod_manage_lists.R` | `Manage Lists` tab: CRUD, live badge preview, archive/restore, and reference-guarded delete |
| `www/custom.scss` | Corporate theme overrides, KPI cards, table styling, offcanvas layout, and timeline/prose typography |
| `www/app.js` | Client bridge for Bootstrap 5 offcanvas show/hide, delegated row/sort/KPI/action clicks, and `ProgramId` clipboard copy |
| `data/programs.sqlite` | Auto-generated local SQLite database (gitignored) |

### Data Model & Reactive Pattern

- **Normalized Relational Schema (`R/db.R`):** Core tables `programs`, `status_updates`, `program_knowledge`, and `program_flags` link by integer foreign keys (`ON DELETE RESTRICT`) to `profit_centers`, `actuaries`, `categories`, and `flags`. `programs.program_id` is an immutable auto-incrementing integer enforced by a `BEFORE UPDATE` trigger (`trg_programs_immutable_id`).
- **Reactive Invalidation (`app.R`):** Modules stay synchronized via shared `reactiveVal` counters (`rv_programs_ver`, `rv_lists_ver`) and `rv_selected_program_id`. Any write increments the appropriate counter so tables, pickers, and the open drawer refresh immediately within the active session.

---

## Production Readiness: What to Swap & Consider

The prototype runs locally with SQLite and no authentication so it can be iterated on with zero external setup. The target production environment is **Posit Connect** (deployment, HTTPS, and app-level access control) backed by **Azure SQL Database**. Address the items below before promotion.

### Quick Summary Checklist

| Area | Prototype Default | Production Swap / Action | Primary Touchpoints |
|---|---|---|---|
| **Database Engine** | Local SQLite file (`data/programs.sqlite`) | **Azure SQL Database** via `odbc` + `pool::dbPool()` | `R/db.R`, `app.R` |
| **Schema Migrations** | Startup DDL rebuild (`db_migrate_schema()`) | Versioned out-of-band T-SQL migrations (e.g., Flyway, DACPAC, or SQL scripts) | `R/db.R` |
| **Demo Seeding** | Auto-runs `db_seed_if_empty()` on startup | Remove or gate behind an explicit non-prod env var | `app.R`, `R/seed.R` |
| **User Identity** | Navbar `"Acting as"` dropdown | Posit Connect `session$user` mapped to `actuaries` (used for status updates, note edits & logging) | `app.R`, `R/db.R` |
| **Access & Permissions** | Open locally; no in-app roles | App access managed by **Posit Connect** access settings; in-app RBAC deferred for now | Posit Connect |
| **Multi-User Sync** | Per-session `rv_programs_ver` / `rv_lists_ver` | Cross-session refresh (`reactivePoll` against Azure SQL) across Connect worker processes | `app.R`, `R/mod_programs.R` |
| **Write Concurrency** | Last-write-wins updates | Optimistic locking (`updated_at` / `rowversion` check on save) | `R/db.R`, `R/mod_program_drawer.R` |
| **Logging & Audit Trail** | Status history only; latest edit overwrites in place | Capture `session$user` in structured Connect logs; optional append-only audit table later | `app.R`, `R/db.R` |
| **Downstream Access** | Direct reads against internal tables | Versioned curated SQL views + read-only Azure SQL role | Azure SQL |
| **Deployment & Packages** | Unpinned local R library | `renv.lock` + `manifest.json` (`rsconnect::writeManifest()`) for Posit Connect + automated tests | Repo root |

---

### 1. Database Swap: SQLite → Azure SQL Database (`R/db.R`, `app.R`)

All SQL is isolated inside `R/db.R`, which keeps UI modules insulated from the backend swap. Moving to Azure SQL requires the following changes:

- **Connection Pooling (`odbc` + `pool`):** `with_db()` currently opens and closes a new `RSQLite` connection on every query. Replace with a process-level `pool::dbPool(odbc::odbc(), ...)` created at startup and closed cleanly via `shiny::onStop(function() pool::poolClose(db_pool))`.
  - Use **ODBC Driver 18 for SQL Server** (confirm the exact driver name installed on the Posit Connect server) with `Encrypt = "yes"` and `TrustServerCertificate = "no"`.
  - Store connection settings (`AZURE_SQL_SERVER`, `AZURE_SQL_DATABASE`, auth credentials or Entra ID / Managed Identity parameters) in **Posit Connect environment variables** (or `config.yml` keyed by `R_CONFIG_ACTIVE=rsconnect`) instead of a hardcoded `DB_PATH`.
- **T-SQL Dialect Translation (`R/db.R`):** Update SQLite-specific DDL and queries to T-SQL:
  - `INTEGER PRIMARY KEY AUTOINCREMENT` → `INT IDENTITY(1,1) PRIMARY KEY`
  - `COLLATE NOCASE` → Azure SQL default case-insensitive collation (`SQL_Latin1_General_CP1_CI_AS`) or explicit `COLLATE`
  - `business_code NOT GLOB '*[^0-9]*'` → `CHECK (LEN(business_code) = 3 AND business_code LIKE '[0-9][0-9][0-9]')`
  - `TEXT` timestamps with `strftime(...)` → `DATETIME2(0)` with `DEFAULT SYSUTCDATETIME()`
  - `SELECT last_insert_rowid()` → `INSERT INTO ... OUTPUT INSERTED.id VALUES (...)` (or `SCOPE_IDENTITY()`)
  - `ON CONFLICT(program_id) DO UPDATE` in `db_save_knowledge()` → T-SQL `MERGE` (or `UPDATE` followed by conditional `INSERT` inside a transaction)
  - `INSERT OR IGNORE` → `IF NOT EXISTS (...) INSERT ...`
  - `ON DELETE RESTRICT` → SQL Server uses `ON DELETE NO ACTION` (the default)
  - `PRAGMA` statements → remove; rewrite `trg_programs_immutable_id` as a T-SQL `AFTER UPDATE` / `INSTEAD OF UPDATE` trigger checking `IF UPDATE(program_id)` and calling `THROW`
- **Remove Startup Schema Rebuilds:** `db_migrate_schema()` disables foreign keys (`PRAGMA foreign_keys = OFF`) and rebuilds tables in-place at startup. That is unsafe under Posit Connect's multi-worker scaling. Move DDL changes to versioned, out-of-band migrations (e.g., Flyway, SSDT/DACPAC, or numbered SQL scripts run prior to deployment).
- **Disable Demo Seeding:** Remove or gate `db_seed_if_empty()` in `app.R` (e.g., run only when `Sys.getenv("APC_SEED_DEMO") == "true"`) so an empty Azure SQL database is never seeded with fictitious demo programs or actuaries.

### 2. User Identity & Posit Connect Access (`app.R`, `R/db.R`)

- **App-Level Access Control (Posit Connect):** Manage who can open the application using Posit Connect's built-in access controls (named users or AD/Entra groups). Fine-grained in-app RBAC (e.g., read-only Viewer vs. Catalog Admin) is not required for initial rollout, though `session$groups` makes it straightforward to add later if governance requires it.
- **Swap `"Acting as"` for `session$user`:** Replace the prototype navbar `"Acting as"` dropdown (`input$acting_actuary`) with Posit Connect's authenticated `session$user` so status updates, latest-update edits, knowledge note saves, and future logs are reliably attributed to the logged-in user:
  - Add a unique `username` or `email` column (matching the format Posit Connect populates in `session$user`) to `actuaries` so the server can map `session$user` → `actuaries.id` on session start.
  - Keep a local-dev fallback when `is.null(session$user)` (e.g., show the `"Acting as"` switcher only in local development or default to a configured dev user) so local testing still works smoothly.
  - Decide how to handle an authenticated Posit Connect user who is not yet present in the `actuaries` table (e.g., auto-insert an active `actuaries` row on first login, or allow read-only browsing and prompt them to be added before posting updates).
  - Display the resolved user name in the navbar as a read-only indicator (`Signed in as <Name>`).

### 3. Concurrency, Multi-Worker Sync & Future Logging (`app.R`, `R/db.R`, `R/mod_program_drawer.R`)

- **Cross-Session & Multi-Worker Freshness:** `rv_programs_ver` and `rv_lists_ver` are per-session `reactiveVal`s inside `server()`. On Posit Connect—especially with multiple R worker processes—updates saved by User A will not appear for User B until User B triggers a local write or reloads. Use `shiny::reactivePoll()` querying a lightweight `MAX(updated_at)` across tables (or a small DB revision counter table) to refresh active sessions automatically.
- **Optimistic Concurrency Control:** `db_update_program()`, `db_save_knowledge()`, and `db_edit_latest_status_update()` currently use last-write-wins. Adding a `rowversion` or checking `WHERE program_id = ? AND updated_at = ?` prevents two actuaries from silently overwriting each other's Knowledge Notes or Attributes.
- **Activity Logging & Future Auditability:**
  - **Application Logging (Now):** Emit structured logs to `stdout` (captured automatically by Posit Connect logs) using a lightweight logger (e.g., `logger`) recording `session$user`, action type, `program_id`, and errors/DB failures.
  - **Database Audit Trail (Future):** Currently `status_updates` tracks dated narrative updates and health changes, while attribute edits, flag changes, `Manage Lists` changes, and latest-update typo edits (`db_edit_latest_status_update()`) overwrite in place without recording the acting user or prior values. Passing `session$user` / `actor_id` cleanly into every write helper in `R/db.R` now will make adding an append-only `audit_events` table straightforward later.

### 4. Downstream Data Contracts (Azure SQL)

- **Curated Read Views:** Expose stable, versioned SQL views (e.g., `dbo.v_downstream_programs_v1`) granted to a dedicated read-only Azure SQL service principal / role rather than coupling downstream pipelines to internal normalized tables.
- **Finalize `ProgramId` Format Before Go-Live:** `programs.program_id` is currently a sequential integer (`1, 2, 3...`), whereas the original `SPEC.md` proposed a UUID v4. Confirm with downstream consumers whether `INT IDENTITY` or `UNIQUEIDENTIFIER` is expected, and guarantee IDs are never renumbered across migrations.
- **Validate Business Code Rules:** `profit_centers.business_code` enforces a unique 3-digit numeric string (`CHAR(3)` / `^[0-9]{3}$`). Confirm whether leading zeros (`001`) or alphanumeric codes are needed in production.

### 5. Posit Connect Deployment, Dependencies & Testing

- **Reproducible Packaging:** Pin package versions with `renv` (`renv::init()` / `renv.lock`) and generate `manifest.json` (`rsconnect::writeManifest()`) for Git-backed Posit Connect deployment. Make sure `odbc`, `pool`, and `yaml` (loaded via `requireNamespace("yaml")` in `R/brand.R` when `brand.yml` is absent) are explicitly included in the lockfile/manifest.
- **Connect Runtime Tuning:** Configure Posit Connect runtime settings (min/max processes, connections per process, idle timeout) to match expected team concurrency and Azure SQL connection pool limits.
- **Corporate Network / Fonts:** `_brand.yml` uses the local system font stack, which works in restricted networks without external CDN calls. If Google Fonts are added to `_brand.yml` later, verify whether Connect clients can reach Google Fonts or self-host font files in `www/`.
- **Automated Testing:** There are currently no automated tests. Before production release, add `testthat` tests covering `R/db.R` (constraints, immutability trigger, archive/delete guardrails, transactions) and `shinytest2` smoke tests for core workflows.

### 6. Security, Timezones & Scalability

- **Input & Output Hardening:**
  - Parameterized queries are already used throughout `R/db.R`, and `render_markdown_safe()` uses `commonmark::markdown_html()` in safe mode (omitting raw HTML). Consider verifying Markdown link URL schemes (blocking `javascript:` links) and enforcing max-length limits on `name`, `body`, and `content_md` at both UI and Azure SQL column (`NVARCHAR(n)`) levels.
  - Posit Connect terminates HTTPS/TLS, which also enables `navigator.clipboard.writeText()` in `www/app.js` for the `ProgramId` copy button.
- **Timezones:** All timestamps are stored and displayed in **UTC** (`now_utc()`, `format_datetime_display()` in `R/ui_helpers.R`). Confirm whether production users expect UTC or local/corporate timezone display.
- **Query Scaling:** `db_get_programs_overview()` loads all programs, flags, latest updates, and full `knowledge_md` text into R memory and filters/sorts in R. This stays fast for tens to a few hundred programs; if the catalog grows to thousands of programs or large Markdown wikis, push search/filtering/pagination to Azure SQL (with Full-Text Search indexes) and paginate the UI table.

---

## Notes & Gotchas

- **`SPEC.md` vs. Current Implementation:** The codebase has evolved slightly beyond the initial `SPEC.md` draft:
  - `programs.program_id` is an auto-incrementing immutable `INTEGER` (migrated from UUID `TEXT`).
  - `profit_centers` includes a required unique 3-digit `business_code` displayed as `<code> - <name>`.
  - `categories` supports the same 14 badge tones as `flags`.
  - `managing_actuary_id` was renamed to `assigned_actuary_id` (`Assigned Actuary` in the UI).
  - A light/dark color-mode toggle (`bslib::input_dark_mode`) and `_brand.yml` theming were added.
- **Clipboard Copy Outside Localhost:** Clicking the copy icon next to `ProgramId` uses `navigator.clipboard.writeText()`, which browsers restrict to `https://` or `http://localhost`.

---

## Related Docs

- [SPEC.md](SPEC.md) — Initial v1.0 prototype specification, data model intent, and acceptance criteria
- [ROADMAP.md](ROADMAP.md) — Planned v1.1 quality-of-life improvements and post-v1.1 ideas
- [_brand.yml](_brand.yml) — Brand palette, application names, and typography configuration

---

*Last reviewed: 2026-12-18*
