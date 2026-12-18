# R/mod_programs.R
# Programs tab: collapsible filter sidebar, clickable 4-metric KPI strip,
# native Bootstrap 5 sortable table, and + New Program creation modal.

mod_programs_ui <- function(id) {
  ns <- shiny::NS(id)

  bslib::layout_sidebar(
    fillable = FALSE,
    class = "p-0",
    sidebar = bslib::sidebar(
      width = 285,
      open = "desktop",
      htmltools::tags$div(class = "apc-sidebar-section-title", "Filter Programs"),
      htmltools::tags$div(
        class = "apc-filter-group",
        shiny::textInput(
          ns("search"),
          label = "Search",
          placeholder = "Name, latest update, or notes...",
          width = "100%"
        )
      ),
      htmltools::tags$div(
        class = "apc-filter-group",
        shiny::selectInput(
          ns("status"),
          label = "Status",
          choices = c("Active", "Inactive", "All"),
          selected = "Active",
          selectize = FALSE,
          width = "100%"
        )
      ),
      htmltools::tags$div(
        class = "apc-filter-group",
        shiny::selectizeInput(
          ns("profit_center"),
          label = "Profit Center",
          choices = character(),
          multiple = TRUE,
          width = "100%",
          options = list(placeholder = "All profit centers", plugins = list("remove_button"))
        )
      ),
      htmltools::tags$div(
        class = "apc-filter-group",
        shiny::selectizeInput(
          ns("actuary"),
          label = "Assigned Actuary",
          choices = character(),
          multiple = TRUE,
          width = "100%",
          options = list(placeholder = "All actuaries", plugins = list("remove_button"))
        )
      ),
      htmltools::tags$div(
        class = "apc-filter-group",
        shiny::selectizeInput(
          ns("category"),
          label = "Category",
          choices = character(),
          multiple = TRUE,
          width = "100%",
          options = list(placeholder = "All categories", plugins = list("remove_button"))
        )
      ),
      htmltools::tags$div(
        class = "apc-filter-group",
        shiny::selectizeInput(
          ns("health"),
          label = "Program Health",
          choices = HEALTH_LEVELS,
          multiple = TRUE,
          width = "100%",
          options = list(placeholder = "All health levels", plugins = list("remove_button"))
        )
      ),
      htmltools::tags$div(
        class = "apc-filter-group",
        htmltools::tags$div(
          class = "apc-flag-mode-row",
          htmltools::tags$label(class = "control-label", `for` = ns("flags"), "Flags"),
          shiny::radioButtons(
            ns("flag_mode"),
            label = NULL,
            choices = c("Any" = "any", "All" = "all"),
            selected = "any",
            inline = TRUE
          )
        ),
        shiny::selectizeInput(
          ns("flags"),
          label = NULL,
          choices = character(),
          multiple = TRUE,
          width = "100%",
          options = list(placeholder = "Filter by flags...", plugins = list("remove_button"))
        )
      ),
      shiny::actionButton(
        ns("reset_filters"),
        label = "Reset Filters",
        icon = fontawesome::fa("rotate-left", a11y = "deco"),
        class = "btn-outline-secondary btn-sm w-100 mt-1"
      )
    ),
    htmltools::tags$div(
      class = "p-3 p-lg-4",
      shiny::uiOutput(ns("kpi_bar")),
      htmltools::tags$div(
        class = "apc-toolbar",
        shiny::uiOutput(ns("toolbar_left")),
        shiny::actionButton(
          ns("new_program_btn"),
          label = "New Program",
          icon = fontawesome::fa("plus", a11y = "deco"),
          class = "btn-primary btn-sm"
        )
      ),
      shiny::uiOutput(ns("program_table"))
    )
  )
}

mod_programs_server <- function(
  id,
  db_path,
  rv_programs_ver,
  rv_lists_ver,
  rv_selected_program_id,
  acting_actuary_id,
  open_drawer_fn
) {
  shiny::moduleServer(id, function(input, output, session) {
    ns <- session$ns

    rv_sort <- shiny::reactiveVal(list(col = "name", dir = "asc"))
    rv_kpi  <- shiny::reactiveVal(NULL)

    all_programs <- shiny::reactive({
      rv_programs_ver()
      with_db(db_get_programs_overview, db_path = db_path)
    })

    all_lists <- shiny::reactive({
      rv_lists_ver()
      with_db(function(con) db_get_all_lists(con, include_archived = TRUE), db_path = db_path)
    })

    # Sync sidebar filter choices whenever controlled lists change
    shiny::observe({
      lists <- all_lists()
      filter_choices <- function(df) {
        keep <- (df$is_archived == 0L) | (df$usage_count > 0L)
        sub_df <- df[keep, , drop = FALSE]
        if (nrow(sub_df) == 0L) return(character())
        base_labels <- if ("business_code" %in% names(sub_df)) {
          format_profit_center(sub_df$name, sub_df$business_code)
        } else {
          sub_df$name
        }
        labels <- ifelse(sub_df$is_archived == 1L, paste0(base_labels, " (Archived)"), base_labels)
        stats::setNames(as.character(sub_df$id), labels)
      }

      pc_ch  <- filter_choices(lists$profit_centers)
      act_ch <- filter_choices(lists$actuaries)
      cat_ch <- filter_choices(lists$categories)
      flg_ch <- filter_choices(lists$flags)

      shiny::updateSelectizeInput(
        session, "profit_center",
        choices = pc_ch,
        selected = intersect(shiny::isolate(input$profit_center), unname(pc_ch))
      )
      shiny::updateSelectizeInput(
        session, "actuary",
        choices = act_ch,
        selected = intersect(shiny::isolate(input$actuary), unname(act_ch))
      )
      shiny::updateSelectizeInput(
        session, "category",
        choices = cat_ch,
        selected = intersect(shiny::isolate(input$category), unname(cat_ch))
      )
      shiny::updateSelectizeInput(
        session, "flags",
        choices = flg_ch,
        selected = intersect(shiny::isolate(input$flags), unname(flg_ch))
      )
    })

    # Clear KPI quick-filter if user explicitly switches Status away from Active
    shiny::observeEvent(input$status, {
      if (!identical(input$status, "Active") && !is.null(rv_kpi())) {
        rv_kpi(NULL)
      }
    }, ignoreInit = TRUE)

    # KPI click quick-filter toggle
    shiny::observeEvent(input$kpi_clicked, {
      key <- input$kpi_clicked$key
      if (is.null(key)) return()

      if (identical(key, "active")) {
        rv_kpi(NULL)
        shiny::updateSelectInput(session, "status", selected = "Active")
        return()
      }

      if (identical(rv_kpi(), key)) {
        rv_kpi(NULL)
      } else {
        rv_kpi(key)
        shiny::updateSelectInput(session, "status", selected = "Active")
      }
    })

    reset_all_filters <- function() {
      shiny::updateTextInput(session, "search", value = "")
      shiny::updateSelectInput(session, "status", selected = "Active")
      shiny::updateSelectizeInput(session, "profit_center", selected = character())
      shiny::updateSelectizeInput(session, "actuary", selected = character())
      shiny::updateSelectizeInput(session, "category", selected = character())
      shiny::updateSelectizeInput(session, "health", selected = character())
      shiny::updateSelectizeInput(session, "flags", selected = character())
      shiny::updateRadioButtons(session, "flag_mode", selected = "any")
      rv_kpi(NULL)
    }

    shiny::observeEvent(input$reset_filters, reset_all_filters())
    shiny::observeEvent(input$empty_reset_btn, reset_all_filters())
    shiny::observeEvent(input$clear_kpi_btn, rv_kpi(NULL))

    # Sort header clicks
    shiny::observeEvent(input$sort_clicked, {
      col <- input$sort_clicked$col
      if (is.null(col) || !nzchar(col)) return()
      cur <- rv_sort()
      if (identical(cur$col, col)) {
        next_dir <- if (identical(cur$dir, "asc")) "desc" else "asc"
        rv_sort(list(col = col, dir = next_dir))
      } else {
        default_dir <- if (col %in% c("latest_update", "flags")) "desc" else "asc"
        rv_sort(list(col = col, dir = default_dir))
      }
    })

    # Row selection -> open slide-over drawer
    shiny::observeEvent(input$row_clicked, {
      pid <- parse_program_id(input$row_clicked$program_id)
      if (is.na(pid)) return()
      rv_selected_program_id(pid)
      open_drawer_fn()
    })

    # Filtered & sorted table dataset
    filtered_programs <- shiny::reactive({
      df <- all_programs()
      if (nrow(df) == 0L) return(df)

      # 1. Operational Status filter
      kpi <- rv_kpi()
      st_filter <- if (!is.null(kpi)) "Active" else (input$status %||% "Active")
      if (st_filter %in% STATUS_LEVELS) {
        df <- df[df$status == st_filter, , drop = FALSE]
      }

      # 2. KPI Quick-Filter
      if (identical(kpi, "low_health")) {
        df <- df[df$program_health == "Low", , drop = FALSE]
      } else if (identical(kpi, "flagged")) {
        df <- df[df$flag_count >= 1L, , drop = FALSE]
      } else if (identical(kpi, "stale")) {
        df <- df[df$is_stale, , drop = FALSE]
      }

      # 3. Attribute filters
      if (length(input$profit_center) > 0L) {
        df <- df[df$profit_center_id %in% as.integer(input$profit_center), , drop = FALSE]
      }
      if (length(input$actuary) > 0L) {
        df <- df[df$assigned_actuary_id %in% as.integer(input$actuary), , drop = FALSE]
      }
      if (length(input$category) > 0L) {
        df <- df[df$category_id %in% as.integer(input$category), , drop = FALSE]
      }
      if (length(input$health) > 0L) {
        df <- df[df$program_health %in% input$health, , drop = FALSE]
      }

      # 4. Multi-select Flags filter (Any vs All)
      if (length(input$flags) > 0L && nrow(df) > 0L) {
        sel_fids <- as.integer(input$flags)
        mode <- input$flag_mode %||% "any"
        match_fn <- if (identical(mode, "all")) {
          function(fids) all(sel_fids %in% fids)
        } else {
          function(fids) any(sel_fids %in% fids)
        }
        keep <- vapply(df$flag_ids, match_fn, logical(1L))
        df <- df[keep, , drop = FALSE]
      }

      # 5. Free-text search: Program Name, Profit Center code, latest status update, knowledge notes
      #    (EXPLICITLY excludes program_id per specification)
      q <- stringr::str_trim(as.character(input$search %||% ""))
      if (nzchar(q) && nrow(df) > 0L) {
        q_low <- tolower(q)
        hay_name <- tolower(df$name)
        hay_pc   <- tolower(ifelse(is.na(df$profit_center_code), "", df$profit_center_code))
        hay_upd  <- tolower(ifelse(is.na(df$latest_update_body), "", df$latest_update_body))
        hay_note <- tolower(ifelse(is.na(df$knowledge_md), "", df$knowledge_md))
        keep <- grepl(q_low, hay_name, fixed = TRUE) |
          grepl(q_low, hay_pc, fixed = TRUE) |
          grepl(q_low, hay_upd, fixed = TRUE) |
          grepl(q_low, hay_note, fixed = TRUE)
        df <- df[keep, , drop = FALSE]
      }

      if (nrow(df) <= 1L) return(df)

      # 6. Column Sorting
      s <- rv_sort()
      is_desc <- identical(s$dir, "desc")

      ord <- switch(
        s$col,
        name          = order(tolower(df$name), decreasing = is_desc),
        profit_center = order(df$profit_center_code, tolower(df$profit_center_name), tolower(df$name), decreasing = is_desc),
        actuary       = order(tolower(df$assigned_actuary_name), tolower(df$name), decreasing = is_desc),
        category      = order(tolower(df$category_name), tolower(df$name), decreasing = is_desc),
        health        = {
          rank_map <- c("Low" = 1L, "Medium" = 2L, "High" = 3L)
          order(unname(rank_map[df$program_health]), tolower(df$name), decreasing = is_desc)
        },
        flags         = order(df$flag_count, tolower(df$name), decreasing = is_desc),
        latest_update = {
          ts_key <- ifelse(is.na(df$latest_update_at), "", df$latest_update_at)
          order(ts_key, tolower(df$name), decreasing = is_desc)
        },
        order(tolower(df$name))
      )

      df[ord, , drop = FALSE]
    })

    # 4-Metric Clickable Summary Strip (anchored to Active portfolio)
    output$kpi_bar <- shiny::renderUI({
      df <- all_programs()
      active_df <- df[df$status == "Active", , drop = FALSE]
      n_active  <- nrow(active_df)
      n_low     <- sum(active_df$program_health == "Low")
      n_flagged <- sum(active_df$flag_count >= 1L)
      n_stale   <- sum(active_df$is_stale)

      kpi_now <- rv_kpi()
      st_now  <- input$status %||% "Active"

      make_kpi <- function(key, label, value, sub, dot_cls, is_active) {
        htmltools::tags$button(
          type = "button",
          class = paste("apc-kpi-card", if (isTRUE(is_active)) "is-active" else ""),
          `data-kpi-key` = key,
          `data-input-id` = ns("kpi_clicked"),
          htmltools::tags$div(
            class = "apc-kpi-top",
            htmltools::tags$span(label),
            htmltools::tags$span(class = paste("apc-kpi-dot", dot_cls))
          ),
          htmltools::tags$div(class = "apc-kpi-value", value),
          htmltools::tags$div(class = "apc-kpi-sub", sub)
        )
      }

      htmltools::tags$div(
        class = "apc-kpi-grid",
        make_kpi(
          "active", "Active Programs", n_active,
          paste0(nrow(df) - n_active, " inactive in catalog"),
          "dot-navy",
          is.null(kpi_now) && identical(st_now, "Active")
        ),
        make_kpi(
          "low_health", "Low Health", n_low,
          "Active programs needing attention",
          "dot-red",
          identical(kpi_now, "low_health")
        ),
        make_kpi(
          "flagged", "Flagged", n_flagged,
          "Active programs with 1+ flags",
          "dot-slate",
          identical(kpi_now, "flagged")
        ),
        make_kpi(
          "stale", "Stale > 30d", n_stale,
          "No update in past 30 days",
          "dot-amber",
          identical(kpi_now, "stale")
        )
      )
    })

    # Toolbar summary & active KPI pill
    output$toolbar_left <- shiny::renderUI({
      shown <- nrow(filtered_programs())
      total <- nrow(all_programs())
      kpi   <- rv_kpi()

      kpi_labels <- c(
        low_health = "Quick filter: Low Health",
        flagged    = "Quick filter: Flagged",
        stale      = "Quick filter: Stale > 30d"
      )

      htmltools::tags$div(
        class = "apc-toolbar-left",
        htmltools::tags$span(
          class = "apc-result-count",
          sprintf("Showing %d of %d %s", shown, total, if (total == 1L) "program" else "programs")
        ),
        if (!is.null(kpi) && kpi %in% names(kpi_labels)) {
          htmltools::tags$span(
            class = "apc-quick-chip",
            kpi_labels[[kpi]],
            shiny::actionLink(
              ns("clear_kpi_btn"),
              label = fontawesome::fa("xmark", a11y = "deco"),
              class = "text-decoration-none text-reset ms-1",
              title = "Clear quick filter"
            )
          )
        }
      )
    })

    # Native Bootstrap 5 Program Table (ProgramId intentionally excluded)
    output$program_table <- shiny::renderUI({
      df <- filtered_programs()
      s  <- rv_sort()
      sel_pid <- rv_selected_program_id()

      if (nrow(df) == 0L) {
        return(
          htmltools::tags$div(
            class = "apc-table-card apc-empty-table",
            htmltools::tags$h6("No programs match your current filters"),
            htmltools::tags$p(
              class = "mb-2 small",
              "Try broadening your search terms or clearing active filters."
            ),
            shiny::actionButton(
              ns("empty_reset_btn"),
              label = "Reset Filters",
              class = "btn-outline-secondary btn-sm"
            )
          )
        )
      }

      make_th <- function(label, col_key) {
        htmltools::tags$th(
          class = "apc-sortable-th",
          `data-sort-col` = col_key,
          `data-input-id` = ns("sort_clicked"),
          label,
          sort_icon_tag(col_key, s$col, s$dir)
        )
      }

      rows <- lapply(seq_len(nrow(df)), function(i) {
        pid <- as.integer(df$program_id[[i]])
        is_sel <- identical(pid, parse_program_id(sel_pid))
        upd_body <- df$latest_update_body[[i]]
        upd_at   <- df$latest_update_at[[i]]
        stale    <- isTRUE(df$is_stale[[i]]) && identical(df$status[[i]], "Active")

        latest_cell <- if (is.na(upd_body) || !nzchar(upd_body)) {
          htmltools::tags$div(
            class = "apc-latest-cell",
            htmltools::tags$div(class = "text-muted fst-italic small", "No status updates yet"),
            if (stale) {
              htmltools::tags$div(
                class = "apc-latest-meta",
                htmltools::tags$span(class = "apc-stale-tag", "Needs initial update")
              )
            }
          )
        } else {
          htmltools::tags$div(
            class = "apc-latest-cell",
            htmltools::tags$div(class = "apc-latest-snippet", title = upd_body, upd_body),
            htmltools::tags$div(
              class = "apc-latest-meta",
              htmltools::tags$span(format_date_short(upd_at)),
              htmltools::tags$span("\u00B7"),
              htmltools::tags$span(
                class = if (stale) "apc-stale-tag" else "",
                format_relative_age(upd_at)
              )
            )
          )
        }

        htmltools::tags$tr(
          class = paste("apc-row-selectable", if (is_sel) "is-selected" else ""),
          `data-program-id` = pid,
          `data-input-id` = ns("row_clicked"),
          htmltools::tags$td(
            htmltools::tags$div(
              class = "apc-prog-name-cell",
              htmltools::tags$span(df$name[[i]]),
              if (identical(df$status[[i]], "Inactive")) status_badge("Inactive")
            )
          ),
          htmltools::tags$td(
            htmltools::tags$span(class = "apc-pc-code", df$profit_center_code[[i]]),
            htmltools::tags$span(class = "apc-pc-sep", " - "),
            htmltools::tags$span(df$profit_center_name[[i]])
          ),
          htmltools::tags$td(df$assigned_actuary_name[[i]]),
          htmltools::tags$td(
            category_chip(df$category_name[[i]], tone = df$category_tone[[i]])
          ),
          htmltools::tags$td(health_pill(df$program_health[[i]])),
          htmltools::tags$td(flag_chips_inline(df$flags[[i]], max_show = 3L)),
          htmltools::tags$td(latest_cell)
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
                make_th("Program Name", "name"),
                make_th("Profit Center", "profit_center"),
                make_th("Assigned Actuary", "actuary"),
                make_th("Category", "category"),
                make_th("Health", "health"),
                make_th("Flags", "flags"),
                make_th("Latest Update", "latest_update")
              )
            ),
            htmltools::tags$tbody(rows)
          )
        )
      )
    })

    # + New Program Modal ---------------------------------------------------
    shiny::observeEvent(input$new_program_btn, {
      lists <- all_lists()
      pc_ch  <- build_picker_choices(lists$profit_centers)
      act_ch <- build_picker_choices(lists$actuaries)
      cat_ch <- build_picker_choices(lists$categories)
      flg_ch <- build_picker_choices(lists$flags)

      default_act <- as.character(acting_actuary_id() %||% "")
      if (!(default_act %in% unname(act_ch)) && length(act_ch) > 0L) {
        default_act <- unname(act_ch[[1L]])
      }

      shiny::showModal(
        shiny::modalDialog(
          title = htmltools::tags$span(
            fontawesome::fa("plus-circle", a11y = "deco"),
            " New Insurance Program"
          ),
          size = "l",
          easyClose = FALSE,
          shiny::textInput(
            ns("new_name"), "Program Name *",
            placeholder = "e.g., Midwest Commercial Umbrella",
            width = "100%"
          ),
          bslib::layout_columns(
            col_widths = c(4, 4, 4),
            shiny::selectInput(ns("new_pc"), "Profit Center *", choices = pc_ch, width = "100%"),
            shiny::selectInput(
              ns("new_actuary"), "Assigned Actuary *",
              choices = act_ch, selected = default_act, width = "100%"
            ),
            shiny::selectInput(ns("new_category"), "Category *", choices = cat_ch, width = "100%")
          ),
          bslib::layout_columns(
            col_widths = c(4, 4, 4),
            shiny::selectInput(
              ns("new_status"), "Status",
              choices = STATUS_LEVELS, selected = "Active", selectize = FALSE, width = "100%"
            ),
            shiny::selectInput(
              ns("new_health"), "Program Health",
              choices = HEALTH_LEVELS, selected = "High", selectize = FALSE, width = "100%"
            ),
            shiny::selectizeInput(
              ns("new_flags"), "Flags",
              choices = flg_ch, multiple = TRUE, width = "100%",
              options = list(placeholder = "Optional flags...", plugins = list("remove_button"))
            )
          ),
          shiny::textAreaInput(
            ns("new_initial_update"),
            label = "Initial Status Update (Optional)",
            rows = 3,
            width = "100%",
            placeholder = "Optional onboarding note recorded as the first dated status update..."
          ),
          footer = htmltools::tagList(
            shiny::modalButton("Cancel"),
            shiny::actionButton(
              ns("confirm_create_program"),
              label = "Create Program",
              class = "btn-primary"
            )
          )
        )
      )
    })

    shiny::observeEvent(input$confirm_create_program, {
      res <- tryCatch({
        with_db(function(con) {
          db_create_program(
            con                 = con,
            name                = input$new_name,
            profit_center_id    = input$new_pc,
            assigned_actuary_id = input$new_actuary,
            category_id         = input$new_category,
            status              = input$new_status,
            program_health      = input$new_health,
            flag_ids            = input$new_flags,
            initial_update      = input$new_initial_update,
            author_id           = acting_actuary_id()
          )
        }, db_path = db_path)
      }, error = function(e) e)

      if (inherits(res, "error")) {
        shiny::showNotification(conditionMessage(res), type = "error")
        return()
      }

      shiny::removeModal()
      rv_programs_ver(rv_programs_ver() + 1L)
      rv_lists_ver(rv_lists_ver() + 1L)
      rv_selected_program_id(res)
      open_drawer_fn()
      shiny::showNotification("Program created.", type = "message")
    })
  })
}
