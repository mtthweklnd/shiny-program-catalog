# R/seed.R
# Idempotent realistic actuarial insurance program seed dataset.

days_ago_utc <- function(days, hours = 14L) {
  ts <- Sys.time() - as.difftime(days, units = "days") - as.difftime(hours, units = "hours")
  format(ts, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
}

db_seed_if_empty <- function(db_path = DB_PATH) {
  with_db(function(con) {
    existing <- DBI::dbGetQuery(con, "SELECT COUNT(*) AS cnt FROM programs")$cnt[[1L]]
    if (existing > 0L) {
      return(invisible(FALSE))
    }

    DBI::dbWithTransaction(con, {
      # 1. Controlled Reference Lists -----------------------------------------
      profit_centers_def <- list(
        list(name = "Commercial Property",  code = "101"),
        list(name = "Casualty & Specialty", code = "201"),
        list(name = "Public Sector",        code = "301"),
        list(name = "Excess & Surplus",     code = "401")
      )
      pc_ids <- setNames(
        integer(length(profit_centers_def)),
        vapply(profit_centers_def, `[[`, character(1), "name")
      )
      for (i in seq_along(profit_centers_def)) {
        pc <- profit_centers_def[[i]]
        DBI::dbExecute(
          con,
          "INSERT OR IGNORE INTO profit_centers (name, business_code, sort_order) VALUES (?, ?, ?)",
          params = list(pc$name, pc$code, i)
        )
        pc_ids[[pc$name]] <- DBI::dbGetQuery(
          con,
          "SELECT id FROM profit_centers WHERE name = ?",
          params = list(pc$name)
        )$id[[1L]]
      }

      actuaries <- c(
        "Sarah Chen",
        "David Morales",
        "Priya Nair",
        "Thomas Lindholm",
        "Elena Kowalski"
      )
      act_ids <- setNames(integer(length(actuaries)), actuaries)
      for (i in seq_along(actuaries)) {
        DBI::dbExecute(
          con,
          "INSERT OR IGNORE INTO actuaries (name, sort_order) VALUES (?, ?)",
          params = list(actuaries[[i]], i)
        )
        act_ids[[actuaries[[i]]]] <- DBI::dbGetQuery(
          con,
          "SELECT id FROM actuaries WHERE name = ?",
          params = list(actuaries[[i]])
        )$id[[1L]]
      }

      categories_def <- list(
        list(name = "CAT",                tone = "crimson"),
        list(name = "Niche",              tone = "violet"),
        list(name = "Public Entity",      tone = "sky"),
        list(name = "Specialty Casualty", tone = "indigo"),
        list(name = "Workers Comp",       tone = "emerald")
      )
      cat_ids <- setNames(
        integer(length(categories_def)),
        vapply(categories_def, `[[`, character(1), "name")
      )
      for (i in seq_along(categories_def)) {
        cat_item <- categories_def[[i]]
        DBI::dbExecute(
          con,
          "INSERT OR IGNORE INTO categories (name, tone, sort_order) VALUES (?, ?, ?)",
          params = list(cat_item$name, cat_item$tone, i)
        )
        cat_ids[[cat_item$name]] <- DBI::dbGetQuery(
          con,
          "SELECT id FROM categories WHERE name = ?",
          params = list(cat_item$name)
        )$id[[1L]]
      }

      flags_def <- list(
        list(name = "Carrier Update",      tone = "navy"),
        list(name = "Adverse Development", tone = "rose"),
        list(name = "Pending Rate Change", tone = "amber"),
        list(name = "New Program",         tone = "teal"),
        list(name = "Rate Change Filed",   tone = "indigo")
      )
      flag_ids <- setNames(integer(length(flags_def)), vapply(flags_def, `[[`, character(1), "name"))
      for (i in seq_along(flags_def)) {
        f <- flags_def[[i]]
        DBI::dbExecute(
          con,
          "INSERT OR IGNORE INTO flags (name, tone, sort_order) VALUES (?, ?, ?)",
          params = list(f$name, f$tone, i)
        )
        flag_ids[[f$name]] <- DBI::dbGetQuery(
          con,
          "SELECT id FROM flags WHERE name = ?",
          params = list(f$name)
        )$id[[1L]]
      }

      # 2. Seed Programs ------------------------------------------------------
      seed_programs <- list(
        list(
          name = "Coastal Wind & Hail Commercial",
          pc = "Commercial Property", actuary = "Sarah Chen", category = "CAT",
          status = "Active", health = "Low",
          flags = c("Adverse Development", "Pending Rate Change", "Carrier Update"),
          updates = list(
            list(
              days = 4, author = "Sarah Chen", hb = "Medium", ha = "Low",
              body = "Q3 convective storm emergence pushed AY2025 gross loss ratio 9.4 pts above plan. Modeling +14.5% base rate indication and coastal deductible step-up ahead of Q1 carrier review."
            ),
            list(
              days = 39, author = "Sarah Chen", hb = NA_character_, ha = NA_character_,
              body = "Completed catastrophe model refresh (RMS v23) across Gulf and Atlantic counties; PML at 1-in-100 rose 6.2% due to TIV inflation."
            ),
            list(
              days = 88, author = "Thomas Lindholm", hb = "High", ha = "Medium",
              body = "Initial spring hail claims tracking above seasonal expectations; watching TX and OK wind/hail deductibles closely."
            )
          ),
          knowledge = paste(
            "### Downstream Data Feed Notes",
            "- **Bordereau cadence:** Monthly on the 5th business day; CAT peril splits feed the automated exposure roll-up.",
            "- **Rating engine quirk:** Coastal Tier-1 counties apply a separate wind/hail minimum deductible override table.",
            "",
            "### Key Contacts & Treaty Context",
            "- **Underwriting Lead:** M. Alvarez (Coastal Property Desk)",
            "- **Reinsurance:** Subject to $15M per-occurrence CAT XOL attachment; verify location geocoding before each renewal batch.",
            sep = "\n"
          ),
          knowledge_days = 6, knowledge_author = "Sarah Chen"
        ),
        list(
          name = "Municipal Transit Authority GL",
          pc = "Public Sector", actuary = "David Morales", category = "Public Entity",
          status = "Active", health = "Medium",
          flags = c("Rate Change Filed", "Carrier Update"),
          updates = list(
            list(
              days = 9, author = "David Morales", hb = NA_character_, ha = NA_character_,
              body = "Filed +8.2% GL rate revision across 14 core states in SERFF; carrier compliance requested supplemental severity trend exhibit by month-end."
            ),
            list(
              days = 52, author = "David Morales", hb = "High", ha = "Medium",
              body = "Two large auto-adjacent pedestrian BI claims reserved above $750K SIR threshold; moving health to Medium pending Q4 triangle review."
            )
          ),
          knowledge = paste(
            "### Program Structure",
            "- Self-insured retentions range from **$250K to $1M** per occurrence depending on fleet size.",
            "- State sovereign immunity caps apply in 9 of 14 active jurisdictions and must remain mapped in downstream loss-cap tables.",
            "",
            "### Actuarial Quirks",
            "- Fleet mileage exposure is audited annually in July; interim quarterly earned exposures use prior-year run-rate.",
            sep = "\n"
          ),
          knowledge_days = 14, knowledge_author = "David Morales"
        ),
        list(
          name = "Cold-Chain Logistics & Cargo",
          pc = "Commercial Property", actuary = "Priya Nair", category = "Niche",
          status = "Active", health = "High",
          flags = c("New Program"),
          updates = list(
            list(
              days = 6, author = "Priya Nair", hb = NA_character_, ha = NA_character_,
              body = "First 90 days of policy issuance completed smoothly. Bound premium at $4.1M (104% of launch pacing) with zero refrigeration-breakdown claims reported."
            ),
            list(
              days = 28, author = "Priya Nair", hb = NA_character_, ha = NA_character_,
              body = "Validated automated policy feed mapping for spoilage sub-limits and temperature-monitoring IoT credit factors."
            )
          ),
          knowledge = paste(
            "### Launch & Integration Reference",
            "- Uses **IoT telematics credit** (up to 7.5%) verified automatically at bind.",
            "- Loss triangle history is insufficient for standalone credibility; pricing currently blends industry inland marine benchmarks (70%) with MGA historical book (30%).",
            sep = "\n"
          ),
          knowledge_days = 11, knowledge_author = "Priya Nair"
        ),
        list(
          name = "Regional Contractors Workers Comp",
          pc = "Casualty & Specialty", actuary = "Thomas Lindholm", category = "Workers Comp",
          status = "Active", health = "High",
          flags = character(),
          updates = list(
            list(
              days = 12, author = "Thomas Lindholm", hb = NA_character_, ha = NA_character_,
              body = "Q3 reserve review confirmed 2.8 pts favorable indemnity development on AY2022–2023. NCCI loss cost updates loaded cleanly into rating tables."
            ),
            list(
              days = 61, author = "Thomas Lindholm", hb = NA_character_, ha = NA_character_,
              body = "Payroll audit true-ups averaging +3.1% across electrical and HVAC class codes; frequency continues benign."
            )
          ),
          knowledge = paste(
            "### Class Code Concentration",
            "- Top 3 NCCI class codes (`5190`, `5537`, `5183`) represent ~64% of total manual premium.",
            "- Downstream payroll feed reconciles quarterly against bureau unit stat filings.",
            sep = "\n"
          ),
          knowledge_days = 25, knowledge_author = "Thomas Lindholm"
        ),
        list(
          name = "Hospitality Excess Liability E&S",
          pc = "Excess & Surplus", actuary = "Elena Kowalski", category = "Specialty Casualty",
          status = "Active", health = "Low",
          flags = c("Adverse Development", "Pending Rate Change"),
          updates = list(
            list(
              days = 3, author = "Elena Kowalski", hb = "Medium", ha = "Low",
              body = "Social inflation driving higher defense & cost containment ratios on liquor-adjacent assault & battery claims. Recommending tightening attachment point from $1M to $2M and +18% minimum premium increase."
            ),
            list(
              days = 44, author = "Elena Kowalski", hb = NA_character_, ha = NA_character_,
              body = "Completed deep-dive on FL and NV venues; 4 excess layers pierced in last two quarters."
            )
          ),
          knowledge = paste(
            "### Underwriting & Attachment Controls",
            "- Non-admitted E&S paper allows rapid form endorsements without SERFF prior approval.",
            "- **Critical downstream flag:** Ensure `assault_battery_sublimit` indicator is populated for every bound excess policy; missing values default to full limits in downstream capital model.",
            sep = "\n"
          ),
          knowledge_days = 5, knowledge_author = "Elena Kowalski"
        ),
        list(
          name = "K-12 School District Cyber & E&O",
          pc = "Public Sector", actuary = "Priya Nair", category = "Public Entity",
          status = "Active", health = "Medium",
          flags = c("Pending Rate Change"),
          updates = list(
            list(
              days = 41, author = "Priya Nair", hb = NA_character_, ha = NA_character_,
              body = "MFA enforcement audit reached 91% of insured districts. Preparing annual cyber frequency refresh before July 1 school-year renewal wave."
            ),
            list(
              days = 95, author = "Priya Nair", hb = "High", ha = "Medium",
              body = "Ransomware extortion demand severity ticked up across mid-sized districts; monitoring notification expense inflation."
            )
          ),
          knowledge = paste(
            "### Renewal Seasonality",
            "- **78% of annual GWP** renews on **July 1** to align with public school fiscal budgets.",
            "- Requires MFA attestation code in policy feed prior to automatic renewal quote release.",
            sep = "\n"
          ),
          knowledge_days = 41, knowledge_author = "Priya Nair"
        ),
        list(
          name = "Artisan Food & Beverage Package",
          pc = "Casualty & Specialty", actuary = "Sarah Chen", category = "Niche",
          status = "Active", health = "High",
          flags = c("Rate Change Filed"),
          updates = list(
            list(
              days = 15, author = "Sarah Chen", hb = NA_character_, ha = NA_character_,
              body = "Modest +4.0% property inflation guard filing submitted for 2027 renewals; liability experience remains 5 pts better than target."
            )
          ),
          knowledge = paste(
            "### Coverage Notes",
            "- Packaged BOP combining property, product recall sublimit ($100K), and GL.",
            "- Downstream reporting groups craft breweries and specialty roasters under sub-segment `AFB-02`.",
            sep = "\n"
          ),
          knowledge_days = 32, knowledge_author = "Sarah Chen"
        ),
        list(
          name = "Seismic Commercial Difference-in-Conditions",
          pc = "Excess & Surplus", actuary = "Thomas Lindholm", category = "CAT",
          status = "Active", health = "High",
          flags = c("Carrier Update"),
          updates = list(
            list(
              days = 48, author = "Thomas Lindholm", hb = NA_character_, ha = NA_character_,
              body = "Carrier capacity allocation confirmed at $25M per risk for CA/PNW earthquake DIC; awaiting updated fronting fee schedule for Q1."
            ),
            list(
              days = 110, author = "Thomas Lindholm", hb = NA_character_, ha = NA_character_,
              body = "Aggregate accumulation check passed across Bay Area and LA Basin postal clusters."
            )
          ),
          knowledge = paste(
            "### Accumulation & Exposure Feed",
            "- Daily TIV accumulation feed triggers soft warning at **85% zonal capacity**.",
            "- Soft-story unreinforced masonry buildings are excluded automatically in underwriting rules.",
            sep = "\n"
          ),
          knowledge_days = 48, knowledge_author = "Thomas Lindholm"
        ),
        list(
          name = "Environmental Contractors Pollution Liability",
          pc = "Excess & Surplus", actuary = "Elena Kowalski", category = "Specialty Casualty",
          status = "Active", health = "Medium",
          flags = c("Carrier Update", "Pending Rate Change"),
          updates = list(
            list(
              days = 19, author = "Elena Kowalski", hb = NA_character_, ha = NA_character_,
              body = "Carrier requested PFAS exclusion wording standardization across all remediation accounts effective next renewal cycle. Updating pricing relativities for hazmat haulers."
            )
          ),
          knowledge = paste(
            "### Emerging Risk Tracking",
            "- Mandatory **PFAS endorsement code** required on all policies bound after Q1.",
            "- Long reporting tail (~4.5 years average lag); IBNR relies heavily on Bornhuetter-Ferguson method.",
            sep = "\n"
          ),
          knowledge_days = 20, knowledge_author = "Elena Kowalski"
        ),
        list(
          name = "Agri-Tech Equipment Breakdown",
          pc = "Commercial Property", actuary = "David Morales", category = "Niche",
          status = "Active", health = "High",
          flags = c("New Program"),
          updates = list(),
          knowledge = paste(
            "### Onboarding Checklist",
            "- Program approved by Product Committee; awaiting first production bordereau from MGA partner.",
            "- Automated downstream data feed layout verified in testing.",
            sep = "\n"
          ),
          knowledge_days = 2, knowledge_author = "David Morales"
        ),
        list(
          name = "Water & Utility District Property",
          pc = "Public Sector", actuary = "Sarah Chen", category = "Public Entity",
          status = "Active", health = "Medium",
          flags = character(),
          updates = list(
            list(
              days = 55, author = "Sarah Chen", hb = NA_character_, ha = NA_character_,
              body = "Completed replacement-cost valuation audit for pump stations; average insured value stepped up 7.8% across western districts."
            )
          ),
          knowledge = paste(
            "### Valuation & Engineering",
            "- Underground piping sublimit capped at $2.5M per scheduled location.",
            "- Engineering inspection reports are stored in underwriting SharePoint and keyed by policy number.",
            sep = "\n"
          ),
          knowledge_days = 60, knowledge_author = "Sarah Chen"
        ),
        list(
          name = "Healthcare Staffing Allied Liability",
          pc = "Casualty & Specialty", actuary = "Elena Kowalski", category = "Specialty Casualty",
          status = "Active", health = "Low",
          flags = c("Adverse Development", "Rate Change Filed"),
          updates = list(
            list(
              days = 8, author = "Elena Kowalski", hb = "Medium", ha = "Low",
              body = "Filed +16.0% rate increase in core states following two quarters of elevated claims-made severity on travel-nursing placements. Tightening prior-acts retroactive date guidelines."
            ),
            list(
              days = 64, author = "Elena Kowalski", hb = NA_character_, ha = NA_character_,
              body = "Reviewed tail coverage pricing; extended reporting period factor raised from 175% to 200% of expiring annual premium."
            )
          ),
          knowledge = paste(
            "### Claims-Made Nuances",
            "- Downstream reserving feed separates **incident-only notices** from formal claims; ensure `claim_status_code` mapping stays aligned with TPA exports.",
            "- Exposure base is FTE clinicians by specialty tier.",
            sep = "\n"
          ),
          knowledge_days = 10, knowledge_author = "Elena Kowalski"
        ),
        list(
          name = "Legacy Habitational Frame Property",
          pc = "Commercial Property", actuary = "Thomas Lindholm", category = "CAT",
          status = "Inactive", health = "Low",
          flags = c("Adverse Development"),
          updates = list(
            list(
              days = 75, author = "Thomas Lindholm", hb = NA_character_, ha = NA_character_,
              body = "Program placed into full run-off; non-renewal notices issued for remaining policies. Retaining record for downstream IBNR runoff tracking."
            )
          ),
          knowledge = paste(
            "### Run-Off Monitoring",
            "- No new or renewal business permitted after Q2.",
            "- Downstream claims feed remains active until all open AY2021–2025 fire/water claims close.",
            sep = "\n"
          ),
          knowledge_days = 75, knowledge_author = "Thomas Lindholm"
        ),
        list(
          name = "Small Fleet Courier Auto (Run-Off)",
          pc = "Casualty & Specialty", actuary = "David Morales", category = "Specialty Casualty",
          status = "Inactive", health = "Medium",
          flags = character(),
          updates = list(
            list(
              days = 120, author = "David Morales", hb = NA_character_, ha = NA_character_,
              body = "Portfolio transitioned to successor carrier; keeping inactive catalog entry so historical loss triangles remain mapped."
            )
          ),
          knowledge = paste(
            "### Historical Mapping",
            "- Closed to new business; 6 open BI claims remaining in runoff.",
            sep = "\n"
          ),
          knowledge_days = 120, knowledge_author = "David Morales"
        )
      )

      for (p in seed_programs) {
        created_ts <- days_ago_utc(160L)
        DBI::dbExecute(
          con,
          "INSERT INTO programs (
             name, profit_center_id, assigned_actuary_id, category_id,
             status, program_health, created_at, updated_at
           ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
          params = list(
            p$name,
            pc_ids[[p$pc]],
            act_ids[[p$actuary]],
            cat_ids[[p$category]],
            p$status,
            p$health,
            created_ts,
            created_ts
          )
        )

        pid <- as.integer(DBI::dbGetQuery(con, "SELECT last_insert_rowid() AS id")$id[[1L]])

        for (fname in p$flags) {
          DBI::dbExecute(
            con,
            "INSERT INTO program_flags (program_id, flag_id) VALUES (?, ?)",
            params = list(pid, flag_ids[[fname]])
          )
        }

        # Insert updates oldest-first so autoincrement IDs follow chronological order
        if (length(p$updates) > 0L) {
          for (u in rev(p$updates)) {
            DBI::dbExecute(
              con,
              "INSERT INTO status_updates (
                 program_id, author_id, body, health_before, health_after, created_at
               ) VALUES (?, ?, ?, ?, ?, ?)",
              params = list(
                pid,
                act_ids[[u$author]],
                u$body,
                u$hb,
                u$ha,
                days_ago_utc(u$days)
              )
            )
          }
        }

        DBI::dbExecute(
          con,
          "INSERT INTO program_knowledge (program_id, content_md, updated_at, updated_by_id)
           VALUES (?, ?, ?, ?)",
          params = list(
            pid,
            p$knowledge %||% "",
            if (!is.null(p$knowledge_days)) days_ago_utc(p$knowledge_days) else NA_character_,
            if (!is.null(p$knowledge_author)) act_ids[[p$knowledge_author]] else NA_integer_
          )
        )
      }
    })

    invisible(TRUE)
  }, db_path = db_path)
}
