# app.R
# Actuarial Program Catalog — Shiny Prototype

library(shiny)
library(bslib)
library(sass)
library(htmltools)
library(fontawesome)
library(commonmark)
library(DBI)
library(RSQLite)
library(dplyr)
library(tibble)
library(purrr)
library(stringr)
library(tidyr)
library(glue)
library(lubridate)

source(file.path("R", "db.R"))
source(file.path("R", "seed.R"))
source(file.path("R", "ui_helpers.R"))
source(file.path("R", "mod_programs.R"))
source(file.path("R", "mod_program_drawer.R"))
source(file.path("R", "mod_manage_lists.R"))

# Initialize local SQLite database and seed realistic data on first launch
db_init(DB_PATH)
db_seed_if_empty(DB_PATH)

initial_actuaries <- with_db(function(con) {
  acts <- db_get_list(con, "actuaries", include_archived = FALSE)
  stats::setNames(as.character(acts$id), acts$name)
}, db_path = DB_PATH)

app_theme <- bslib::bs_theme(
  version   = 5,
  preset    = "shiny",
  bg        = "#F8FAFC",
  fg        = "#0F172A",
  primary   = "#1E3A5F",
  secondary = "#475569",
  success   = "#065F46",
  warning   = "#92400E",
  danger    = "#991B1B"
) |>
  bslib::bs_add_rules(sass::sass_file(file.path("www", "custom.scss")))

ui <- bslib::page_navbar(
  id           = "main_nav",
  title        = htmltools::tags$span(
    fontawesome::fa("shield-halved", a11y = "deco"),
    "Program Catalog"
  ),
  window_title = "Actuarial Program Catalog",
  theme        = app_theme,
  fillable     = FALSE,
  header       = htmltools::tags$head(
    htmltools::tags$script(src = "app.js")
  ),
  footer       = mod_program_drawer_ui("drawer"),
  bslib::nav_panel(
    title = "Programs",
    value = "programs",
    icon  = fontawesome::fa("table-list", a11y = "deco"),
    mod_programs_ui("programs")
  ),
  bslib::nav_panel(
    title = "Manage Lists",
    value = "manage_lists",
    icon  = fontawesome::fa("sliders", a11y = "deco"),
    mod_manage_lists_ui("manage_lists")
  ),
  bslib::nav_spacer(),
  bslib::nav_item(
    htmltools::tags$div(
      class = "apc-acting-as",
      htmltools::tags$span(class = "apc-acting-label", "Acting as"),
      shiny::selectInput(
        "acting_actuary",
        label     = NULL,
        choices   = initial_actuaries,
        selected  = if (length(initial_actuaries) > 0L) unname(initial_actuaries[[1L]]) else NULL,
        selectize = FALSE
      )
    )
  )
)

server <- function(input, output, session) {
  rv_programs_ver        <- shiny::reactiveVal(0L)
  rv_lists_ver           <- shiny::reactiveVal(0L)
  rv_selected_program_id <- shiny::reactiveVal(NULL)

  # Keep navbar "Acting as" dropdown synced with active actuaries
  shiny::observeEvent(rv_lists_ver(), {
    acts <- with_db(function(con) db_get_list(con, "actuaries", include_archived = FALSE), db_path = DB_PATH)
    ch <- stats::setNames(as.character(acts$id), acts$name)
    cur <- shiny::isolate(input$acting_actuary)
    sel <- if (!is.null(cur) && cur %in% unname(ch)) cur else if (length(ch) > 0L) unname(ch[[1L]]) else NULL
    shiny::updateSelectInput(session, "acting_actuary", choices = ch, selected = sel)
  }, ignoreInit = TRUE)

  acting_actuary_id <- shiny::reactive({
    suppressWarnings(as.integer(input$acting_actuary))
  })

  open_drawer <- function() {
    session$sendCustomMessage("apc-offcanvas", list(id = "program_detail_offcanvas", action = "show"))
  }

  # Clear table row selection highlight when offcanvas drawer closes
  shiny::observeEvent(input$drawer_hidden_event, {
    rv_selected_program_id(NULL)
  })

  mod_programs_server(
    id                     = "programs",
    db_path                = DB_PATH,
    rv_programs_ver        = rv_programs_ver,
    rv_lists_ver           = rv_lists_ver,
    rv_selected_program_id = rv_selected_program_id,
    acting_actuary_id      = acting_actuary_id,
    open_drawer_fn         = open_drawer
  )

  mod_program_drawer_server(
    id                     = "drawer",
    db_path                = DB_PATH,
    rv_programs_ver        = rv_programs_ver,
    rv_lists_ver           = rv_lists_ver,
    rv_selected_program_id = rv_selected_program_id,
    acting_actuary_id      = acting_actuary_id
  )

  mod_manage_lists_server(
    id              = "manage_lists",
    db_path         = DB_PATH,
    rv_programs_ver = rv_programs_ver,
    rv_lists_ver    = rv_lists_ver
  )
}

shiny::shinyApp(ui = ui, server = server)
