# ── A journal corpus ──────────────────────────────────────────────────────────

#' Send a journal corpus through the SURF server
#'
#' Starts scripts/server_corpus.R. Every paper of a corpus of
#' scienceverse/papers (metacheck's papers_load(): the publisher's XML when
#' the corpus has it, else the version read from the PDF) goes to the server
#' as a check with database = true. The server downloads the paper's
#' repositories, runs the checks, writes the crate, and stores everything in
#' metacheck_downloads/<site>/<id>/ on pCloud itself; the next nightly build
#' puts it on the website. At most `places` papers are on the server at a
#' time, so the report sites keep room. Each paper's outcome is saved in
#' `state`, and a paper with an outcome is skipped when it is run again;
#' delete its file to send it again. The authors' code is not run.
#'
#' @param site the source's name on pCloud and the website, such as "joc"
#' @param corpus the corpus, such as "joc_xml_publisher"
#' @param fallback a second corpus for the papers the first lacks, such as "joc"
#' @param state the folder for the outcomes (default: server_runs/<site>)
#' @param places at most this many papers on the server at once
#' @param only send only the first n papers without an outcome (a test)
#' @param run FALSE: show the command and run nothing
#' @export
sv_corpus_send <- function(site, corpus, fallback = NULL, state = NULL, places = 2, only = NULL, run = TRUE) {
  .svm_run(.svm_rscript(), c(.svm_script("server_corpus.R"), site, corpus, fallback,
                             if (!is.null(state)) c("--state", state), "--places", places,
                             if (!is.null(only)) c("--only", only)), run = run)
}
