# ── Search the Scienceverse Database ─────────────────────────────────────────
# The database's tables are described in scripts/build_api_db.py; metacheck
# (0.6.0.11 and later) has the same searches as scienceverse_search(),
# scienceverse_table() and scienceverse_sql(). These work with any metacheck,
# and add a few questions we often ask.

#' Any read-only SQL query on the Scienceverse Database
#'
#' At most 1000 rows, and the server stops a query after 5 seconds.
#'
#' @param sql the query
#' @param params values for the names written as :name in the query, as a
#'   named list
#' @returns a data frame
#' @export
sv_sql <- function(sql, params = list()) {
  req <- .sv_req(paste0(.sv_api(), "/scienceverse/-/query.json"), 120)
  req <- do.call(httr2::req_url_query, c(list(req, sql = sql, `_shape` = "objects"), params))
  body <- .sv_json(httr2::req_perform(req), "The search API")
  if (isFALSE(body$ok)) stop("The search API: ", body$error, call. = FALSE)
  if (isTRUE(body$truncated)) warning("Only the first ", length(body$rows), " rows", call. = FALSE)
  .sv_df(body$rows)
}

.sv_df <- function(rows) {
  if (!length(rows)) return(data.frame())
  cols <- unique(unlist(lapply(rows, names)))
  as.data.frame(stats::setNames(lapply(cols, function(k) {
    v <- lapply(rows, function(r) r[[k]] %||% NA)
    if (all(vapply(v, function(x) is.numeric(x) || (length(x) == 1 && is.na(x)), TRUE))) unlist(v)
    else vapply(v, function(x) paste(as.character(x), collapse = "; "), "")
  }), cols), check.names = FALSE)
}

#' The search the website does
#'
#' At most 1000 results, best first.
#'
#' @param q words, a prefix (anx*) or a phrase ("strongly agree")
#' @param what "variables", "scales", "studies", "code" or "references"
#' @returns a data frame
#' @export
sv_search <- function(q, what = c("variables", "scales", "studies", "code", "references")) {
  what <- match.arg(what)
  req <- .sv_req(paste0(.sv_api(), "/scienceverse/search_", what, ".json"), 120) |>
    httr2::req_url_query(q = q, `_shape` = "objects")
  body <- .sv_json(httr2::req_perform(req), "The search API")
  .sv_df(body$rows)
}

#' Everything about one study
#'
#' @param id the study's id as on the website, such as "psyarxiv-egra2_v3"
#' @returns a list of tables: study, authors, files, variables, scales,
#'   code_files, references
#' @export
sv_study <- function(id) {
  q <- function(table, cols = "*") {
    sv_sql(paste0("select ", cols, " from ", table, " where study_id = :id"), list(id = id))
  }
  list(study = q("studies"), authors = q("authors"), files = q("files"),
       variables = q("variables"), scales = q("scales"), code_files = q("code_files"),
       references = q("study_references"))
}

#' The studies whose code loads an R or Python package
#'
#' @param package the package's name (the whole name: lme4 does not find
#'   lme4breeze)
#' @returns a data frame
#' @export
sv_studies_using <- function(package) {
  d <- sv_sql("select study_id, title, doi, packages from studies where packages like :p order by study_id",
              list(p = paste0("%", package, "%")))
  if (!nrow(d)) return(d)
  # the whole name, not part of another (lme4 is not lme4breeze)
  keep <- vapply(strsplit(d$packages, "[^A-Za-z0-9._]+"), function(p) package %in% p, TRUE)
  d[keep, , drop = FALSE]
}

#' The studies with a variable that matches some words
#'
#' Searches the names, labels and questions of the variables (full-text
#' search; prefix* and "phrases" work).
#'
#' @param words what to search for
#' @returns a data frame with the number of such variables per study
#' @export
sv_studies_measuring <- function(words) {
  sv_sql(paste("select v.study_id, s.title, count(*) as n_variables,",
               "group_concat(distinct v.name) as variables",
               "from variables v join studies s on s.study_id = v.study_id",
               "where v.variable_id in (select rowid from variables_fts where variables_fts match :q)",
               "group by v.study_id order by n_variables desc"),
         list(q = words))
}

#' The studies whose paper cites a work
#'
#' @param doi the work's DOI (with or without https://doi.org/)
#' @returns a data frame
#' @export
sv_studies_citing <- function(doi) {
  doi <- tolower(sub("^https?://(dx\\.)?doi\\.org/", "", doi))
  sv_sql(paste("select r.study_id, s.title, s.doi from study_references r",
               "join studies s on s.study_id = r.study_id",
               "where lower(r.doi) = :doi order by r.study_id"),
         list(doi = doi))
}
