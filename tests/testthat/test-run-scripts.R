# a folder that looks like a clone: it holds scripts/build_index.py
fake_clone <- function(env = parent.frame()) {
  dir <- withr::local_tempdir(.local_envir = env)
  dir.create(file.path(dir, "scripts"))
  for (f in c("build_index.py", "pcloud_code.py", "check_downloads.py")) {
    file.create(file.path(dir, "scripts", f))
  }
  dir
}

test_that("the clone is found in SCIENCEVERSE_DB_DIR, then in the working folder", {
  dir <- fake_clone()
  withr::local_envvar(SCIENCEVERSE_DB_DIR = dir)
  expect_equal(.svm_repo(), normalizePath(dir, winslash = "/"))

  withr::local_envvar(SCIENCEVERSE_DB_DIR = "")
  withr::local_dir(dir)
  expect_equal(.svm_repo(), normalizePath(dir, winslash = "/"))
})

test_that("a folder without the scripts is not taken for the clone", {
  withr::local_envvar(SCIENCEVERSE_DB_DIR = withr::local_tempdir())
  expect_error(.svm_repo(), "No clone of scienceverse-database")
})

test_that("a missing script is named", {
  withr::local_envvar(SCIENCEVERSE_DB_DIR = fake_clone())
  expect_error(.svm_script("nothing.py"), "The script nothing.py is not in")
})

test_that("run = FALSE shows the command and runs nothing", {
  withr::local_envvar(SCIENCEVERSE_DB_DIR = fake_clone(), SV_PYTHON = "python3")
  out <- capture.output(cmd <- sv_code_update(minutes = 5, dry_run = TRUE, run = FALSE))
  expect_match(cmd, "^python3 .*scripts/pcloud_code.py --minutes 5 --dry-run$")
  expect_equal(trimws(out), cmd)

  cmd <- capture.output(sv_zips_check(record = "work/r.json", local = "P:/x", run = FALSE))
  expect_match(cmd, "check_downloads.py --record work/r.json --minutes 60 --local P:/x")

  cmd <- capture.output(sv_nightly_start("downloads", minutes = 9, run = FALSE))
  expect_match(cmd, "^gh workflow run downloads.yml --repo scienceverse/scienceverse-database -f minutes=9")
})

test_that("the pCloud key must be set before a script that needs it runs", {
  withr::local_envvar(SCIENCEVERSE_DB_DIR = fake_clone(), PCLOUD_TOKEN = "", PCLOUD_HOST = "")
  expect_error(sv_code_update(), "The pCloud key is not set")
})
