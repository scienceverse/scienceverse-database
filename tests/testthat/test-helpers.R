test_that("pCloud's times are read whatever the computer's language", {
  t <- .svm_time(c("Tue, 22 Dec 2026 20:58:18 +0000", NA, "nonsense"))
  expect_equal(format(t[1], "%Y-%m-%d %H:%M:%S", tz = "UTC"), "2026-12-22 20:58:18")
  expect_true(all(is.na(t[2:3])))
})

test_that("papers get safe, distinct ids", {
  expect_equal(.sv_ids(c("a/b/paper one.pdf", "x/two.xml")), c("paper_one", "two"))
  expect_error(.sv_ids(c("a/p.pdf", "b/p.xml")), "Two papers have the same id: p")
  expect_error(.sv_ids(list(list(), list())), "Every paper needs a name or id")
})

test_that("rows from the search API become a data frame", {
  d <- .sv_df(list(list(id = "a", n = 1, tags = list("x", "y")), list(id = "b", n = NULL)))
  expect_equal(d$id, c("a", "b"))
  expect_equal(d$n, c(1, NA))
  expect_equal(d$tags, c("x; y", "NA"))
  expect_equal(nrow(.sv_df(list())), 0)
})
