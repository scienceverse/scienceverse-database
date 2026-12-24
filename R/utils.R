# (as in R 4.4 and later, for older R)
`%||%` <- function(a, b) if (is.null(a)) b else a
