# The upkeep functions start the scripts of this repository (scripts/*.py and
# scripts/*.R), which the nightly GitHub runs also use, so there is one copy
# of each step. The scripts are not part of the installed package: the
# functions run them from a clone of the repository, and in its folder.

# ── Where things are ──────────────────────────────────────────────────────────

# The clone of scienceverse-database the scripts are run from.
.svm_repo <- function() {
  # 1. a folder named in the setting SCIENCEVERSE_DB_DIR, when it is set
  dir <- Sys.getenv("SCIENCEVERSE_DB_DIR")
  # 2. otherwise the working folder, if it holds the scripts
  if (!nzchar(dir)) dir <- getwd()
  # the folder must hold scripts/build_index.py, or it is not the clone
  if (!file.exists(file.path(dir, "scripts", "build_index.py"))) {
    stop("No clone of scienceverse-database found at ", dir,
         ". Set SCIENCEVERSE_DB_DIR to the clone's folder, or make it R's working folder.",
         call. = FALSE)
  }
  normalizePath(dir, winslash = "/")
}

# The full path of one script, which must exist.
.svm_script <- function(name) {
  path <- file.path(.svm_repo(), "scripts", name)
  if (!file.exists(path)) stop("The script ", name, " is not in ", dirname(path), call. = FALSE)
  path
}

# The Python program: SV_PYTHON when set; else "python" on Windows (where
# python3 is often a shortcut to the Microsoft Store) and "python3" elsewhere.
.svm_python <- function() {
  Sys.getenv("SV_PYTHON", if (.Platform$OS.type == "windows") "python" else "python3")
}

# (Python runs the scripts without -I: they load their helpers from their own
# folder, such as check_downloads.py's build_index, which -I would prevent.)

# Rscript of the R that is running now, so the R scripts run with the same R.
.svm_rscript <- function() {
  file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
}

# The R library metacheck is installed in, which the crate scripts take as
# their first argument (they load metacheck from exactly there).
.svm_lib <- function(lib = NULL) {
  # a library given by the caller wins
  if (!is.null(lib)) return(normalizePath(lib, winslash = "/"))
  # then the setting METACHECK_LIB
  if (nzchar(Sys.getenv("METACHECK_LIB"))) return(normalizePath(Sys.getenv("METACHECK_LIB"), winslash = "/"))
  # then the library this R session would load metacheck from
  pkg <- tryCatch(find.package("metacheck"), error = function(e) NULL)
  if (is.null(pkg)) stop("metacheck is not installed; install it from the branch dev, ",
                         "or give lib = the library it is in", call. = FALSE)
  normalizePath(dirname(pkg), winslash = "/")
}

# ── Running a script ──────────────────────────────────────────────────────────

# One command, run in the clone's folder, with its output shown as it comes.
#   cmd, args   the program and its arguments, each argument one string
#   env         settings for this command only, as c(NAME = "value")
#   run         FALSE: give the command as text and run nothing
# Returns, invisibly, the exit status (0 is success) and the output.
.svm_run <- function(cmd, args, env = NULL, run = TRUE) {
  # the command as one line of text, with quotation marks around arguments
  # that hold spaces, as a terminal needs them
  quote <- function(x) ifelse(grepl("[ ;&|<>]", x), shQuote(x, type = "cmd"), x)
  shown <- paste(c(if (length(env)) paste0(names(env), "=", quote(env)), quote(cmd), quote(args)),
                 collapse = " ")
  # run = FALSE: only show what would be run
  if (!run) {
    cat(shown, "\n")
    return(invisible(shown))
  }
  # the settings in env are added to those of this R session; the pCloud
  # key, when it is set, passes on with them, so it is never written out
  message("Running: ", shown)
  res <- processx::run(cmd, args, wd = .svm_repo(), env = c("current", env), echo = TRUE,
                       stderr_to_stdout = TRUE, error_on_status = FALSE)
  # a script that ended with an error is reported, not hidden
  if (res$status != 0) warning(basename(cmd), " ended with exit status ", res$status,
                               "; see the output above", call. = FALSE)
  invisible(list(status = res$status, output = res$stdout))
}

# Several copies of one R script side by side (the crate scripts split their
# work with <worker> <workers>). Each copy writes its output to its own file
# next to its log; the function waits until all have ended and says how many
# lines each has written.
.svm_run_workers <- function(args_of, workers, env = NULL, run = TRUE, out_of) {
  # run = FALSE: show the command of each copy
  if (!run) {
    for (i in seq_len(workers)) .svm_run(.svm_rscript(), args_of(i), env, run = FALSE)
    return(invisible(NULL))
  }
  # start every copy; processx keeps them running while R waits
  procs <- lapply(seq_len(workers), function(i) {
    message("Starting worker ", i, " of ", workers, "; its output goes to ", out_of(i))
    processx::process$new(.svm_rscript(), args_of(i), wd = .svm_repo(), env = c("current", env),
                          stdout = out_of(i), stderr = "2>&1")
  })
  # every 5 seconds: has every copy ended? Once a minute: how many lines
  # each copy has written so far
  tick <- 0
  while (any(vapply(procs, function(p) p$is_alive(), TRUE))) {
    Sys.sleep(5)
    tick <- tick + 1
    if (tick %% 12 != 0) next
    lines <- vapply(seq_len(workers), function(i) {
      if (file.exists(out_of(i))) length(readLines(out_of(i), warn = FALSE)) else 0L
    }, 1L)
    message(format(Sys.time(), "%H:%M"), "  lines written per worker: ", paste(lines, collapse = ", "))
  }
  # the exit status of each copy (0 is success)
  status <- vapply(procs, function(p) p$get_exit_status(), 1L)
  if (any(status != 0)) warning("worker(s) ", paste(which(status != 0), collapse = ", "),
                                " ended with an error; see their output files", call. = FALSE)
  invisible(status)
}

# Stop with a clear message when the pCloud key is not set.
.svm_need_key <- function() {
  if (!nzchar(Sys.getenv("PCLOUD_TOKEN")) || !nzchar(Sys.getenv("PCLOUD_HOST"))) {
    stop("The pCloud key is not set: run sv_pcloud_key() first, or set PCLOUD_TOKEN ",
         "and PCLOUD_HOST in your .Renviron", call. = FALSE)
  }
}
