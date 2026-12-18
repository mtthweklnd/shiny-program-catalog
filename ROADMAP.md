# Actuarial Program Catalog — Roadmap

**Status:** Planning (v1.1 Quality-of-Life Candidates)  
**Baseline:** Prototype v1.0 (see [`SPEC.md`](SPEC.md))  
**Guiding Constraints:** Preserve zero-external-package startup (`shiny`, `bslib`, `htmltools`, `DBI`/`RSQLite`, `sass`, `fontawesome`), keep SQLite migrations backward-compatible with existing `data/programs.sqlite` files, and avoid adding visual clutter to the core monitoring view.

---

## v1.1 — Daily Workflow & Quality-of-Life Improvements

| # | Feature | Primary Touchpoints | Schema Change? | Complexity |
|---|---|---|---|---|
| 1 | [Tooltips for Flags](#1-tooltips-for-flags) | `R/db.R`, `R/seed.R`, `R/ui_helpers.R`, `R/mod_manage_lists.R` | Additive column (`flags.description`) | Low |
| 2 | ["My Programs" Toggle](#2-my-programs-toggle) | `R/mod_programs.R`, `www/custom.scss` | None | Low |
| 3 | [Update Flags with Status Update](#3-update-flags-with-status-update) | `R/db.R`, `R/mod_program_drawer.R` | None | Low–Medium |
| 4 | [Remember "Acting as" Across Sessions](#4-remember-acting-as-across-sessions) *(Suggested)* | `www/app.js`, `app.R` | None | Very Low |
| 5 | [`Prev / Next` Navigation in Program Drawer](#5-prev--next-navigation-in-program-drawer) *(Suggested)* | `app.R`, `R/mod_programs.R`, `R/mod_program_drawer.R` | None | Low |

---

### 1. Tooltips for Flags

**Problem:** Flag names like `Carrier Update` or `Pending Rate Change` are short so they fit neatly as labels in the table, which means new or occasional users may not share the exact same definition of when a flag should be applied or removed.

**Proposed Behavior:**
- Add an optional short **Description** field to each flag (e.g., *"Rate indication modeled internally; awaiting formal filing submission"*).
- Hovering over any flag label in the **Programs** table, **Manage Lists** table, or program panel shows its description in a tooltip.
- In **Manage Lists → Flags**, expose an optional Description input when adding or editing a flag and display it neatly in the list table.

**Implementation Notes:**
- **Database (`R/db.R`):** Add `description TEXT NOT NULL DEFAULT ''` to the `flags` DDL, plus an idempotent startup migration check (`PRAGMA table_info(flags)`) inside `db_init()` running `ALTER TABLE flags ADD COLUMN description TEXT NOT NULL DEFAULT ''` if missing.
- **Queries (`R/db.R`):** Return `description` from `db_get_list(..., "flags")`, `db_get_programs_overview()`, and `db_get_program_detail()`, and accept `description` in `db_add_list_item()` / `db_update_list_item()`.
- **UI (`R/ui_helpers.R`, `R/mod_manage_lists.R`):** Pass `description` into `flag_chip()` to set the chip tooltip when non-empty; seed concise default descriptions in `R/seed.R`.

---

### 2. "My Programs" Toggle

**Problem:** The top bar already tracks who is signed in with **"Acting as"**, yet viewing your own book on the **Programs** tab still requires selecting your name in the **Assigned Actuary** filter each session.

**Proposed Behavior:**
- Add a one-click **"My Programs"** switch in the toolbar that filters the table to programs assigned to the currently selected actuary.
- Dynamically reflect the active user (e.g., tooltip or sub-label: *"Showing programs assigned to Sarah Chen"*).
- If the user switches **"Acting as"** in the navbar while the toggle is ON, the table updates immediately to the newly selected actuary's book.
- Clicking **Reset Filters** resets the toggle to OFF.

**Implementation Notes:**
- **Server (`R/mod_programs.R`):** `mod_programs_server()` already receives `acting_actuary_id` as a parameter—apply the filter inside `filtered_programs()` before or alongside the `Managing Actuary` filter.
- **Interaction with `Managing Actuary` dropdown:** When **My Programs** is ON, either override and visually mute the manual `Managing Actuary` picker or auto-clear the toggle if the user explicitly picks someone else in the dropdown.
- **No schema changes required.**

---

### 3. Update Flags with Status Update

**Problem:** Posting a status update already lets actuaries transition `Program Health` in the same step, which eliminates tab-hopping. However, flags frequently change at the exact same moment (e.g., swapping `Pending Rate Change` → `Rate Change Filed`, or clearing `New Program` after launch), forcing a second trip to the **Program Attributes** tab.

**Proposed Behavior:**
- Inside the **Post New Status Update** card (`Status & Updates` tab), include an optional **Flags** multi-select pre-populated with the program's currently assigned flags (preserving any archived flags on that program).
- Leaving the dropdown unchanged keeps the current flags; adding or removing flags saves them together with the update when you click **Post Update**.
- Both the main table's **Flags** column and the **Program Attributes** tab update immediately.

**Implementation Notes:**
- **Database (`R/db.R`):** Extend `db_post_status_update()` with an optional `flag_ids = NULL` parameter (where `NULL` means "no change", and a vector replaces `program_flags` inside the existing `DBI::dbWithTransaction()` block and bumps `programs.updated_at` when changed).
- **UI (`R/mod_program_drawer.R`):** Render a compact `selectizeInput` (with `remove_button`) alongside `Optional Health Change` inside `post_form`, initialized from `d$flags$id` and `build_picker_choices(lists_data()$flags, current_ids = d$flags$id)`.
- **Scope Guardrail:** Keep `status_updates` schema unchanged (no automatic flag-diff audit columns in v1.1, staying aligned with `SPEC.md` non-goals).

---

### 4. Remember "Acting as" Across Sessions *(Suggested Quick Win)*

**Why include it:** Almost zero code overhead (~20 lines), no schema impact, and it pairs directly with the **My Programs** toggle—without saving your selection, reloading the browser resets **"Acting as"** to the first actuary in the list, which risks misattributed updates and shows the wrong person's book.

**Proposed Behavior:**
- Whenever someone changes the **"Acting as"** dropdown, remember their choice in the browser.
- On session startup, if a saved ID exists and is still an active (non-archived) actuary, restore it automatically; otherwise fall back silently to the default first active actuary.

**Implementation Notes:**
- **Client (`www/app.js`):** Listen for changes on `#acting_actuary` to write `localStorage`, and on `shiny:connected` send any stored ID to Shiny via `Shiny.setInputValue("stored_acting_actuary", ..., { priority: "event" })`.
- **Server (`app.R`):** Add a single `observeEvent(input$stored_acting_actuary, ..., once = TRUE)` that validates the ID against active `actuaries` and calls `updateSelectInput()`.
- **No schema changes required.** Naturally superseded later if enterprise SSO / `session$user` replaces the switcher.

---

### 5. `Prev / Next` Navigation in Program Drawer *(Suggested Quick Win)*

**Why include it:** Very low complexity with zero DB or JS changes, and it makes monthly status sweeps dramatically smoother—especially when combined with **My Programs**, **Stale > 30d**, and **Update Flags with Status Update**. Instead of *open row → post update → close drawer → find next row → click*, an actuary can step straight through their filtered queue.

**Proposed Behavior:**
- Display compact **`←`** / **`→`** stepper buttons and a subtle position indicator (e.g., `3 of 8`) in the drawer header.
- Stepping moves through the exact ordering of the currently filtered and sorted **Programs** table, updating the highlighted row behind the panel and closing any open edit boxes.
- Buttons disable cleanly at the first/last item (or hide if the currently open program is no longer in the filtered list).

**Implementation Notes:**
- **Wiring (`app.R`, `R/mod_programs.R`, `R/mod_program_drawer.R`):** Return a reactive of ordered `program_id`s from `mod_programs_server()` (or sync into a shared `rv_visible_program_ids` `reactiveVal`) and pass it into `mod_program_drawer_server()`.
- **Drawer (`R/mod_program_drawer.R`):** Compute `idx <- match(pid, visible_ids)` inside `drawer_header` and wire `prev_program_btn` / `next_program_btn` observers to update `rv_selected_program_id()`.
- **No schema or JavaScript changes required.**

---

## Suggested Implementation Order

1. **Remember "Acting as" Across Sessions** — establishes reliable user identity on load.
2. **"My Programs" Toggle** — immediately works with the saved actuary selection.
3. **`Prev / Next` Navigation in Program Drawer** — turns filtered views into an actionable review queue.
4. **Update Flags with Status Update** — completes the single-tab update workflow inside the drawer.
5. **Tooltips for Flags** — introduces the single additive SQLite column migration cleanly on its own.

---

## Future Considerations (Beyond v1.1)

Ideas intentionally left out of v1.1 to keep scope tight:
- **Unsaved-changes confirmation** when closing the drawer with an unsubmitted update, note edit, or attribute change.
- **Shareable links** to open a specific program or saved set of filters directly.
- **Search UX enhancements:** debounced input, `"Matched in Knowledge Notes"` row hint, and optional search across historical updates.
- **Admin bulk tools:** Custom display ordering in **Manage Lists** and bulk reassignment before archiving an actuary or profit center.
- **Downstream & team readiness:** Filtered CSV export (including Program ID), curated reporting views, safeguards against simultaneous edits overwriting each other, and single sign-on with view-only access.
