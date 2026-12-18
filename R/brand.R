# R/brand.R
# _brand.yml theme and metadata loader.
# Uses native bslib + brand.yml when installed, and falls back to yaml::read_yaml()
# so _brand.yml works cleanly even without extra package installations.

DEFAULT_BRAND_COLORS <- list(
  bg        = "#F8FAFC",
  fg        = "#0F172A",
  primary   = "#1E3A5F",
  secondary = "#475569",
  success   = "#065F46",
  warning   = "#92400E",
  danger    = "#991B1B"
)

read_brand_raw <- function(brand_path = "_brand.yml") {
  if (!is.character(brand_path) || length(brand_path) != 1L || !file.exists(brand_path)) {
    return(NULL)
  }
  if (!requireNamespace("yaml", quietly = TRUE)) {
    return(NULL)
  }
  tryCatch(
    yaml::read_yaml(brand_path),
    error = function(e) {
      warning("Failed to parse _brand.yml: ", conditionMessage(e), call. = FALSE)
      NULL
    }
  )
}

resolve_palette_color <- function(val, palette) {
  if (is.null(val) || !is.character(val) || length(val) != 1L || !nzchar(trimws(val))) {
    return(NULL)
  }
  cur <- trimws(val)
  seen <- character()
  while (!is.null(palette) && is.list(palette) && cur %in% names(palette) && !(cur %in% seen)) {
    seen <- c(seen, cur)
    nxt <- palette[[cur]]
    if (!is.character(nxt) || length(nxt) != 1L || !nzchar(trimws(nxt))) {
      break
    }
    cur <- trimws(nxt)
  }
  cur
}

extract_font_spec <- function(typo_entry, google_fonts = list()) {
  if (is.null(typo_entry)) {
    return(NULL)
  }
  fam <- if (is.character(typo_entry) && length(typo_entry) == 1L) {
    trimws(typo_entry)
  } else if (is.list(typo_entry) && is.character(typo_entry$family) && length(typo_entry$family) == 1L) {
    trimws(typo_entry$family)
  } else {
    NULL
  }
  if (is.null(fam) || !nzchar(fam)) {
    return(NULL)
  }
  if (fam %in% names(google_fonts)) {
    return(google_fonts[[fam]])
  }
  fam
}

build_google_font_map <- function(fonts_list) {
  out <- list()
  if (is.null(fonts_list) || !is.list(fonts_list)) {
    return(out)
  }
  for (entry in fonts_list) {
    if (!is.list(entry)) next
    src <- tolower(as.character(entry$source %||% ""))
    fam <- as.character(entry$family %||% "")
    if (identical(src, "google") && nzchar(fam)) {
      wght <- entry$weight %||% NULL
      out[[fam]] <- tryCatch(
        if (!is.null(wght)) bslib::font_google(fam, wght = wght) else bslib::font_google(fam),
        error = function(e) fam
      )
    }
  }
  out
}

load_brand_meta <- function(brand_path = "_brand.yml") {
  defaults <- list(
    short_name = "Program Catalog",
    full_name  = "Actuarial Program Catalog"
  )

  raw <- read_brand_raw(brand_path)
  if (is.null(raw) || !is.list(raw$meta)) {
    return(defaults)
  }

  nm <- raw$meta$name
  if (is.character(nm) && length(nm) == 1L && nzchar(trimws(nm))) {
    return(list(short_name = trimws(nm), full_name = trimws(nm)))
  }
  if (is.list(nm)) {
    short_nm <- as.character(nm$short %||% nm$full %||% defaults$short_name)
    full_nm  <- as.character(nm$full  %||% nm$short %||% defaults$full_name)
    return(list(short_name = trimws(short_nm), full_name = trimws(full_nm)))
  }

  defaults
}

build_app_theme <- function(brand_path = "_brand.yml", custom_scss = file.path("www", "custom.scss")) {
  has_brand_file <- is.character(brand_path) && length(brand_path) == 1L && file.exists(brand_path)

  theme <- if (has_brand_file && requireNamespace("brand.yml", quietly = TRUE)) {
    bslib::bs_theme(
      version = 5,
      preset  = "shiny",
      brand   = brand_path
    )
  } else if (has_brand_file) {
    raw <- read_brand_raw(brand_path)
    col <- if (is.list(raw$color)) raw$color else list()
    pal <- if (is.list(col$palette)) col$palette else list()
    typ <- if (is.list(raw$typography)) raw$typography else list()
    gfonts <- build_google_font_map(typ$fonts)

    args <- list(
      version   = 5,
      preset    = "shiny",
      brand     = FALSE,
      bg        = resolve_palette_color(col$background, pal) %||% DEFAULT_BRAND_COLORS$bg,
      fg        = resolve_palette_color(col$foreground, pal) %||% DEFAULT_BRAND_COLORS$fg,
      primary   = resolve_palette_color(col$primary, pal)    %||% DEFAULT_BRAND_COLORS$primary,
      secondary = resolve_palette_color(col$secondary, pal)  %||% DEFAULT_BRAND_COLORS$secondary,
      success   = resolve_palette_color(col$success, pal)    %||% DEFAULT_BRAND_COLORS$success,
      warning   = resolve_palette_color(col$warning, pal)    %||% DEFAULT_BRAND_COLORS$warning,
      danger    = resolve_palette_color(col$danger, pal)     %||% DEFAULT_BRAND_COLORS$danger
    )

    info_col <- resolve_palette_color(col$info, pal)
    if (!is.null(info_col)) args$info <- info_col

    base_font    <- extract_font_spec(typ$base, gfonts)
    heading_font <- extract_font_spec(typ$headings, gfonts)
    code_font    <- extract_font_spec(typ$monospace, gfonts)
    if (!is.null(base_font))    args$base_font    <- base_font
    if (!is.null(heading_font)) args$heading_font <- heading_font
    if (!is.null(code_font))    args$code_font    <- code_font

    do.call(bslib::bs_theme, args)
  } else {
    bslib::bs_theme(
      version   = 5,
      preset    = "shiny",
      brand     = FALSE,
      bg        = DEFAULT_BRAND_COLORS$bg,
      fg        = DEFAULT_BRAND_COLORS$fg,
      primary   = DEFAULT_BRAND_COLORS$primary,
      secondary = DEFAULT_BRAND_COLORS$secondary,
      success   = DEFAULT_BRAND_COLORS$success,
      warning   = DEFAULT_BRAND_COLORS$warning,
      danger    = DEFAULT_BRAND_COLORS$danger
    )
  }

  if (!is.null(custom_scss) && file.exists(custom_scss)) {
    theme <- bslib::bs_add_rules(theme, sass::sass_file(custom_scss))
  }

  theme
}
