# R/mod_program_drawer.R
# Slide-over Bootstrap 5 offcanvas Program Detail Drawer with 3 inner tabs:
# 1) Status & Updates (current highlight, typo edit on latest only, post form, append-only timeline)
# 2) Knowledge Notes (persistent Markdown wiki, separate from dated updates)
# 3) Program Attributes (read-only immutable ProgramId + explicit Save form)

mod_program_drawer_ui <- function(id) {
  ns <- shiny::NS(id)

  htmltools::tags$div(
    class = "offcanvas offcanvas-end apc-offcanvas",
    tabindex = "-1",
    id = "program_detail_offcanvas",
    `aria-labelledby` = ns("drawer_title_label"),
    htmltools::tags$div(
      class = "offcanvas-header",
      shiny::uiOutput(ns("drawer_header"), class = "flex-grow-1 pe-2"),
      htmltools::tags$button(
        type = "button",
        class = "btn-close",
        `data-bs-dismiss` = "offcanvas",
        `aria-label` = "Close"
      )
    ),
    htmltools::tags$div(
      class = "offcanvas-body apc-drawer-tabs",
      bslib::navset_underline(
        id = ns("drawer_tabs"),
        bslib::nav_panel(
          title = "Status & Updates",
          value = "updates",
          shiny::uiOutput(ns("tab_updates"))
        ),
        bslib::nav_panel(
          title = "Knowledge Notes",
          value = "knowledge",
          shiny::uiOutput(ns("tab_knowledge"))
        ),
        bslib::nav_panel(
          title = "Program Attributes",
          value = "attributes",
          shiny::uiOutput(ns("tab_attributes"))
        )
      )
    )
  )
}

mod_program_drawer_server <- function(
  id,
  db_path,
  rv_programs_ver,
  rv_lists_ver,
  rv_selected_program_id,
  acting_actuary_id
) {
  shiny::moduleServer(id, function(input, output, session) {
    ns <- session$ns

    rv_editing_latest    <- shiny::reactiveVal(FALSE)
    rv_editing_knowledge <- shiny::reactiveVal(FALSE)
    rv_attr_reset_nonce  <- shiny::reactiveVal(0L)

    # Reset inline edit modes whenever a different program is opened
    shiny::observeEvent(rv_selected_program_id(), {
      rv_editing_latest(FALSE)
      rv_editing_knowledge(FALSE)
    }, ignoreNULL = FALSE)

    lists_data <- shiny::reactive({
      rv_lists_ver()
      with_db(function(con) db_get_all_lists(con, include_archived = TRUE), db_path = db_path)
    })

    detail_data <- shiny::reactive({
      pid <- rv_selected_program_id()
      shiny::req(pid)
      rv_programs_ver()
      rv_lists_ver()
      with_db(function(con) db_get_program_detail(con, pid), db_path = db_path)
    })

    acting_actuary_name <- shiny::reactive({
      aid <- suppressWarnings(as.integer(acting_actuary_id()))
      acts <- lists_data()$actuaries
      if (is.na(aid) || nrow(acts) == 0L) return("Unknown")
      row <- acts[acts$id == aid, , drop = FALSE]
      if (nrow(row) == 0L) "Unknown" else row$name[[1L]]
    })

    # -----------------------------------------------------------------------
    # Drawer Header (Name, Status, Health, immutable ProgramId UID)
    # -----------------------------------------------------------------------
    output$drawer_header <- shiny::renderUI({
      d <- detail_data()
      if (is.null(d)) {
        return(htmltools::tags$h5(class = "apc-drawer-title", id = ns("drawer_title_label"), "Program Details"))
      }
      p <- d$program

      htmltools::tags$div(
        htmltools::tags$div(
          class = "apc-drawer-title-row",
          htmltools::tags$h5(class = "apc-drawer-title", id = ns("drawer_title_label"), p$name[[1L]]),
          status_badge(p$status[[1L]]),
          health_pill(p$program_health[[1L]])
        ),
        htmltools::tags$div(
          class = "apc-drawer-meta",
          htmltools::tags$span(
            class = "apc-uid-pill",
            title = "Program ID assigned at creation (cannot be edited)",
            htmltools::tags$span("Program ID:"),
            htmltools::tags$span(as.character(p$program_id[[1L]])),
            htmltools::tags$button(
              type = "button",
              class = "apc-copy-uid",
              `data-uid` = as.character(p$program_id[[1L]]),
              title = "Copy Program ID",
              fontawesome::fa("copy", a11y = "deco")
            )
          ),
          htmltools::tags$span(
            paste(
              format_profit_center(p$profit_center_name[[1L]], p$profit_center_code[[1L]]),
              "\u00B7",
              p$assigned_actuary_name[[1L]]
            )
          )
        )
      )
    })

    # -----------------------------------------------------------------------
    # Tab 1: Status & Updates
    # -----------------------------------------------------------------------
    output$tab_updates <- shiny::renderUI({
      d <- detail_data()
      shiny::req(d)
      p <- d$program
      updates <- d$updates
      is_editing <- rv_editing_latest()

      # Current (newest) status update highlight card
      current_card <- if (nrow(updates) == 0L) {
        htmltools::tags$div(
          class = "apc-empty-inline mb-3",
          "No dated status updates recorded for this program yet. Use the form below to post the current status."
        )
      } else {
        latest <- updates[1L, , drop = FALSE]
        edited_note <- if (!is.na(latest$edited_at[[1L]]) && nzchar(latest$edited_at[[1L]])) {
          htmltools::tags$span(
            class = "fst-italic",
            paste0("(edited ", format_date_short(latest$edited_at[[1L]]), ")")
          )
        }

        htmltools::tags$div(
          class = "apc-current-update-card",
          htmltools::tags$div(
            class = "apc-update-header",
            htmltools::tags$span(class = "apc-update-label", "Current Status Update"),
            if (!is_editing) {
              shiny::actionButton(
                ns("start_latest_edit"),
                label = "Edit latest",
                icon = fontawesome::fa("pen", a11y = "deco"),
                class = "btn-outline-secondary apc-btn-xs"
              )
            }
          ),
          htmltools::tags$div(
            class = "apc-update-meta mb-2",
            htmltools::tags$span(format_datetime_display(latest$created_at[[1L]])),
            htmltools::tags$span("\u00B7"),
            htmltools::tags$span(latest$author_name[[1L]]),
            edited_note,
            health_transition_badge(latest$health_before[[1L]], latest$health_after[[1L]])
          ),
          if (is_editing) {
            htmltools::tagList(
              shiny::textAreaInput(
                ns("edit_latest_body"),
                label = NULL,
                value = latest$body[[1L]],
                rows = 4,
                width = "100%"
              ),
              htmltools::tags$div(
                class = "d-flex justify-content-end gap-2 mt-2",
                shiny::actionButton(ns("cancel_latest_edit"), "Cancel", class = "btn-outline-secondary btn-sm"),
                shiny::actionButton(ns("save_latest_edit"), "Save Edit", class = "btn-primary btn-sm")
              )
            )
          } else {
            htmltools::tags$div(class = "apc-update-body", latest$body[[1L]])
          }
        )
      }

      # Post New Update Form
      cur_health <- p$program_health[[1L]]
      health_choices <- c(
        stats::setNames("keep", paste0("Keep current (", cur_health, ")")),
        stats::setNames(HEALTH_LEVELS, HEALTH_LEVELS)
      )

      post_form <- htmltools::tags$div(
        class = "apc-section-card",
        htmltools::tags$div(class = "apc-sidebar-section-title mb-2", "Post New Status Update"),
        shiny::textAreaInput(
          ns("new_update_body"),
          label = NULL,
          rows = 3,
          width = "100%",
          placeholder = "Add a dated actuarial update (reserve movement, rate filing progress, carrier notes)..."
        ),
        htmltools::tags$div(
          class = "d-flex flex-wrap align-items-end justify-content-between gap-2 mt-2",
          htmltools::tags$div(
            style = "min-width: 220px;",
            shiny::selectInput(
              ns("new_update_health"),
              label = "Optional Health Change",
              choices = health_choices,
              selected = "keep",
              selectize = FALSE,
              width = "100%"
            )
          ),
          htmltools::tags$div(
            class = "d-flex align-items-center gap-3 ms-auto",
            htmltools::tags$span(
              class = "text-muted small",
              paste("Posting as", acting_actuary_name())
            ),
            shiny::actionButton(
              ns("post_update_btn"),
              label = "Post Update",
              icon = fontawesome::fa("paper-plane", a11y = "deco"),
              class = "btn-primary btn-sm"
            )
          )
        )
      )

      # Historical Timeline (entries 2..N, strictly read-only)
      history_section <- if (nrow(updates) > 1L) {
        older <- updates[-1L, , drop = FALSE]
        items <- lapply(seq_len(nrow(older)), function(i) {
          edited_tag <- if (!is.na(older$edited_at[[i]]) && nzchar(older$edited_at[[i]])) {
            htmltools::tags$span(class = "fst-italic", paste0("(edited ", format_date_short(older$edited_at[[i]]), ")"))
          }
          htmltools::tags$div(
            class = "apc-timeline-item",
            htmltools::tags$div(
              class = "apc-update-meta mb-1",
              htmltools::tags$span(format_datetime_display(older$created_at[[i]])),
              htmltools::tags$span("\u00B7"),
              htmltools::tags$span(older$author_name[[i]]),
              edited_tag,
              health_transition_badge(older$health_before[[i]], older$health_after[[i]])
            ),
            htmltools::tags$div(class = "apc-update-body", older$body[[i]])
          )
        })
        htmltools::tagList(
          htmltools::tags$div(
            class = "apc-timeline-heading",
            sprintf("Previous Updates (%d)", nrow(older))
          ),
          htmltools::tags$div(class = "apc-timeline", items)
        )
      }

      htmltools::tagList(current_card, post_form, history_section)
    })

    # Post new update handler
    shiny::observeEvent(input$post_update_btn, {
      pid <- rv_selected_program_id()
      shiny::req(pid)

      res <- tryCatch({
        with_db(function(con) {
          db_post_status_update(
            con        = con,
            program_id = pid,
            author_id  = acting_actuary_id(),
            body       = input$new_update_body,
            new_health = input$new_update_health
          )
        }, db_path = db_path)
      }, error = function(e) e)

      if (inherits(res, "error")) {
        shiny::showNotification(conditionMessage(res), type = "error")
        return()
      }

      rv_editing_latest(FALSE)
      rv_programs_ver(rv_programs_ver() + 1L)
      shiny::showNotification("Status update posted.", type = "message")
    })

    # Typo-edit handlers for latest status update only
    shiny::observeEvent(input$start_latest_edit, rv_editing_latest(TRUE))
    shiny::observeEvent(input$cancel_latest_edit, rv_editing_latest(FALSE))

    shiny::observeEvent(input$save_latest_edit, {
      d <- detail_data()
      shiny::req(d, nrow(d$updates) > 0L)
      pid <- d$program$program_id[[1L]]
      latest_id <- d$updates$id[[1L]]

      res <- tryCatch({
        with_db(function(con) {
          db_edit_latest_status_update(
            con        = con,
            program_id = pid,
            update_id  = latest_id,
            body       = input$edit_latest_body
          )
        }, db_path = db_path)
      }, error = function(e) e)

      if (inherits(res, "error")) {
        shiny::showNotification(conditionMessage(res), type = "error")
        return()
      }

      rv_editing_latest(FALSE)
      rv_programs_ver(rv_programs_ver() + 1L)
      shiny::showNotification("Latest status update saved.", type = "message")
    })

    # -----------------------------------------------------------------------
    # Tab 2: Knowledge Notes (Persistent Markdown Wiki)
    # -----------------------------------------------------------------------
    output$tab_knowledge <- shiny::renderUI({
      d <- detail_data()
      shiny::req(d)
      k <- d$knowledge
      is_editing <- rv_editing_knowledge()

      meta_text <- if (!is.na(k$updated_at[[1L]]) && nzchar(k$updated_at[[1L]])) {
        by_who <- if (!is.na(k$updated_by_name[[1L]]) && nzchar(k$updated_by_name[[1L]])) {
          paste("by", k$updated_by_name[[1L]])
        } else {
          ""
        }
        trimws(paste("Last updated", format_datetime_display(k$updated_at[[1L]]), by_who))
      } else {
        "Not yet edited"
      }

      htmltools::tags$div(
        class = "apc-section-card",
        htmltools::tags$div(
          class = "apc-knowledge-header",
          htmltools::tags$div(
            htmltools::tags$div(class = "apc-sidebar-section-title mb-1", "Program Knowledge"),
            htmltools::tags$div(class = "text-muted small apc-tabular", meta_text)
          ),
          if (!is_editing) {
            shiny::actionButton(
              ns("start_knowledge_edit"),
              label = "Edit Notes",
              icon = fontawesome::fa("pen-to-square", a11y = "deco"),
              class = "btn-outline-primary btn-sm"
            )
          }
        ),
        if (is_editing) {
          htmltools::tagList(
            shiny::textAreaInput(
              ns("knowledge_editor"),
              label = NULL,
              value = k$content_md[[1L]],
              rows = 14,
              width = "100%",
              placeholder = "### Downstream Feed Notes\n- Document treaty quirks, rating table overrides, and key contacts..."
            ),
            htmltools::tags$div(
              class = "d-flex flex-wrap align-items-center justify-content-between gap-2 mt-2",
              htmltools::tags$span(
                class = "text-muted small",
                paste0("Supports Markdown (headings, lists, bold, code) \u00B7 Saving as ", acting_actuary_name())
              ),
              htmltools::tags$div(
                class = "d-flex gap-2",
                shiny::actionButton(ns("cancel_knowledge_edit"), "Cancel", class = "btn-outline-secondary btn-sm"),
                shiny::actionButton(ns("save_knowledge_btn"), "Save Notes", class = "btn-primary btn-sm")
              )
            )
          )
        } else {
          render_markdown_safe(k$content_md[[1L]])
        }
      )
    })

    shiny::observeEvent(input$start_knowledge_edit, rv_editing_knowledge(TRUE))
    shiny::observeEvent(input$cancel_knowledge_edit, rv_editing_knowledge(FALSE))

    shiny::observeEvent(input$save_knowledge_btn, {
      pid <- rv_selected_program_id()
      shiny::req(pid)

      res <- tryCatch({
        with_db(function(con) {
          db_save_knowledge(
            con        = con,
            program_id = pid,
            content_md = input$knowledge_editor,
            author_id  = acting_actuary_id()
          )
        }, db_path = db_path)
      }, error = function(e) e)

      if (inherits(res, "error")) {
        shiny::showNotification(conditionMessage(res), type = "error")
        return()
      }

      rv_editing_knowledge(FALSE)
      rv_programs_ver(rv_programs_ver() + 1L)
      shiny::showNotification("Knowledge notes saved.", type = "message")
    })

    # -----------------------------------------------------------------------
    # Tab 3: Program Attributes (Explicit Save + Read-Only Immutable ProgramId)
    # -----------------------------------------------------------------------
    output$tab_attributes <- shiny::renderUI({
      rv_attr_reset_nonce()
      d <- detail_data()
      lists <- lists_data()
      shiny::req(d)

      p <- d$program
      cur_flag_ids <- d$flags$id

      pc_ch  <- build_picker_choices(lists$profit_centers, current_ids = p$profit_center_id[[1L]])
      act_ch <- build_picker_choices(lists$actuaries,      current_ids = p$assigned_actuary_id[[1L]])
      cat_ch <- build_picker_choices(lists$categories,     current_ids = p$category_id[[1L]])
      flg_ch <- build_picker_choices(lists$flags,          current_ids = cur_flag_ids)

      htmltools::tags$div(
        class = "apc-section-card",
        htmltools::tags$div(
          class = "mb-3",
          htmltools::tags$label(class = "form-label small fw-semibold text-muted mb-1", "Program ID"),
          htmltools::tags$input(
            type = "text",
            class = "form-control form-control-sm apc-mono bg-body-secondary",
            value = as.character(p$program_id[[1L]]),
            readonly = "readonly",
            disabled = "disabled"
          ),
          htmltools::tags$div(
            class = "form-text small",
            "Assigned automatically when created. Cannot be edited so past runs and downstream feeds stay linked."
          )
        ),
        shiny::textInput(
          ns("attr_name"),
          label = "Program Name *",
          value = p$name[[1L]],
          width = "100%"
        ),
        bslib::layout_columns(
          col_widths = c(6, 6),
          shiny::selectInput(
            ns("attr_pc"),
            label = "Profit Center *",
            choices = pc_ch,
            selected = as.character(p$profit_center_id[[1L]]),
            selectize = FALSE,
            width = "100%"
          ),
          shiny::selectInput(
            ns("attr_actuary"),
            label = "Assigned Actuary *",
            choices = act_ch,
            selected = as.character(p$assigned_actuary_id[[1L]]),
            selectize = FALSE,
            width = "100%"
          )
        ),
        bslib::layout_columns(
          col_widths = c(4, 4, 4),
          shiny::selectInput(
            ns("attr_category"),
            label = "Category *",
            choices = cat_ch,
            selected = as.character(p$category_id[[1L]]),
            selectize = FALSE,
            width = "100%"
          ),
          shiny::selectInput(
            ns("attr_status"),
            label = "Status",
            choices = STATUS_LEVELS,
            selected = p$status[[1L]],
            selectize = FALSE,
            width = "100%"
          ),
          shiny::selectInput(
            ns("attr_health"),
            label = "Program Health",
            choices = HEALTH_LEVELS,
            selected = p$program_health[[1L]],
            selectize = FALSE,
            width = "100%"
          )
        ),
        shiny::selectizeInput(
          ns("attr_flags"),
          label = "Flags",
          choices = flg_ch,
          selected = as.character(cur_flag_ids),
          multiple = TRUE,
          width = "100%",
          options = list(placeholder = "Select flags...", plugins = list("remove_button"))
        ),
        htmltools::tags$div(
          class = "d-flex align-items-center justify-content-between flex-wrap gap-2 pt-3 mt-2 border-top",
          htmltools::tags$span(
            class = "text-muted small",
            "Programs cannot be deleted. Set Status to Inactive to hide a program from active views while keeping its history."
          ),
          htmltools::tags$div(
            class = "d-flex gap-2",
            shiny::actionButton(ns("reset_attrs_btn"), "Reset", class = "btn-outline-secondary btn-sm"),
            shiny::actionButton(
              ns("save_attrs_btn"),
              label = "Save Changes",
              icon = fontawesome::fa("check", a11y = "deco"),
              class = "btn-primary btn-sm"
            )
          )
        )
      )
    })

    shiny::observeEvent(input$reset_attrs_btn, {
      rv_attr_reset_nonce(rv_attr_reset_nonce() + 1L)
    })

    shiny::observeEvent(input$save_attrs_btn, {
      pid <- rv_selected_program_id()
      shiny::req(pid)

      res <- tryCatch({
        with_db(function(con) {
          db_update_program(
            con                 = con,
            program_id          = pid,
            name                = input$attr_name,
            profit_center_id    = input$attr_pc,
            assigned_actuary_id = input$attr_actuary,
            category_id         = input$attr_category,
            status              = input$attr_status,
            program_health      = input$attr_health,
            flag_ids            = input$attr_flags
          )
        }, db_path = db_path)
      }, error = function(e) e)

      if (inherits(res, "error")) {
        shiny::showNotification(conditionMessage(res), type = "error")
        return()
      }

      rv_programs_ver(rv_programs_ver() + 1L)
      rv_lists_ver(rv_lists_ver() + 1L)
      shiny::showNotification("Program attributes saved.", type = "message")
    })
  })
}
