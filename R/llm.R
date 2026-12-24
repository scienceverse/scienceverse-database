# ── The checks that ask a language model ─────────────────────────────────────
#' The checks that ask a language model
#'
#' On the server these use its small model, so sv_queue() leaves them out by
#' default and sv_llm_pass() runs them on this computer with the GPU's model.
#'
#' @format A character vector of module names.
#' @export
SV_LLM_MODULES <- c("power", "ethics_check")

# ── Second pass: the language-model checks on the GPU ────────────────────────
#' Run the language-model checks on this computer
#'
#' Runs the checks that ask a language model, with the model on the SURF GPU,
#' for papers whose other checks the server ran.
#'
#' Start the GPU first: sv_gpu(); gpu_start(); gpu_connect() (that sets
#' OLLAMA_BASE_URL and metacheck's model), and gpu_stop() when done: the GPU
#' costs 24 GPU-hours a day while it runs. Results are saved as
#' <dir>/llm/<id>.json, and a paper that has one is skipped.
#'
#' @param papers a paperlist (or list of papers)
#' @param dir a folder, usually the queue's
#' @param modules the checks
#' @param model the model, as metacheck's llm_model() names it
#' @export
sv_llm_pass <- function(papers, dir, modules = SV_LLM_MODULES,
                        model = Sys.getenv("SV_LLM_MODEL", "ollama/gpt-oss:120b-capped")) {
  if (!nzchar(Sys.getenv("OLLAMA_BASE_URL"))) {
    stop("No language model server: run sv_gpu(); gpu_start(); gpu_connect() first", call. = FALSE)
  }
  out <- file.path(dir, "llm")
  dir.create(out, recursive = TRUE, showWarnings = FALSE)
  ids <- .sv_ids(papers)
  metacheck::llm_model(model)
  metacheck::llm_max_calls(5000L)
  on.exit(metacheck::llm_use(FALSE), add = TRUE)
  for (i in seq_along(ids)) {
    f <- file.path(out, paste0(ids[i], ".json"))
    if (file.exists(f)) next
    started <- Sys.time()
    res <- lapply(modules, function(m) {
      metacheck::llm_use(TRUE)
      r <- tryCatch(metacheck::module_run(papers[[i]], m), error = function(e) e)
      if (inherits(r, "error")) {
        return(list(module = m, traffic_light = "fail", summary_text = conditionMessage(r)))
      }
      list(module = m, title = r$title, traffic_light = r$traffic_light,
           summary_text = r$summary_text, table = r$table, summary_table = r$summary_table)
    })
    writeLines(jsonlite::toJSON(list(model = model, modules = res,
                                     metacheck_version = as.character(utils::packageVersion("metacheck"))),
                                auto_unbox = TRUE, null = "null", na = "null", digits = NA),
               f, useBytes = TRUE)
    message(format(Sys.time(), "%H:%M"), " ", ids[i], " (", i, "/", length(ids), ", ",
            round(as.numeric(difftime(Sys.time(), started, units = "secs"))), " s)")
  }
  invisible(out)
}

# ── GPU ───────────────────────────────────────────────────────────────────────
#' Load the functions that start and stop the SURF GPU
#'
#' Loads bus_factor's surf_gpu.R, which starts and pauses the SURF GPU
#' workspace and opens the tunnel to its Ollama: gpu_status(), gpu_start(),
#' gpu_connect(), gpu_stop(). It needs SRC_API_KEY in your .Renviron and an
#' SSH key in your SRAM profile (see gpu.md in scienceverse/bus_factor).
#'
#' @param path the file surf_gpu.R (the setting SURF_GPU_R, or bus_factor in
#'   your git_repos folder)
#' @export
sv_gpu <- function(path = Sys.getenv("SURF_GPU_R", file.path(
  Sys.getenv("USERPROFILE", "~"), "OneDrive - TU Eindhoven", "git_repos", "bus_factor", "surf_gpu.R"))) {
  if (!file.exists(path)) {
    stop("No surf_gpu.R at ", path, ": clone scienceverse/bus_factor and set SURF_GPU_R ",
         "to its surf_gpu.R", call. = FALSE)
  }
  sys.source(path, envir = globalenv())
  message("Loaded gpu_status(), gpu_start(), gpu_connect(), gpu_stop()")
}
