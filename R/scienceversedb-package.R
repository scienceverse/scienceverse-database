#' scienceversedb: the Scienceverse Database and metacheck's SURF server, from R
#'
#' One function per task. Each file of the package holds one group:
#'
#' **Using the server and the database** (`server.R`, `queue.R`, `llm.R`,
#' `search.R`). They do what the report sites (psyarxiv_metacheck and the
#' others) do, in a form you can use for any set of papers.
#' \describe{
#'   \item{Server}{[sv_health()], [sv_modules()], [sv_free()]; [sv_send()]
#'     gives a job id; [sv_status()], [sv_wait()], [sv_result()],
#'     [sv_files()], [sv_rocrate()]; [sv_check()] sends, waits and gives the
#'     result.}
#'   \item{Queue}{[sv_queue()] sends every paper once, a few at a time, only
#'     when the server has room (start it again to continue);
#'     [sv_queue_corpus()] does the same for a corpus of scienceverse/papers;
#'     [sv_queue_status()], [sv_results()].}
#'   \item{Second pass}{[sv_llm_pass()] runs the checks in [SV_LLM_MODULES]
#'     on this computer with the GPU's model; [sv_gpu()] loads the functions
#'     that start and stop the SURF GPU.}
#'   \item{Search}{[sv_sql()], [sv_search()], [sv_study()],
#'     [sv_studies_using()], [sv_studies_measuring()], [sv_studies_citing()].}
#' }
#'
#' **The upkeep of the database** (`run-scripts.R`, `pcloud.R`,
#' `store-files.R`, `crates.R`, `corpus.R`, `site.R`, `nightly.R`).
#' MAINTENANCE.md in the repository walks through a full round in order.
#' \describe{
#'   \item{Key}{[sv_pcloud_key()] sets the pCloud key for this R session.}
#'   \item{The store}{[sv_store_list()] lists every study folder on pCloud;
#'     [sv_store_status()] says what is missing or out of date.}
#'   \item{Code and zips}{[sv_code_update()] writes code.jsonl.gz where it is
#'     missing or old; [sv_zips_check()] downloads each files.zip and tests
#'     it; [sv_zips_clean()] trims old files.zip.}
#'   \item{Crates}{[sv_preprint_papers()], [sv_crates_rewrite()],
#'     [sv_tasks_add()].}
#'   \item{Corpus}{[sv_corpus_send()] sends a journal corpus through the SURF
#'     server.}
#'   \item{Website}{[sv_site_build()], [sv_site_view()].}
#'   \item{GitHub runs}{[sv_nightly_start()], [sv_nightly_runs()].}
#' }
#' The upkeep functions start the scripts in the repository's `scripts/`
#' folder, which the nightly GitHub runs also use. Those scripts are not part
#' of the installed package: the functions run them from a clone of the
#' repository, found in the setting `SCIENCEVERSE_DB_DIR` or, when that is not
#' set, in R's working folder. Every function that starts a script takes
#' `run = FALSE`, which shows the command it would run instead of running it.
#'
#' **Settings**, with their defaults:
#' \describe{
#'   \item{METACHECK_SERVER_URL}{https://metacheckserve.metacheck.src.surf-hosted.nl/api}
#'   \item{SCIENCEVERSE_API_URL}{https://metacheckserve.metacheck.src.surf-hosted.nl/scienceverse-api}
#'   \item{SCIENCEVERSE_DB_DIR}{the clone of the repository (default: R's working folder)}
#'   \item{SURF_GPU_R}{bus_factor's surf_gpu.R (see [sv_gpu()])}
#'   \item{PCLOUD_TOKEN, PCLOUD_HOST}{the pCloud key (see [sv_pcloud_key()])}
#' }
#'
#' **Keys.** The server and the search API are public and need no key. Your
#' own keys stay in your .Renviron and are only sent when you ask
#' (`use_my_keys = TRUE` in [sv_send()]). Never put a key in a file of this
#' package.
#'
#' **Needs** metacheck (branch dev) to send paper objects, for the second pass
#' and for the crate steps; Python 3 with the module zstandard for the
#' website; the GitHub command gh for the nightly runs.
#'
#' @keywords internal
"_PACKAGE"
