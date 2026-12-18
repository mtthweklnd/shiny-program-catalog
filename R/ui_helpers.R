# R/ui_helpers.R
# Reusable htmltools UI builders for badges, chips, dates, pickers, and safe Markdown.

health_pill <- function(level) {
  lvl <- as.character(level %||% "High")
  cls <- switch(
    lvl,
    "High"   = "apc-health-high",
    "Medium" = "apc-health-medium",
    "Low"    = "apc-health-low",
    "apc-health-high"
  )
  htmltools::tags$span(
    class = paste("apc-pill", cls),
    htmltools::tags$span(class = "apc-pill-dot"),
    lvl
  )
}

status_badge <- function(status) {
  st <- as.character(status %||% "Active")
  cls <- if (st == "Active") "apc-status-active" else "apc-status-inactive"
  htmltools::tags$span(class = paste("apc-status-badge", cls), st)
}

format_profit_center <- function(name, business_code = NULL) {
  nm <- as.character(name %||% "")
  if (is.null(business_code) || length(business_code) == 0L) {
    return(nm)
  }
  cd <- as.character(business_code)
  ifelse(!is.na(cd) & nzchar(cd), paste0(cd, " - ", nm), nm)
}

category_chip <- function(name, tone = "slate", is_archived = 0L) {
  clean_tone <- if (!is.null(tone) && !is.na(tone) && tone %in% unname(BADGE_TONES)) tone else "slate"
  archived_cls <- if (isTRUE(as.logical(is_archived))) " is-archived" else ""
  label <- if (isTRUE(as.logical(is_archived))) paste0(name, " (Archived)") else name
  htmltools::tags$span(
    class = paste0("apc-category-chip apc-tone-", clean_tone, archived_cls),
    label
  )
}

flag_chip <- function(name, tone = "slate", is_archived = 0L) {
  clean_tone <- if (!is.null(tone) && !is.na(tone) && tone %in% unname(BADGE_TONES)) tone else "slate"
  archived_cls <- if (isTRUE(as.logical(is_archived))) " is-archived" else ""
  label <- if (isTRUE(as.logical(is_archived))) paste0(name, " (Archived)") else name
  htmltools::tags$span(
    class = paste0("apc-flag-chip apc-tone-", clean_tone, archived_cls),
    label
  )
}

flag_chips_inline <- function(flags_df, max_show = 3L) {
  if (is.null(flags_df) || nrow(flags_df) == 0L) {
    return(htmltools::tags$span(class = "apc-muted-dash", "\u2014"))
  }

  n <- nrow(flags_df)
  show_n <- min(n, max_show)
  chips <- lapply(seq_len(show_n), function(i) {
    flag_chip(
      name = flags_df$flag_name[[i]],
      tone = flags_df$tone[[i]],
      is_archived = flags_df$is_archived[[i]]
    )
  })

  if (n > max_show) {
    extra_names <- paste(flags_df$flag_name[(max_show + 1L):n], collapse = ", ")
    chips <- c(
      chips,
      list(htmltools::tags$span(
        class = "apc-flag-overflow",
        title = extra_names,
        paste0("+", n - max_show)
      ))
    )
  }

  htmltools::tags$div(class = "apc-flag-list", chips)
}

health_transition_badge <- function(health_before, health_after) {
  if (is.na(health_before) || is.na(health_after) || !nzchar(health_before) || !nzchar(health_after)) {
    return(NULL)
  }
  htmltools::tags$span(
    class = "apc-health-transition",
    health_pill(health_before),
    htmltools::tags$span(class = "apc-transition-arrow", "\u2192"),
    health_pill(health_after)
  )
}

format_date_short <- function(iso_ts) {
  if (is.null(iso_ts) || length(iso_ts) == 0L || is.na(iso_ts) || !nzchar(iso_ts)) {
    return(NULL)
  }
  parsed <- suppressWarnings(lubridate::ymd_hms(iso_ts, tz = "UTC"))
  if (is.na(parsed)) return(as.character(iso_ts))
  format(parsed, "%Y-%m-%d")
}

format_datetime_display <- function(iso_ts) {
  if (is.null(iso_ts) || length(iso_ts) == 0L || is.na(iso_ts) || !nzchar(iso_ts)) {
    return(NULL)
  }
  parsed <- suppressWarnings(lubridate::ymd_hms(iso_ts, tz = "UTC"))
  if (is.na(parsed)) return(as.character(iso_ts))
  format(parsed, "%b %d, %Y \u00B7 %H:%M UTC")
}

format_relative_age <- function(iso_ts) {
  if (is.null(iso_ts) || length(iso_ts) == 0L || is.na(iso_ts) || !nzchar(iso_ts)) {
    return("No updates")
  }
  parsed <- suppressWarnings(lubridate::ymd_hms(iso_ts, tz = "UTC"))
  if (is.na(parsed)) return("")
  diff_days <- as.numeric(difftime(Sys.time(), parsed, units = "days"))
  if (diff_days < 1) {
    hrs <- max(1L, as.integer(round(diff_days * 24)))
    if (diff_days * 24 < 1) return("Just now")
    return(paste0(hrs, "h ago"))
  }
  days_int <- as.integer(floor(diff_days))
  if (days_int == 1L) return("1d ago")
  paste0(days_int, "d ago")
}

render_markdown_safe <- function(md_text) {
  clean <- stringr::str_trim(as.character(md_text %||% ""))
  if (!nzchar(clean)) {
    return(
      htmltools::tags$div(
        class = "apc-empty-inline",
        "No knowledge notes recorded for this program yet. Click ",
        htmltools::tags$strong("Edit Notes"),
        " to document downstream feed details, actuarial quirks, or key contacts."
      )
    )
  }
  # commonmark::markdown_html defaults to safe mode (raw HTML omitted/escaped)
  rendered <- commonmark::markdown_html(clean, extensions = TRUE)
  htmltools::tags$div(class = "apc-knowledge-prose", htmltools::HTML(rendered))
}

build_picker_choices <- function(df, current_ids = integer(), include_all_archived = FALSE) {
  if (is.null(df) || nrow(df) == 0L) {
    return(character())
  }
  cur <- stats::na.omit(as.integer(current_ids))
  keep <- if (isTRUE(include_all_archived)) {
    rep(TRUE, nrow(df))
  } else {
    (df$is_archived == 0L) | (df$id %in% cur)
  }
  sub_df <- df[keep, , drop = FALSE]
  if (nrow(sub_df) == 0L) {
    return(character())
  }
  base_labels <- if ("business_code" %in% names(sub_df)) {
    format_profit_center(sub_df$name, sub_df$business_code)
  } else {
    sub_df$name
  }
  labels <- ifelse(
    sub_df$is_archived == 1L,
    paste0(base_labels, " (Archived)"),
    base_labels
  )
  stats::setNames(as.character(sub_df$id), labels)
}

sort_icon_tag <- function(col_key, active_col, active_dir) {
  if (identical(col_key, active_col)) {
    icon_name <- if (identical(active_dir, "asc")) "sort-up" else "sort-down"
    cls <- "apc-sort-icon is-active"
  } else {
    icon_name <- "sort"
    cls <- "apc-sort-icon"
  }
  htmltools::tags$span(class = cls, fontawesome::fa(icon_name, a11y = "deco"))
}
