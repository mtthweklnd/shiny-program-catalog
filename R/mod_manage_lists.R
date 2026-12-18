# R/mod_manage_lists.R
# Manage Lists tab: admin CRUD for Flags (with tone), Categories, Profit Centers,
# and Managing Actuaries with FK-safe rename, soft-archive/restore, and guarded delete.

mod_manage_lists_ui <- function(id) {
  ns <- shiny::NS(id)

  make_add_bar <- function(list_key, placeholder, include_tone = FALSE) {
    htmltools::tags$div(
      class = "apc-manage-add-bar",
      htmltools::tags$div(
        class = "flex-grow-1",
        style = "min-width: 220px;",
        shiny::textInput(
          ns(paste0("add_name_", list_key)),
          label = "New Item Name",
          placeholder = placeholder,
          width = "100%"
        )
      ),
      if (isTRUE(include_tone)) {
        htmltools::tags$div(
          style = "min-width: 150px;",
          shiny::selectInput(
            ns("add_tone_flags"),
            label = "Badge Tone",
            choices = FLAG_TONES,
            selected = "navy",
            selectize = FALSE,
            width = "100%"
          )
        )
      },
      shiny::actionButton(
        ns(paste0("add_btn_", list_key)),
        label = "Add",
        icon = fontawesome::fa("plus", a11y = "deco"),
        class = "btn-primary btn-sm",
        style = "height: 36px;"
      )
    )
  }

  htmltools::tags$div(
    class = "container-fluid py-3 py-lg-4 apc-manage-container",
    htmltools::tags$div(
      class = "d-flex flex-wrap align-items-center justify-content-between gap-2 mb-3",
      htmltools::tags$div(
        htmltools::tags$h5(class = "mb-1 fw-bold", "Manage Controlled Lists"),
        htmltools::tags$p(
          class = "text-muted small mb-0",
          "Renames propagate cleanly via internal IDs. Archive items in use to hide them from new pickers without disrupting existing programs."
        )
      ),
      shiny::checkboxInput(ns("show_archived"), "Show archived items", value = TRUE, width = "auto")
    ),
    bslib::navset_card_underline(
      id = ns("list_tabs"),
      bslib::nav_panel(
        title = "Flags",
        value = "flags",
        make_add_bar("flags", "e.g., Treaty Renewal, Reinsurance Hold", include_tone = TRUE),
        shiny::uiOutput(ns("table_flags"))
      ),
      bslib::nav_panel(
        title = "Categories",
        value = "categories",
        make_add_bar("categories", "e.g., Cyber, Marine, Aviation"),
        shiny::uiOutput(ns("table_categories"))
      ),
      bslib::nav_panel(
        title = "Profit Centers",
        value = "profit_centers",
        make_add_bar("profit_centers", "e.g., Specialty Programs, Personal Lines"),
        shiny::uiOutput(ns("table_profit_centers"))
      ),
      bslib::nav_panel(
        title = "Managing Actuaries",
        value = "actuaries",
        make_add_bar("actuaries", "e.g., Jordan Patel"),
        shiny::uiOutput(ns("table_actuaries"))
      )
    )
  )
}

mod_manage_lists_server <- function(id, db_path, rv_programs_ver, rv_lists_ver) {
  shiny::moduleServer(id, function(input, output, session) {
    ns <- session$ns

    rv_modal_target <- shiny::reactiveVal(NULL)

    all_lists <- shiny::reactive({
      rv_lists_ver()
      rv_programs_ver()
      with_db(function(con) db_get_all_lists(con, include_archived = TRUE), db_path = db_path)
    })

    # Shared renderer for each controlled list table
    render_list_table <- function(list_key) {
      df <- all_lists()[[list_key]]
      if (!isTRUE(input$show_archived)) {
        df <- df[df$is_archived == 0L, , drop = FALSE]
      }

      if (nrow(df) == 0L) {
        return(htmltools::tags$div(class = "apc-empty-inline", "No items in this list."))
      }

      is_flags <- identical(list_key, "flags")
      is_act   <- identical(list_key, "actuaries")

      rows <- lapply(seq_len(nrow(df)), function(i) {
        item_id   <- df$id[[i]]
        item_name <- df$name[[i]]
        archived  <- df$is_archived[[i]] == 1L
        prog_cnt  <- df$usage_count[[i]]
        hist_cnt  <- df$history_count[[i]]
        tot_refs  <- df$total_refs[[i]]
        can_del   <- tot_refs == 0L

        name_cell <- if (is_flags) {
          htmltools::tags$div(
            class = "d-flex align-items-center gap-2",
            flag_chip(item_name, tone = df$tone[[i]], is_archived = archived)
          )
        } else {
          htmltools::tags$span(
            class = if (archived) "text-muted text-decoration-line-through" else "fw-medium text-dark",
            item_name
          )
        }

        usage_text <- if (is_act && hist_cnt > 0L) {
          sprintf("%d programs \u00B7 %d notes/updates", prog_cnt, hist_cnt)
        } else {
          sprintf("%d %s", prog_cnt, if (prog_cnt == 1L) "program" else "programs")
        }

        archive_btn <- if (archived) {
          htmltools::tags$button(
            type = "button",
            class = "btn btn-outline-primary apc-btn-xs apc-list-action-btn",
            `data-action` = "restore",
            `data-item-id` = item_id,
            `data-list-key` = list_key,
            `data-input-id` = ns("item_action"),
            "Restore"
          )
        } else {
          htmltools::tags$button(
            type = "button",
            class = "btn btn-outline-secondary apc-btn-xs apc-list-action-btn",
            `data-action` = "archive",
            `data-item-id` = item_id,
            `data-list-key` = list_key,
            `data-input-id` = ns("item_action"),
            "Archive"
          )
        }

        delete_btn <- htmltools::tags$button(
          type = "button",
          class = paste(
            "btn apc-btn-xs apc-list-action-btn",
            if (can_del) "btn-outline-danger" else "btn-outline-secondary opacity-50"
          ),
          disabled = if (!can_del) "disabled" else NULL,
          title = if (can_del) "Delete permanently (unused)" else "In use \u2014 archive instead",
          `data-action` = "delete",
          `data-item-id` = item_id,
          `data-list-key` = list_key,
          `data-input-id` = ns("item_action"),
          "Delete"
        )

        htmltools::tags$tr(
          htmltools::tags$td(name_cell),
          htmltools::tags$td(
            if (archived) status_badge("Inactive") else status_badge("Active")
          ),
          htmltools::tags$td(class = "apc-tabular text-muted", usage_text),
          htmltools::tags$td(
            class = "text-end",
            htmltools::tags$div(
              class = "apc-list-actions",
              htmltools::tags$button(
                type = "button",
                class = "btn btn-outline-secondary apc-btn-xs apc-list-action-btn",
                `data-action` = "edit",
                `data-item-id` = item_id,
                `data-list-key` = list_key,
                `data-input-id` = ns("item_action"),
                "Edit"
              ),
              archive_btn,
              delete_btn
            )
          )
        )
      })

      htmltools::tags$div(
        class = "apc-table-card",
        htmltools::tags$div(
          class = "apc-table-scroll",
          htmltools::tags$table(
            class = "table apc-table",
            htmltools::tags$thead(
              htmltools::tags$tr(
                htmltools::tags$th(if (is_flags) "Flag Preview" else "Name"),
                htmltools::tags$th("Status"),
                htmltools::tags$th("Usage"),
                htmltools::tags$th(class = "text-end", "Actions")
              )
            ),
            htmltools::tags$tbody(rows)
          )
        )
      )
    }

    output$table_flags          <- shiny::renderUI(render_list_table("flags"))
    output$table_categories     <- shiny::renderUI(render_list_table("categories"))
    output$table_profit_centers <- shiny::renderUI(render_list_table("profit_centers"))
    output$table_actuaries      <- shiny::renderUI(render_list_table("actuaries"))

    # Add Item Handlers (for all 4 controlled lists)
    handle_add <- function(list_key) {
      name_val <- input[[paste0("add_name_", list_key)]]
      tone_val <- if (identical(list_key, "flags")) input$add_tone_flags else "slate"

      res <- tryCatch({
        with_db(function(con) {
          db_add_list_item(con, list_key, name = name_val, tone = tone_val)
        }, db_path = db_path)
      }, error = function(e) e)

      if (inherits(res, "error")) {
        shiny::showNotification(conditionMessage(res), type = "error")
        return()
      }

      shiny::updateTextInput(session, paste0("add_name_", list_key), value = "")
      rv_lists_ver(rv_lists_ver() + 1L)
      shiny::showNotification("Item added.", type = "message")
    }

    shiny::observeEvent(input$add_btn_flags,          handle_add("flags"))
    shiny::observeEvent(input$add_btn_categories,     handle_add("categories"))
    shiny::observeEvent(input$add_btn_profit_centers, handle_add("profit_centers"))
    shiny::observeEvent(input$add_btn_actuaries,      handle_add("actuaries"))

    # Row Action Dispatcher (Edit, Archive, Restore, Delete)
    shiny::observeEvent(input$item_action, {
      evt <- input$item_action
      shiny::req(evt$action, evt$id, evt$list_key)

      list_key <- evt$list_key
      item_id  <- as.integer(evt$id)
      df       <- all_lists()[[list_key]]
      row      <- df[df$id == item_id, , drop = FALSE]
      if (nrow(row) == 0L) return()

      if (evt$action %in% c("archive", "restore")) {
        target_state <- identical(evt$action, "archive")
        res <- tryCatch({
          with_db(function(con) {
            db_set_list_item_archived(con, list_key, item_id, is_archived = target_state)
          }, db_path = db_path)
        }, error = function(e) e)

        if (inherits(res, "error")) {
          shiny::showNotification(conditionMessage(res), type = "error")
          return()
        }

        rv_lists_ver(rv_lists_ver() + 1L)
        rv_programs_ver(rv_programs_ver() + 1L)
        shiny::showNotification(
          if (target_state) "Item archived." else "Item restored.",
          type = "message"
        )
        return()
      }

      if (identical(evt$action, "edit")) {
        rv_modal_target(list(list_key = list_key, id = item_id))
        is_flags <- identical(list_key, "flags")

        shiny::showModal(
          shiny::modalDialog(
            title = paste("Edit", row$name[[1L]]),
            size = "m",
            easyClose = TRUE,
            shiny::textInput(
              ns("edit_item_name"),
              label = "Name *",
              value = row$name[[1L]],
              width = "100%"
            ),
            if (is_flags) {
              shiny::selectInput(
                ns("edit_item_tone"),
                label = "Badge Tone",
                choices = FLAG_TONES,
                selected = row$tone[[1L]],
                selectize = FALSE,
                width = "100%"
              )
            },
            htmltools::tags$p(
              class = "text-muted small mb-0",
              sprintf(
                "Currently linked to %d %s. Renaming updates all references cleanly.",
                row$usage_count[[1L]],
                if (row$usage_count[[1L]] == 1L) "program" else "programs"
              )
            ),
            footer = htmltools::tagList(
              shiny::modalButton("Cancel"),
              shiny::actionButton(ns("confirm_edit_item"), "Save Changes", class = "btn-primary")
            )
          )
        )
        return()
      }

      if (identical(evt$action, "delete")) {
        if (row$total_refs[[1L]] > 0L) {
          shiny::showNotification("Item is in use and cannot be deleted. Archive it instead.", type = "warning")
          return()
        }
        rv_modal_target(list(list_key = list_key, id = item_id))
        shiny::showModal(
          shiny::modalDialog(
            title = "Confirm Permanent Delete",
            size = "s",
            easyClose = TRUE,
            htmltools::tags$p(
              class = "mb-0",
              "Permanently delete ",
              htmltools::tags$strong(row$name[[1L]]),
              "? This item is currently unused."
            ),
            footer = htmltools::tagList(
              shiny::modalButton("Cancel"),
              shiny::actionButton(ns("confirm_delete_item"), "Delete", class = "btn-danger")
            )
          )
        )
      }
    })

    # Confirm Edit Modal Save
    shiny::observeEvent(input$confirm_edit_item, {
      tgt <- rv_modal_target()
      shiny::req(tgt)

      res <- tryCatch({
        with_db(function(con) {
          db_update_list_item(
            con      = con,
            list_key = tgt$list_key,
            id       = tgt$id,
            name     = input$edit_item_name,
            tone     = if (identical(tgt$list_key, "flags")) input$edit_item_tone else NULL
          )
        }, db_path = db_path)
      }, error = function(e) e)

      if (inherits(res, "error")) {
        shiny::showNotification(conditionMessage(res), type = "error")
        return()
      }

      shiny::removeModal()
      rv_lists_ver(rv_lists_ver() + 1L)
      rv_programs_ver(rv_programs_ver() + 1L)
      shiny::showNotification("List item updated.", type = "message")
    })

    # Confirm Delete Modal
    shiny::observeEvent(input$confirm_delete_item, {
      tgt <- rv_modal_target()
      shiny::req(tgt)

      res <- tryCatch({
        with_db(function(con) {
          db_delete_list_item(con, tgt$list_key, tgt$id)
        }, db_path = db_path)
      }, error = function(e) e)

      if (inherits(res, "error")) {
        shiny::showNotification(conditionMessage(res), type = "error")
        return()
      }

      shiny::removeModal()
      rv_lists_ver(rv_lists_ver() + 1L)
      shiny::showNotification("List item deleted.", type = "message")
    })
  })
}
