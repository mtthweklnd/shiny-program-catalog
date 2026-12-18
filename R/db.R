# R/db.R
# SQLite schema initialization, automatic migration, connection helpers, and parameterized CRUD operations.

DB_PATH <- file.path("data", "programs.sqlite")

STATUS_LEVELS <- c("Active", "Inactive")
HEALTH_LEVELS <- c("High", "Medium", "Low")

BADGE_TONES <- c(
  "Slate"   = "slate",
  "Navy"    = "navy",
  "Sky"     = "sky",
  "Cyan"    = "cyan",
  "Teal"    = "teal",
  "Emerald" = "emerald",
  "Sage"    = "sage",
  "Amber"   = "amber",
  "Coral"   = "coral",
  "Crimson" = "crimson",
  "Rose"    = "rose",
  "Plum"    = "plum",
  "Violet"  = "violet",
  "Indigo"  = "indigo"
)
FLAG_TONES <- BADGE_TONES

LIST_TABLES <- c(
  flags          = "flags",
  categories     = "categories",
  profit_centers = "profit_centers",
  actuaries      = "actuaries"
)

# Null-coalescing operator fallback for older utility patterns (R 4.4+ has %||%, keep explicit guard)
`%||%` <- function(x, y) {
  if (is.null(x) || length(x) == 0L) y else x
}

now_utc <- function() {
  format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
}

tone_check_sql <- function() {
  paste(sprintf("'%s'", unname(BADGE_TONES)), collapse = ", ")
}

validate_list_key <- function(list_key) {
  if (!is.character(list_key) || length(list_key) != 1L || !(list_key %in% names(LIST_TABLES))) {
    stop("Invalid list selection.", call. = FALSE)
  }
  unname(LIST_TABLES[[list_key]])
}

validate_business_code <- function(business_code) {
  clean_code <- stringr::str_trim(as.character(business_code %||% ""))
  if (!grepl("^[0-9]{3}$", clean_code)) {
    stop("Business Code must be exactly 3 digits (e.g., 101).", call. = FALSE)
  }
  clean_code
}

parse_program_id <- function(program_id) {
  pid <- suppressWarnings(as.integer(program_id))
  if (length(pid) != 1L || is.na(pid) || pid < 1L) {
    return(NA_integer_)
  }
  pid
}

db_connect <- function(db_path = DB_PATH) {
  dir_path <- dirname(db_path)
  if (!dir.exists(dir_path)) {
    dir.create(dir_path, recursive = TRUE, showWarnings = FALSE)
  }
  con <- DBI::dbConnect(RSQLite::SQLite(), db_path)
  DBI::dbExecute(con, "PRAGMA foreign_keys = ON;")
  DBI::dbExecute(con, "PRAGMA journal_mode = WAL;")
  DBI::dbExecute(con, "PRAGMA busy_timeout = 5000;")
  con
}

with_db <- function(fn, db_path = DB_PATH) {
  con <- db_connect(db_path)
  on.exit(DBI::dbDisconnect(con), add = TRUE)
  fn(con)
}

# ---------------------------------------------------------------------------
# Schema Initialization & Idempotent In-Place Migration
# ---------------------------------------------------------------------------

db_table_exists <- function(con, table_name) {
  res <- DBI::dbGetQuery(
    con,
    "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
    params = list(table_name)
  )
  nrow(res) > 0L
}

db_needs_migration <- function(con) {
  if (!db_table_exists(con, "programs")) {
    return(FALSE)
  }

  pc_cols <- DBI::dbGetQuery(con, "PRAGMA table_info(profit_centers)")$name
  if (!("business_code" %in% pc_cols)) {
    return(TRUE)
  }

  cat_cols <- DBI::dbGetQuery(con, "PRAGMA table_info(categories)")$name
  if (!("tone" %in% cat_cols)) {
    return(TRUE)
  }

  prog_info <- DBI::dbGetQuery(con, "PRAGMA table_info(programs)")
  pid_type <- toupper(prog_info$type[prog_info$name == "program_id"])
  if (length(pid_type) != 1L || pid_type != "INTEGER") {
    return(TRUE)
  }
  if (!("assigned_actuary_id" %in% prog_info$name)) {
    return(TRUE)
  }

  flags_ddl <- DBI::dbGetQuery(
    con,
    "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'flags'"
  )$sql
  if (length(flags_ddl) == 0L || !grepl("'violet'", flags_ddl[[1L]], fixed = TRUE)) {
    return(TRUE)
  }

  FALSE
}

db_migrate_schema <- function(con) {
  tones_sql <- tone_check_sql()

  DBI::dbExecute(con, "PRAGMA foreign_keys = OFF;")
  on.exit(DBI::dbExecute(con, "PRAGMA foreign_keys = ON;"), add = TRUE)

  DBI::dbWithTransaction(con, {
    # 1. Rebuild profit_centers with unique 3-digit business_code -------------
    pc_cols <- DBI::dbGetQuery(con, "PRAGMA table_info(profit_centers)")$name
    has_code <- "business_code" %in% pc_cols

    pc_old <- DBI::dbGetQuery(
      con,
      if (has_code) {
        "SELECT id, name, business_code, is_archived, sort_order, created_at, updated_at
         FROM profit_centers ORDER BY id ASC"
      } else {
        "SELECT id, name, is_archived, sort_order, created_at, updated_at
         FROM profit_centers ORDER BY id ASC"
      }
    )

    seeded_pc_codes <- c(
      "commercial property"  = "101",
      "casualty & specialty" = "201",
      "public sector"        = "301",
      "excess & surplus"     = "401"
    )

    DBI::dbExecute(
      con,
      "CREATE TABLE profit_centers_new (
         id            INTEGER PRIMARY KEY AUTOINCREMENT,
         name          TEXT NOT NULL COLLATE NOCASE UNIQUE,
         business_code TEXT NOT NULL UNIQUE
                       CHECK (length(business_code) = 3 AND business_code NOT GLOB '*[^0-9]*'),
         is_archived   INTEGER NOT NULL DEFAULT 0 CHECK (is_archived IN (0, 1)),
         sort_order    INTEGER NOT NULL DEFAULT 0,
         created_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
         updated_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
       );"
    )

    used_codes <- character()
    next_fallback <- 501L
    if (nrow(pc_old) > 0L) {
      for (i in seq_len(nrow(pc_old))) {
        code_val <- if (has_code && grepl("^[0-9]{3}$", as.character(pc_old$business_code[[i]] %||% ""))) {
          as.character(pc_old$business_code[[i]])
        } else {
          nm_low <- tolower(stringr::str_squish(pc_old$name[[i]]))
          if (nm_low %in% names(seeded_pc_codes) && !(seeded_pc_codes[[nm_low]] %in% used_codes)) {
            unname(seeded_pc_codes[[nm_low]])
          } else {
            while (sprintf("%03d", next_fallback) %in% used_codes) {
              next_fallback <- next_fallback + 1L
            }
            val <- sprintf("%03d", next_fallback)
            next_fallback <- next_fallback + 1L
            val
          }
        }
        used_codes <- c(used_codes, code_val)

        DBI::dbExecute(
          con,
          "INSERT INTO profit_centers_new (id, name, business_code, is_archived, sort_order, created_at, updated_at)
           VALUES (?, ?, ?, ?, ?, ?, ?)",
          params = list(
            as.integer(pc_old$id[[i]]),
            pc_old$name[[i]],
            code_val,
            as.integer(pc_old$is_archived[[i]]),
            as.integer(pc_old$sort_order[[i]]),
            pc_old$created_at[[i]],
            pc_old$updated_at[[i]]
          )
        )
      }
    }

    DBI::dbExecute(con, "DROP TABLE profit_centers;")
    DBI::dbExecute(con, "ALTER TABLE profit_centers_new RENAME TO profit_centers;")

    # 2. Rebuild categories with 14-tone support ------------------------------
    cat_cols <- DBI::dbGetQuery(con, "PRAGMA table_info(categories)")$name
    has_cat_tone <- "tone" %in% cat_cols

    cat_old <- DBI::dbGetQuery(
      con,
      if (has_cat_tone) {
        "SELECT id, name, tone, is_archived, sort_order, created_at, updated_at
         FROM categories ORDER BY id ASC"
      } else {
        "SELECT id, name, is_archived, sort_order, created_at, updated_at
         FROM categories ORDER BY id ASC"
      }
    )

    seeded_cat_tones <- c(
      "cat"                = "crimson",
      "niche"              = "violet",
      "public entity"      = "sky",
      "specialty casualty" = "indigo",
      "workers comp"       = "emerald"
    )

    DBI::dbExecute(
      con,
      glue::glue("
        CREATE TABLE categories_new (
          id          INTEGER PRIMARY KEY AUTOINCREMENT,
          name        TEXT NOT NULL COLLATE NOCASE UNIQUE,
          tone        TEXT NOT NULL DEFAULT 'slate' CHECK (tone IN ({tones_sql})),
          is_archived INTEGER NOT NULL DEFAULT 0 CHECK (is_archived IN (0, 1)),
          sort_order  INTEGER NOT NULL DEFAULT 0,
          created_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
          updated_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
        );
      ")
    )

    if (nrow(cat_old) > 0L) {
      for (i in seq_len(nrow(cat_old))) {
        tone_val <- if (has_cat_tone && (cat_old$tone[[i]] %in% unname(BADGE_TONES))) {
          cat_old$tone[[i]]
        } else {
          nm_low <- tolower(stringr::str_squish(cat_old$name[[i]]))
          if (nm_low %in% names(seeded_cat_tones)) unname(seeded_cat_tones[[nm_low]]) else "slate"
        }

        DBI::dbExecute(
          con,
          "INSERT INTO categories_new (id, name, tone, is_archived, sort_order, created_at, updated_at)
           VALUES (?, ?, ?, ?, ?, ?, ?)",
          params = list(
            as.integer(cat_old$id[[i]]),
            cat_old$name[[i]],
            tone_val,
            as.integer(cat_old$is_archived[[i]]),
            as.integer(cat_old$sort_order[[i]]),
            cat_old$created_at[[i]],
            cat_old$updated_at[[i]]
          )
        )
      }
    }

    DBI::dbExecute(con, "DROP TABLE categories;")
    DBI::dbExecute(con, "ALTER TABLE categories_new RENAME TO categories;")

    # 3. Rebuild flags with expanded 14-tone CHECK constraint -----------------
    DBI::dbExecute(
      con,
      glue::glue("
        CREATE TABLE flags_new (
          id          INTEGER PRIMARY KEY AUTOINCREMENT,
          name        TEXT NOT NULL COLLATE NOCASE UNIQUE,
          tone        TEXT NOT NULL DEFAULT 'slate' CHECK (tone IN ({tones_sql})),
          is_archived INTEGER NOT NULL DEFAULT 0 CHECK (is_archived IN (0, 1)),
          sort_order  INTEGER NOT NULL DEFAULT 0,
          created_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
          updated_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
        );
      ")
    )
    DBI::dbExecute(
      con,
      "INSERT INTO flags_new (id, name, tone, is_archived, sort_order, created_at, updated_at)
       SELECT id, name, tone, is_archived, sort_order, created_at, updated_at FROM flags;"
    )
    DBI::dbExecute(con, "DROP TABLE flags;")
    DBI::dbExecute(con, "ALTER TABLE flags_new RENAME TO flags;")

    # 4. Rebuild programs (INTEGER AUTOINCREMENT program_id + assigned_actuary_id)
    prog_info <- DBI::dbGetQuery(con, "PRAGMA table_info(programs)")
    act_col <- if ("assigned_actuary_id" %in% prog_info$name) "assigned_actuary_id" else "managing_actuary_id"
    was_int <- identical(toupper(prog_info$type[prog_info$name == "program_id"]), "INTEGER")

    prog_old <- DBI::dbGetQuery(
      con,
      glue::glue("
        SELECT program_id, name, profit_center_id, {act_col} AS actuary_id,
               category_id, status, program_health, created_at, updated_at
        FROM programs
        ORDER BY rowid ASC
      ")
    )

    DBI::dbExecute(
      con,
      "CREATE TABLE programs_new (
         program_id          INTEGER PRIMARY KEY AUTOINCREMENT,
         name                TEXT NOT NULL,
         profit_center_id    INTEGER NOT NULL REFERENCES profit_centers(id) ON DELETE RESTRICT,
         assigned_actuary_id INTEGER NOT NULL REFERENCES actuaries(id) ON DELETE RESTRICT,
         category_id         INTEGER NOT NULL REFERENCES categories(id) ON DELETE RESTRICT,
         status              TEXT NOT NULL DEFAULT 'Active' CHECK (status IN ('Active', 'Inactive')),
         program_health      TEXT NOT NULL DEFAULT 'High' CHECK (program_health IN ('High', 'Medium', 'Low')),
         created_at          TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
         updated_at          TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
       );"
    )

    DBI::dbExecute(
      con,
      "CREATE TEMP TABLE _mig_program_id_map (
         old_id TEXT PRIMARY KEY,
         new_id INTEGER NOT NULL
       );"
    )

    if (nrow(prog_old) > 0L) {
      for (i in seq_len(nrow(prog_old))) {
        old_pid <- as.character(prog_old$program_id[[i]])
        if (was_int) {
          new_pid <- as.integer(prog_old$program_id[[i]])
          DBI::dbExecute(
            con,
            "INSERT INTO programs_new (
               program_id, name, profit_center_id, assigned_actuary_id, category_id,
               status, program_health, created_at, updated_at
             ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
            params = list(
              new_pid,
              prog_old$name[[i]],
              as.integer(prog_old$profit_center_id[[i]]),
              as.integer(prog_old$actuary_id[[i]]),
              as.integer(prog_old$category_id[[i]]),
              prog_old$status[[i]],
              prog_old$program_health[[i]],
              prog_old$created_at[[i]],
              prog_old$updated_at[[i]]
            )
          )
        } else {
          DBI::dbExecute(
            con,
            "INSERT INTO programs_new (
               name, profit_center_id, assigned_actuary_id, category_id,
               status, program_health, created_at, updated_at
             ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
            params = list(
              prog_old$name[[i]],
              as.integer(prog_old$profit_center_id[[i]]),
              as.integer(prog_old$actuary_id[[i]]),
              as.integer(prog_old$category_id[[i]]),
              prog_old$status[[i]],
              prog_old$program_health[[i]],
              prog_old$created_at[[i]],
              prog_old$updated_at[[i]]
            )
          )
          new_pid <- as.integer(DBI::dbGetQuery(con, "SELECT last_insert_rowid() AS id")$id[[1L]])
        }

        DBI::dbExecute(
          con,
          "INSERT INTO _mig_program_id_map (old_id, new_id) VALUES (?, ?)",
          params = list(old_pid, new_pid)
        )
      }
    }

    # 5. Rebuild dependent tables with INTEGER program_id ---------------------
    DBI::dbExecute(
      con,
      "CREATE TABLE program_flags_new (
         program_id INTEGER NOT NULL REFERENCES programs(program_id) ON DELETE RESTRICT,
         flag_id    INTEGER NOT NULL REFERENCES flags(id) ON DELETE RESTRICT,
         PRIMARY KEY (program_id, flag_id)
       );"
    )
    DBI::dbExecute(
      con,
      "INSERT INTO program_flags_new (program_id, flag_id)
       SELECT m.new_id, pf.flag_id
       FROM program_flags pf
       JOIN _mig_program_id_map m ON CAST(pf.program_id AS TEXT) = m.old_id;"
    )

    DBI::dbExecute(
      con,
      "CREATE TABLE status_updates_new (
         id            INTEGER PRIMARY KEY AUTOINCREMENT,
         program_id    INTEGER NOT NULL REFERENCES programs(program_id) ON DELETE RESTRICT,
         author_id     INTEGER NOT NULL REFERENCES actuaries(id) ON DELETE RESTRICT,
         body          TEXT NOT NULL,
         health_before TEXT CHECK (health_before IS NULL OR health_before IN ('High', 'Medium', 'Low')),
         health_after  TEXT CHECK (health_after IS NULL OR health_after IN ('High', 'Medium', 'Low')),
         created_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
         edited_at     TEXT
       );"
    )
    DBI::dbExecute(
      con,
      "INSERT INTO status_updates_new (
         id, program_id, author_id, body, health_before, health_after, created_at, edited_at
       )
       SELECT su.id, m.new_id, su.author_id, su.body, su.health_before, su.health_after, su.created_at, su.edited_at
       FROM status_updates su
       JOIN _mig_program_id_map m ON CAST(su.program_id AS TEXT) = m.old_id;"
    )

    DBI::dbExecute(
      con,
      "CREATE TABLE program_knowledge_new (
         program_id    INTEGER PRIMARY KEY REFERENCES programs(program_id) ON DELETE RESTRICT,
         content_md    TEXT NOT NULL DEFAULT '',
         updated_at    TEXT,
         updated_by_id INTEGER REFERENCES actuaries(id) ON DELETE RESTRICT
       );"
    )
    DBI::dbExecute(
      con,
      "INSERT INTO program_knowledge_new (program_id, content_md, updated_at, updated_by_id)
       SELECT m.new_id, pk.content_md, pk.updated_at, pk.updated_by_id
       FROM program_knowledge pk
       JOIN _mig_program_id_map m ON CAST(pk.program_id AS TEXT) = m.old_id;"
    )

    DBI::dbExecute(con, "DROP TABLE program_flags;")
    DBI::dbExecute(con, "DROP TABLE status_updates;")
    DBI::dbExecute(con, "DROP TABLE program_knowledge;")
    DBI::dbExecute(con, "DROP TABLE programs;")
    DBI::dbExecute(con, "DROP TABLE _mig_program_id_map;")

    DBI::dbExecute(con, "ALTER TABLE programs_new RENAME TO programs;")
    DBI::dbExecute(con, "ALTER TABLE program_flags_new RENAME TO program_flags;")
    DBI::dbExecute(con, "ALTER TABLE status_updates_new RENAME TO status_updates;")
    DBI::dbExecute(con, "ALTER TABLE program_knowledge_new RENAME TO program_knowledge;")

    DBI::dbExecute(
      con,
      "CREATE TRIGGER IF NOT EXISTS trg_programs_immutable_id
       BEFORE UPDATE OF program_id ON programs
       WHEN NEW.program_id != OLD.program_id
       BEGIN
         SELECT RAISE(ABORT, 'program_id is immutable and cannot be modified');
       END;"
    )
    DBI::dbExecute(
      con,
      "CREATE INDEX IF NOT EXISTS idx_status_updates_program_latest
         ON status_updates (program_id, created_at DESC, id DESC);"
    )
  })

  DBI::dbExecute(con, "PRAGMA foreign_keys = ON;")
  fk_violations <- DBI::dbGetQuery(con, "PRAGMA foreign_key_check;")
  if (nrow(fk_violations) > 0L) {
    stop("Schema migration failed foreign key integrity check.", call. = FALSE)
  }

  invisible(TRUE)
}

db_init <- function(db_path = DB_PATH) {
  with_db(function(con) {
    if (db_needs_migration(con)) {
      db_migrate_schema(con)
    }

    tones_sql <- tone_check_sql()

    statements <- c(
      "CREATE TABLE IF NOT EXISTS profit_centers (
         id            INTEGER PRIMARY KEY AUTOINCREMENT,
         name          TEXT NOT NULL COLLATE NOCASE UNIQUE,
         business_code TEXT NOT NULL UNIQUE
                       CHECK (length(business_code) = 3 AND business_code NOT GLOB '*[^0-9]*'),
         is_archived   INTEGER NOT NULL DEFAULT 0 CHECK (is_archived IN (0, 1)),
         sort_order    INTEGER NOT NULL DEFAULT 0,
         created_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
         updated_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
       );",

      "CREATE TABLE IF NOT EXISTS actuaries (
         id          INTEGER PRIMARY KEY AUTOINCREMENT,
         name        TEXT NOT NULL COLLATE NOCASE UNIQUE,
         is_archived INTEGER NOT NULL DEFAULT 0 CHECK (is_archived IN (0, 1)),
         sort_order  INTEGER NOT NULL DEFAULT 0,
         created_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
         updated_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
       );",

      glue::glue("
        CREATE TABLE IF NOT EXISTS categories (
          id          INTEGER PRIMARY KEY AUTOINCREMENT,
          name        TEXT NOT NULL COLLATE NOCASE UNIQUE,
          tone        TEXT NOT NULL DEFAULT 'slate' CHECK (tone IN ({tones_sql})),
          is_archived INTEGER NOT NULL DEFAULT 0 CHECK (is_archived IN (0, 1)),
          sort_order  INTEGER NOT NULL DEFAULT 0,
          created_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
          updated_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
        );
      "),

      glue::glue("
        CREATE TABLE IF NOT EXISTS flags (
          id          INTEGER PRIMARY KEY AUTOINCREMENT,
          name        TEXT NOT NULL COLLATE NOCASE UNIQUE,
          tone        TEXT NOT NULL DEFAULT 'slate' CHECK (tone IN ({tones_sql})),
          is_archived INTEGER NOT NULL DEFAULT 0 CHECK (is_archived IN (0, 1)),
          sort_order  INTEGER NOT NULL DEFAULT 0,
          created_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
          updated_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
        );
      "),

      "CREATE TABLE IF NOT EXISTS programs (
         program_id          INTEGER PRIMARY KEY AUTOINCREMENT,
         name                TEXT NOT NULL,
         profit_center_id    INTEGER NOT NULL REFERENCES profit_centers(id) ON DELETE RESTRICT,
         assigned_actuary_id INTEGER NOT NULL REFERENCES actuaries(id) ON DELETE RESTRICT,
         category_id         INTEGER NOT NULL REFERENCES categories(id) ON DELETE RESTRICT,
         status              TEXT NOT NULL DEFAULT 'Active' CHECK (status IN ('Active', 'Inactive')),
         program_health      TEXT NOT NULL DEFAULT 'High' CHECK (program_health IN ('High', 'Medium', 'Low')),
         created_at          TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
         updated_at          TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
       );",

      "CREATE TRIGGER IF NOT EXISTS trg_programs_immutable_id
       BEFORE UPDATE OF program_id ON programs
       WHEN NEW.program_id != OLD.program_id
       BEGIN
         SELECT RAISE(ABORT, 'program_id is immutable and cannot be modified');
       END;",

      "CREATE TABLE IF NOT EXISTS program_flags (
         program_id INTEGER NOT NULL REFERENCES programs(program_id) ON DELETE RESTRICT,
         flag_id    INTEGER NOT NULL REFERENCES flags(id) ON DELETE RESTRICT,
         PRIMARY KEY (program_id, flag_id)
       );",

      "CREATE TABLE IF NOT EXISTS status_updates (
         id            INTEGER PRIMARY KEY AUTOINCREMENT,
         program_id    INTEGER NOT NULL REFERENCES programs(program_id) ON DELETE RESTRICT,
         author_id     INTEGER NOT NULL REFERENCES actuaries(id) ON DELETE RESTRICT,
         body          TEXT NOT NULL,
         health_before TEXT CHECK (health_before IS NULL OR health_before IN ('High', 'Medium', 'Low')),
         health_after  TEXT CHECK (health_after IS NULL OR health_after IN ('High', 'Medium', 'Low')),
         created_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
         edited_at     TEXT
       );",

      "CREATE INDEX IF NOT EXISTS idx_status_updates_program_latest
         ON status_updates (program_id, created_at DESC, id DESC);",

      "CREATE TABLE IF NOT EXISTS program_knowledge (
         program_id    INTEGER PRIMARY KEY REFERENCES programs(program_id) ON DELETE RESTRICT,
         content_md    TEXT NOT NULL DEFAULT '',
         updated_at    TEXT,
         updated_by_id INTEGER REFERENCES actuaries(id) ON DELETE RESTRICT
       );"
    )

    for (sql in statements) {
      DBI::dbExecute(con, sql)
    }
  }, db_path = db_path)

  invisible(TRUE)
}

# ---------------------------------------------------------------------------
# Controlled List Queries & Mutations
# ---------------------------------------------------------------------------

db_get_list <- function(con, list_key, include_archived = TRUE) {
  tbl <- validate_list_key(list_key)
  where_clause <- if (isTRUE(include_archived)) "" else "WHERE t.is_archived = 0"

  sql <- switch(
    tbl,
    flags = glue::glue("
      SELECT t.id, t.name, t.tone, t.is_archived, t.sort_order,
             COALESCE(u.cnt, 0) AS usage_count,
             0 AS history_count,
             COALESCE(u.cnt, 0) AS total_refs
      FROM flags t
      LEFT JOIN (
        SELECT flag_id, COUNT(*) AS cnt FROM program_flags GROUP BY flag_id
      ) u ON u.flag_id = t.id
      {where_clause}
      ORDER BY t.is_archived ASC, t.sort_order ASC, t.name COLLATE NOCASE ASC
    "),
    categories = glue::glue("
      SELECT t.id, t.name, t.tone, t.is_archived, t.sort_order,
             COALESCE(u.cnt, 0) AS usage_count,
             0 AS history_count,
             COALESCE(u.cnt, 0) AS total_refs
      FROM categories t
      LEFT JOIN (
        SELECT category_id, COUNT(*) AS cnt FROM programs GROUP BY category_id
      ) u ON u.category_id = t.id
      {where_clause}
      ORDER BY t.is_archived ASC, t.sort_order ASC, t.name COLLATE NOCASE ASC
    "),
    profit_centers = glue::glue("
      SELECT t.id, t.name, t.business_code, t.is_archived, t.sort_order,
             COALESCE(u.cnt, 0) AS usage_count,
             0 AS history_count,
             COALESCE(u.cnt, 0) AS total_refs
      FROM profit_centers t
      LEFT JOIN (
        SELECT profit_center_id, COUNT(*) AS cnt FROM programs GROUP BY profit_center_id
      ) u ON u.profit_center_id = t.id
      {where_clause}
      ORDER BY t.is_archived ASC, t.sort_order ASC, t.business_code ASC, t.name COLLATE NOCASE ASC
    "),
    actuaries = glue::glue("
      SELECT t.id, t.name, t.is_archived, t.sort_order,
             COALESCE(p.cnt, 0) AS usage_count,
             (COALESCE(su.cnt, 0) + COALESCE(pk.cnt, 0)) AS history_count,
             (COALESCE(p.cnt, 0) + COALESCE(su.cnt, 0) + COALESCE(pk.cnt, 0)) AS total_refs
      FROM actuaries t
      LEFT JOIN (
        SELECT assigned_actuary_id, COUNT(*) AS cnt FROM programs GROUP BY assigned_actuary_id
      ) p ON p.assigned_actuary_id = t.id
      LEFT JOIN (
        SELECT author_id, COUNT(*) AS cnt FROM status_updates GROUP BY author_id
      ) su ON su.author_id = t.id
      LEFT JOIN (
        SELECT updated_by_id, COUNT(*) AS cnt FROM program_knowledge
        WHERE updated_by_id IS NOT NULL GROUP BY updated_by_id
      ) pk ON pk.updated_by_id = t.id
      {where_clause}
      ORDER BY t.is_archived ASC, t.sort_order ASC, t.name COLLATE NOCASE ASC
    ")
  )

  tibble::as_tibble(DBI::dbGetQuery(con, sql))
}

db_get_all_lists <- function(con, include_archived = TRUE) {
  list(
    flags          = db_get_list(con, "flags", include_archived = include_archived),
    categories     = db_get_list(con, "categories", include_archived = include_archived),
    profit_centers = db_get_list(con, "profit_centers", include_archived = include_archived),
    actuaries      = db_get_list(con, "actuaries", include_archived = include_archived)
  )
}

db_add_list_item <- function(con, list_key, name, tone = "slate", business_code = NULL) {
  tbl <- validate_list_key(list_key)
  clean_name <- stringr::str_squish(as.character(name %||% ""))
  if (!nzchar(clean_name)) {
    stop("Name is required.", call. = FALSE)
  }

  dup <- DBI::dbGetQuery(
    con,
    glue::glue("SELECT id FROM {tbl} WHERE name = ? COLLATE NOCASE LIMIT 1"),
    params = list(clean_name)
  )
  if (nrow(dup) > 0L) {
    stop(sprintf("'%s' already exists in this list.", clean_name), call. = FALSE)
  }

  next_order <- DBI::dbGetQuery(
    con,
    glue::glue("SELECT COALESCE(MAX(sort_order), 0) + 1 AS next_order FROM {tbl}")
  )$next_order[[1L]]

  ts <- now_utc()

  if (tbl %in% c("flags", "categories")) {
    clean_tone <- as.character(tone %||% "slate")
    if (!(clean_tone %in% unname(BADGE_TONES))) {
      stop("Invalid label color.", call. = FALSE)
    }
    DBI::dbExecute(
      con,
      glue::glue("INSERT INTO {tbl} (name, tone, sort_order, created_at, updated_at) VALUES (?, ?, ?, ?, ?)"),
      params = list(clean_name, clean_tone, next_order, ts, ts)
    )
  } else if (tbl == "profit_centers") {
    clean_code <- validate_business_code(business_code)
    dup_code <- DBI::dbGetQuery(
      con,
      "SELECT id FROM profit_centers WHERE business_code = ? LIMIT 1",
      params = list(clean_code)
    )
    if (nrow(dup_code) > 0L) {
      stop(sprintf("Business Code '%s' is already assigned to another profit center.", clean_code), call. = FALSE)
    }
    DBI::dbExecute(
      con,
      "INSERT INTO profit_centers (name, business_code, sort_order, created_at, updated_at) VALUES (?, ?, ?, ?, ?)",
      params = list(clean_name, clean_code, next_order, ts, ts)
    )
  } else {
    DBI::dbExecute(
      con,
      glue::glue("INSERT INTO {tbl} (name, sort_order, created_at, updated_at) VALUES (?, ?, ?, ?)"),
      params = list(clean_name, next_order, ts, ts)
    )
  }

  as.integer(DBI::dbGetQuery(con, "SELECT last_insert_rowid() AS id")$id[[1L]])
}

db_update_list_item <- function(con, list_key, id, name, tone = NULL, business_code = NULL) {
  tbl <- validate_list_key(list_key)
  item_id <- as.integer(id)
  clean_name <- stringr::str_squish(as.character(name %||% ""))
  if (!nzchar(clean_name)) {
    stop("Name cannot be blank.", call. = FALSE)
  }

  dup <- DBI::dbGetQuery(
    con,
    glue::glue("SELECT id FROM {tbl} WHERE name = ? COLLATE NOCASE AND id != ? LIMIT 1"),
    params = list(clean_name, item_id)
  )
  if (nrow(dup) > 0L) {
    stop(sprintf("Another item named '%s' already exists.", clean_name), call. = FALSE)
  }

  ts <- now_utc()
  if (tbl %in% c("flags", "categories")) {
    clean_tone <- as.character(tone %||% "slate")
    if (!(clean_tone %in% unname(BADGE_TONES))) {
      stop("Invalid label color.", call. = FALSE)
    }
    DBI::dbExecute(
      con,
      glue::glue("UPDATE {tbl} SET name = ?, tone = ?, updated_at = ? WHERE id = ?"),
      params = list(clean_name, clean_tone, ts, item_id)
    )
  } else if (tbl == "profit_centers") {
    clean_code <- validate_business_code(business_code)
    dup_code <- DBI::dbGetQuery(
      con,
      "SELECT id FROM profit_centers WHERE business_code = ? AND id != ? LIMIT 1",
      params = list(clean_code, item_id)
    )
    if (nrow(dup_code) > 0L) {
      stop(sprintf("Business Code '%s' is already assigned to another profit center.", clean_code), call. = FALSE)
    }
    DBI::dbExecute(
      con,
      "UPDATE profit_centers SET name = ?, business_code = ?, updated_at = ? WHERE id = ?",
      params = list(clean_name, clean_code, ts, item_id)
    )
  } else {
    DBI::dbExecute(
      con,
      glue::glue("UPDATE {tbl} SET name = ?, updated_at = ? WHERE id = ?"),
      params = list(clean_name, ts, item_id)
    )
  }

  invisible(TRUE)
}

db_set_list_item_archived <- function(con, list_key, id, is_archived) {
  tbl <- validate_list_key(list_key)
  item_id <- as.integer(id)
  flag_val <- if (isTRUE(as.logical(is_archived))) 1L else 0L

  if (tbl == "actuaries" && flag_val == 1L) {
    remaining <- DBI::dbGetQuery(
      con,
      "SELECT COUNT(*) AS cnt FROM actuaries WHERE is_archived = 0 AND id != ?",
      params = list(item_id)
    )$cnt[[1L]]
    if (remaining < 1L) {
      stop("At least one active actuary must remain available.", call. = FALSE)
    }
  }

  DBI::dbExecute(
    con,
    glue::glue("UPDATE {tbl} SET is_archived = ?, updated_at = ? WHERE id = ?"),
    params = list(flag_val, now_utc(), item_id)
  )
  invisible(TRUE)
}

db_delete_list_item <- function(con, list_key, id) {
  tbl <- validate_list_key(list_key)
  item_id <- as.integer(id)

  items <- db_get_list(con, list_key, include_archived = TRUE)
  row <- items[items$id == item_id, , drop = FALSE]
  if (nrow(row) == 0L) {
    stop("Item not found.", call. = FALSE)
  }
  if (row$total_refs[[1L]] > 0L) {
    stop(
      "Cannot delete an item that is used by existing programs or update history. Archive it instead.",
      call. = FALSE
    )
  }

  if (tbl == "actuaries" && row$is_archived[[1L]] == 0L) {
    remaining <- sum(items$is_archived == 0L & items$id != item_id)
    if (remaining < 1L) {
      stop("At least one active actuary must remain available.", call. = FALSE)
    }
  }

  DBI::dbExecute(con, glue::glue("DELETE FROM {tbl} WHERE id = ?"), params = list(item_id))
  invisible(TRUE)
}

# ---------------------------------------------------------------------------
# Program Queries & Mutations
# ---------------------------------------------------------------------------

db_get_programs_overview <- function(con) {
  programs <- tibble::as_tibble(DBI::dbGetQuery(
    con,
    "WITH latest_updates AS (
       SELECT
         su.id,
         su.program_id,
         su.body,
         su.created_at,
         su.edited_at,
         su.health_before,
         su.health_after,
         a.name AS author_name,
         ROW_NUMBER() OVER (PARTITION BY su.program_id ORDER BY su.created_at DESC, su.id DESC) AS rn
       FROM status_updates su
       JOIN actuaries a ON a.id = su.author_id
     )
     SELECT
       p.program_id,
       p.name,
       p.profit_center_id,
       pc.name AS profit_center_name,
       pc.business_code AS profit_center_code,
       p.assigned_actuary_id,
       act.name AS assigned_actuary_name,
       p.category_id,
       cat.name AS category_name,
       cat.tone AS category_tone,
       p.status,
       p.program_health,
       p.created_at,
       p.updated_at,
       lu.id AS latest_update_id,
       lu.body AS latest_update_body,
       lu.created_at AS latest_update_at,
       lu.edited_at AS latest_update_edited_at,
       lu.author_name AS latest_update_author,
       lu.health_before AS latest_health_before,
       lu.health_after AS latest_health_after,
       COALESCE(pk.content_md, '') AS knowledge_md
     FROM programs p
     JOIN profit_centers pc ON pc.id = p.profit_center_id
     JOIN actuaries act ON act.id = p.assigned_actuary_id
     JOIN categories cat ON cat.id = p.category_id
     LEFT JOIN latest_updates lu ON lu.program_id = p.program_id AND lu.rn = 1
     LEFT JOIN program_knowledge pk ON pk.program_id = p.program_id
     ORDER BY p.name COLLATE NOCASE ASC"
  ))

  pf <- tibble::as_tibble(DBI::dbGetQuery(
    con,
    "SELECT pf.program_id, f.id AS flag_id, f.name AS flag_name, f.tone, f.is_archived
     FROM program_flags pf
     JOIN flags f ON f.id = pf.flag_id
     ORDER BY f.sort_order ASC, f.name COLLATE NOCASE ASC"
  ))

  if (nrow(programs) == 0L) {
    programs$flag_ids <- list()
    programs$flags <- list()
    programs$flag_count <- integer()
    programs$is_stale <- logical()
    return(programs)
  }

  flags_by_prog <- split(pf, as.character(pf$program_id))

  programs$flags <- lapply(programs$program_id, function(pid) {
    res <- flags_by_prog[[as.character(pid)]]
    if (is.null(res)) {
      tibble::tibble(
        program_id = integer(),
        flag_id = integer(),
        flag_name = character(),
        tone = character(),
        is_archived = integer()
      )
    } else {
      res
    }
  })

  programs$flag_ids <- lapply(programs$flags, function(df) df$flag_id)
  programs$flag_count <- vapply(programs$flags, nrow, integer(1L))

  # Stale > 30 days: either no status update yet OR latest_update_at older than 30 days
  cutoff <- Sys.time() - as.difftime(30, units = "days")
  parsed_ts <- suppressWarnings(lubridate::ymd_hms(programs$latest_update_at, tz = "UTC"))
  programs$is_stale <- is.na(parsed_ts) | (parsed_ts < cutoff)

  programs
}

db_get_program_detail <- function(con, program_id) {
  pid <- parse_program_id(program_id)
  if (is.na(pid)) {
    return(NULL)
  }

  prog <- tibble::as_tibble(DBI::dbGetQuery(
    con,
    "SELECT
       p.program_id,
       p.name,
       p.profit_center_id,
       pc.name AS profit_center_name,
       pc.business_code AS profit_center_code,
       pc.is_archived AS profit_center_archived,
       p.assigned_actuary_id,
       act.name AS assigned_actuary_name,
       act.is_archived AS assigned_actuary_archived,
       p.category_id,
       cat.name AS category_name,
       cat.tone AS category_tone,
       cat.is_archived AS category_archived,
       p.status,
       p.program_health,
       p.created_at,
       p.updated_at
     FROM programs p
     JOIN profit_centers pc ON pc.id = p.profit_center_id
     JOIN actuaries act ON act.id = p.assigned_actuary_id
     JOIN categories cat ON cat.id = p.category_id
     WHERE p.program_id = ?
     LIMIT 1",
    params = list(pid)
  ))

  if (nrow(prog) == 0L) {
    return(NULL)
  }

  flags <- tibble::as_tibble(DBI::dbGetQuery(
    con,
    "SELECT f.id, f.name, f.tone, f.is_archived
     FROM program_flags pf
     JOIN flags f ON f.id = pf.flag_id
     WHERE pf.program_id = ?
     ORDER BY f.sort_order ASC, f.name COLLATE NOCASE ASC",
    params = list(pid)
  ))

  updates <- tibble::as_tibble(DBI::dbGetQuery(
    con,
    "SELECT
       su.id,
       su.program_id,
       su.author_id,
       a.name AS author_name,
       su.body,
       su.health_before,
       su.health_after,
       su.created_at,
       su.edited_at
     FROM status_updates su
     JOIN actuaries a ON a.id = su.author_id
     WHERE su.program_id = ?
     ORDER BY su.created_at DESC, su.id DESC",
    params = list(pid)
  ))

  knowledge <- tibble::as_tibble(DBI::dbGetQuery(
    con,
    "SELECT
       pk.program_id,
       pk.content_md,
       pk.updated_at,
       pk.updated_by_id,
       a.name AS updated_by_name
     FROM program_knowledge pk
     LEFT JOIN actuaries a ON a.id = pk.updated_by_id
     WHERE pk.program_id = ?
     LIMIT 1",
    params = list(pid)
  ))

  if (nrow(knowledge) == 0L) {
    knowledge <- tibble::tibble(
      program_id = pid,
      content_md = "",
      updated_at = NA_character_,
      updated_by_id = NA_integer_,
      updated_by_name = NA_character_
    )
  }

  list(
    program   = prog,
    flags     = flags,
    updates   = updates,
    knowledge = knowledge
  )
}

db_create_program <- function(
  con,
  name,
  profit_center_id,
  assigned_actuary_id,
  category_id,
  status = "Active",
  program_health = "High",
  flag_ids = integer(),
  initial_update = "",
  author_id = NULL
) {
  clean_name <- stringr::str_squish(as.character(name %||% ""))
  if (!nzchar(clean_name)) {
    stop("Program Name is required.", call. = FALSE)
  }
  if (!(status %in% STATUS_LEVELS)) {
    stop("Invalid Status value.", call. = FALSE)
  }
  if (!(program_health %in% HEALTH_LEVELS)) {
    stop("Invalid Program Health value.", call. = FALSE)
  }

  pc_id <- as.integer(profit_center_id)
  act_id <- as.integer(assigned_actuary_id)
  cat_id <- as.integer(category_id)
  if (is.na(pc_id) || is.na(act_id) || is.na(cat_id)) {
    stop("Profit Center, Assigned Actuary, and Category are required.", call. = FALSE)
  }

  clean_flags <- unique(stats::na.omit(as.integer(flag_ids)))
  clean_update <- stringr::str_trim(as.character(initial_update %||% ""))
  ts <- now_utc()

  DBI::dbWithTransaction(con, {
    DBI::dbExecute(
      con,
      "INSERT INTO programs (
         name, profit_center_id, assigned_actuary_id, category_id,
         status, program_health, created_at, updated_at
       ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
      params = list(clean_name, pc_id, act_id, cat_id, status, program_health, ts, ts)
    )

    new_pid <- as.integer(DBI::dbGetQuery(con, "SELECT last_insert_rowid() AS id")$id[[1L]])

    DBI::dbExecute(
      con,
      "INSERT INTO program_knowledge (program_id, content_md, updated_at, updated_by_id)
       VALUES (?, '', NULL, NULL)",
      params = list(new_pid)
    )

    for (fid in clean_flags) {
      DBI::dbExecute(
        con,
        "INSERT INTO program_flags (program_id, flag_id) VALUES (?, ?)",
        params = list(new_pid, fid)
      )
    }

    if (nzchar(clean_update)) {
      upd_author <- if (!is.null(author_id) && !is.na(as.integer(author_id))) {
        as.integer(author_id)
      } else {
        act_id
      }
      DBI::dbExecute(
        con,
        "INSERT INTO status_updates (program_id, author_id, body, created_at)
         VALUES (?, ?, ?, ?)",
        params = list(new_pid, upd_author, clean_update, ts)
      )
    }

    new_pid
  })
}

db_update_program <- function(
  con,
  program_id,
  name,
  profit_center_id,
  assigned_actuary_id,
  category_id,
  status,
  program_health,
  flag_ids = integer()
) {
  pid <- parse_program_id(program_id)
  if (is.na(pid)) {
    stop("Invalid Program ID.", call. = FALSE)
  }
  clean_name <- stringr::str_squish(as.character(name %||% ""))
  if (!nzchar(clean_name)) {
    stop("Program Name cannot be blank.", call. = FALSE)
  }
  if (!(status %in% STATUS_LEVELS)) {
    stop("Invalid Status value.", call. = FALSE)
  }
  if (!(program_health %in% HEALTH_LEVELS)) {
    stop("Invalid Program Health value.", call. = FALSE)
  }

  pc_id <- as.integer(profit_center_id)
  act_id <- as.integer(assigned_actuary_id)
  cat_id <- as.integer(category_id)
  if (is.na(pc_id) || is.na(act_id) || is.na(cat_id)) {
    stop("Profit Center, Assigned Actuary, and Category are required.", call. = FALSE)
  }

  clean_flags <- unique(stats::na.omit(as.integer(flag_ids)))
  ts <- now_utc()

  DBI::dbWithTransaction(con, {
    affected <- DBI::dbExecute(
      con,
      "UPDATE programs
       SET name = ?,
           profit_center_id = ?,
           assigned_actuary_id = ?,
           category_id = ?,
           status = ?,
           program_health = ?,
           updated_at = ?
       WHERE program_id = ?",
      params = list(clean_name, pc_id, act_id, cat_id, status, program_health, ts, pid)
    )
    if (affected == 0L) {
      stop("Program not found.", call. = FALSE)
    }

    DBI::dbExecute(con, "DELETE FROM program_flags WHERE program_id = ?", params = list(pid))
    for (fid in clean_flags) {
      DBI::dbExecute(
        con,
        "INSERT INTO program_flags (program_id, flag_id) VALUES (?, ?)",
        params = list(pid, fid)
      )
    }
  })

  invisible(TRUE)
}

db_post_status_update <- function(con, program_id, author_id, body, new_health = NULL) {
  pid <- parse_program_id(program_id)
  if (is.na(pid)) {
    stop("Invalid Program ID.", call. = FALSE)
  }
  auth_id <- as.integer(author_id)
  clean_body <- stringr::str_trim(as.character(body %||% ""))

  if (!nzchar(clean_body)) {
    stop("Status update text is required.", call. = FALSE)
  }
  if (is.na(auth_id)) {
    stop("An active actuary must be selected in 'Acting as'.", call. = FALSE)
  }

  ts <- now_utc()

  DBI::dbWithTransaction(con, {
    cur <- DBI::dbGetQuery(
      con,
      "SELECT program_health FROM programs WHERE program_id = ? LIMIT 1",
      params = list(pid)
    )
    if (nrow(cur) == 0L) {
      stop("Program not found.", call. = FALSE)
    }
    current_health <- cur$program_health[[1L]]

    health_before <- NA_character_
    health_after <- NA_character_

    if (!is.null(new_health) && nzchar(new_health) && new_health != "keep") {
      if (!(new_health %in% HEALTH_LEVELS)) {
        stop("Invalid Program Health value.", call. = FALSE)
      }
      if (new_health != current_health) {
        health_before <- current_health
        health_after <- new_health
        DBI::dbExecute(
          con,
          "UPDATE programs SET program_health = ?, updated_at = ? WHERE program_id = ?",
          params = list(new_health, ts, pid)
        )
      }
    }

    DBI::dbExecute(
      con,
      "INSERT INTO status_updates (
         program_id, author_id, body, health_before, health_after, created_at
       ) VALUES (?, ?, ?, ?, ?, ?)",
      params = list(pid, auth_id, clean_body, health_before, health_after, ts)
    )
  })

  invisible(TRUE)
}

db_edit_latest_status_update <- function(con, program_id, update_id, body) {
  pid <- parse_program_id(program_id)
  if (is.na(pid)) {
    stop("Invalid Program ID.", call. = FALSE)
  }
  upd_id <- as.integer(update_id)
  clean_body <- stringr::str_trim(as.character(body %||% ""))

  if (!nzchar(clean_body)) {
    stop("Status update text cannot be blank.", call. = FALSE)
  }

  latest <- DBI::dbGetQuery(
    con,
    "SELECT id FROM status_updates
     WHERE program_id = ?
     ORDER BY created_at DESC, id DESC
     LIMIT 1",
    params = list(pid)
  )

  if (nrow(latest) == 0L || latest$id[[1L]] != upd_id) {
    stop("Only the most recent status update can be edited.", call. = FALSE)
  }

  DBI::dbExecute(
    con,
    "UPDATE status_updates SET body = ?, edited_at = ? WHERE id = ? AND program_id = ?",
    params = list(clean_body, now_utc(), upd_id, pid)
  )

  invisible(TRUE)
}

db_save_knowledge <- function(con, program_id, content_md, author_id) {
  pid <- parse_program_id(program_id)
  if (is.na(pid)) {
    stop("Invalid Program ID.", call. = FALSE)
  }
  auth_id <- as.integer(author_id)
  if (is.na(auth_id)) {
    stop("An active actuary must be selected in 'Acting as'.", call. = FALSE)
  }
  clean_md <- as.character(content_md %||% "")
  ts <- now_utc()

  DBI::dbExecute(
    con,
    "INSERT INTO program_knowledge (program_id, content_md, updated_at, updated_by_id)
     VALUES (?, ?, ?, ?)
     ON CONFLICT(program_id) DO UPDATE SET
       content_md    = excluded.content_md,
       updated_at    = excluded.updated_at,
       updated_by_id = excluded.updated_by_id",
    params = list(pid, clean_md, ts, auth_id)
  )

  invisible(TRUE)
}
