# R/mod_manage_lists.R
# Manage Lists tab: admin CRUD for Flags (with tone), Categories (with tone),
# Profit Centers (with unique 3-digit business code), and Assigned Actuaries
# with FK-safe rename, soft-archive/restore, and guarded delete.

mod_manage_lists_ui <- function(id) {
  ns <- shiny::NS(id)

  make_code_input <- function(input_id, label = "Business Code *", value = "", placeholder = "e.g., 101") {
    el <- shiny::textInput(
      input_id,
      label = label,
      value = value,
      placeholder = placeholder,
      width = "100%"
    )
    htmltools::tagQuery(el)$
      find("input")$
      addAttrs(maxlength = "3", inputmode = "numeric", pattern = "[0-9]{3}")$
      addClass("apc-mono")$
      allTags()
  }

  make_add_bar <- function(list_key, placeholder, include_tone = FALSE, include_code = FALSE) {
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
      if (isTRUE(include_code)) {
        htmltools::tags$div(
          style = "width: 145px;",
          make_code_input(ns("add_code_profit_centers"))
        )
      },
      if (isTRUE(include_tone)) {
        htmltools::tags$div(
          style = "min-width: 155px;",
          shiny::selectInput(
            ns(paste0("add_tone_", list_key)),
            label = "Label Color",
            choices = BADGE_TONES,
            selected = if (identical(list_key, "flags")) "navy" else "sky",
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
        htmltools::tags$h5(class = "mb-1 fw-bold", "Manage Lists"),
        htmltools::tags$p(
          class = "text-muted small mb-0",
          "Renaming an item updates it across all programs automatically. Archive items in use to hide them from new dropdowns while keeping existing programs and history intact."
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
        make_add_bar("categories", "e.g., Cyber, Marine, Aviation", include_tone = TRUE),
        shiny::uiOutput(ns("table_categories"))
      ),
      bslib::nav_panel(
        title = "Profit Centers",
        value = "profit_centers",
        make_add_bar("profit_centers", "e.g., Specialty Programs, Personal Lines", include_code = TRUE),
        shiny::uiOutput(ns("table_profit_centers"))
      ),
      bslib::nav_panel(
        title = "Assigned Actuaries",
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

    # Live preview badge inside the Edit modal for Flags and Categories
    output$edit_tone_preview <- shiny::renderUI({
      tgt <- rv_modal_target()
      shiny::req(tgt, tgt$list_key %in% c("flags", "categories"))
      lbl <- stringr::str_squish(as.character(input$edit_item_name %||% ""))
      if (!nzchar(lbl)) lbl <- "Preview"
      tone <- as.character(input$edit_item_tone %||% "slate")
      chip <- if (identical(tgt$list_key, "flags")) {
        flag_chip(lbl, tone = tone)
      } else {
        category_chip(lbl, tone = tone)
      }
      htmltools::tags$div(
        class = "d-flex align-items-center gap-2 mb-3",
        htmltools::tags$span(class = "text-muted small", "Preview:"),
        chip
      )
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
      is_cats  <- identical(list_key, "categories")
      is_pc    <- identical(list_key, "profit_centers")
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
        } else if (is_cats) {
          htmltools::tags$div(
            class = "d-flex align-items-center gap-2",
            category_chip(item_name, tone = df$tone[[i]], is_archived = archived)
          )
        } else {
          htmltools::tags$span(
            class = if (archived) "text-muted text-decoration-line-through" else "fw-medium text-body",
            item_name
          )
        }

        prog_lbl <- sprintf("%d %s", prog_cnt, if (prog_cnt == 1L) "program" else "programs")
        usage_text <- if (is_act && hist_cnt > 0L) {
          sprintf("%s \u00B7 %d %s", prog_lbl, hist_cnt, if (hist_cnt == 1L) "note/update" else "notes/updates")
        } else {
          prog_lbl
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

        cells <- list(
          if (is_pc) {
            htmltools::tags$td(
              htmltools::tags$span(
                class = paste("apc-code-pill", if (archived) "opacity-50" else ""),
                df$business_code[[i]]
              )
            )
          },
          htmltools::tags$td(name_cell),
          htmltools::tags$td(
            if (archived) status_badge("Archived") else status_badge("Active")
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

        htmltools::tags$tr(cells)
      })

      first_header <- if (is_flags) {
        "Flag Preview"
      } else if (is_cats) {
        "Category Preview"
      } else {
        "Name"
      }

      header_cells <- list(
        if (is_pc) htmltools::tags$th("Code", style = "width: 96px;"),
        htmltools::tags$th(first_header),
        htmltools::tags$th("Status"),
        htmltools::tags$th("Usage"),
        htmltools::tags$th(class = "text-end", "Actions")
      )

      htmltools::tags$div(
        class = "apc-table-card",
        htmltools::tags$div(
          class = "apc-table-scroll",
          htmltools::tags$table(
            class = "table apc-table",
            htmltools::tags$thead(
              htmltools::tags$tr(header_cells)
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
      tone_val <- if (list_key %in% c("flags", "categories")) {
        input[[paste0("add_tone_", list_key)]]
      } else {
        "slate"
      }
      code_val <- if (identical(list_key, "profit_centers")) {
        input$add_code_profit_centers
      } else {
        NULL
      }

      res <- tryCatch({
        with_db(function(con) {
          db_add_list_item(
            con           = con,
            list_key      = list_key,
            name          = name_val,
            tone          = tone_val,
            business_code = code_val
          )
        }, db_path = db_path)
      }, error = function(e) e)

      if (inherits(res, "error")) {
        shiny::showNotification(conditionMessage(res), type = "error")
        return()
      }

      shiny::updateTextInput(session, paste0("add_name_", list_key), value = "")
      if (identical(list_key, "profit_centers")) {
        shiny::updateTextInput(session, "add_code_profit_centers", value = "")
      }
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
        has_tone <- list_key %in% c("flags", "categories")
        is_pc    <- identical(list_key, "profit_centers")

        code_input <- if (is_pc) {
          el <- shiny::textInput(
            ns("edit_item_code"),
            label = "Business Code (3 digits) *",
            value = row$business_code[[1L]],
            placeholder = "e.g., 101",
            width = "100%"
          )
          htmltools::tagQuery(el)$
            find("input")$
            addAttrs(maxlength = "3", inputmode = "numeric", pattern = "[0-9]{3}")$
            addClass("apc-mono")$
            allTags()
        }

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
            code_input,
            if (has_tone) {
              htmltools::tagList(
                shiny::selectInput(
                  ns("edit_item_tone"),
                  label = "Label Color",
                  choices = BADGE_TONES,
                  selected = row$tone[[1L]],
                  selectize = FALSE,
                  width = "100%"
                ),
                shiny::uiOutput(ns("edit_tone_preview"))
              )
            },
            htmltools::tags$p(
              class = "text-muted small mb-0",
              sprintf(
                "Currently assigned to %d %s. Changes update automatically across all programs and historical records.",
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
            con           = con,
            list_key      = tgt$list_key,
            id            = tgt$id,
            name          = input$edit_item_name,
            tone          = if (tgt$list_key %in% c("flags", "categories")) input$edit_item_tone else NULL,
            business_code = if (identical(tgt$list_key, "profit_centers")) input$edit_item_code else NULL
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
