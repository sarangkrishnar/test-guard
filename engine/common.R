fail <- function(msg) stop(msg, call. = FALSE)
read_one <- function(p) {
  x <- readLines(p, warn = FALSE, encoding = "UTF-8")
  if (length(x) != 1L || !nzchar(trimws(x))) fail("Invalid configuration file")
  trimws(x)
}
version <- function(x) {
  if (length(x) != 1L || is.na(x) || !grepl("^[1-9][0-9]*$", x)) fail("Invalid positive integer VERSION")
  v <- suppressWarnings(as.integer(x))
  if (is.na(v)) fail("VERSION exceeds integer range")
  v
}
git <- function(a, allowed = 0L, timeout = 0) {
  f <- tempfile(); on.exit(unlink(f))
  s <- system2("git", vapply(a, shQuote, ""), stdout = f, stderr = FALSE, timeout = timeout)
  if (!s %in% allowed) fail("Git command failed or timed out")
  readLines(f, warn = FALSE, encoding = "UTF-8")
}
neutral <- function(code) {
  n <- unique(c(git(c("rev-parse", "--local-env-vars")), "GIT_TERMINAL_PROMPT", "GCM_INTERACTIVE"))
  old <- Sys.getenv(n, unset = NA_character_); names(old) <- n
  on.exit({Sys.unsetenv(n); if (any(!is.na(old))) do.call(Sys.setenv, as.list(old[!is.na(old)]))}, add = TRUE)
  Sys.unsetenv(n)
  Sys.setenv(GIT_TERMINAL_PROMPT = "0", GCM_INTERACTIVE = "Never")
  force(code)
}
write_one <- function(x, p) {
  t <- tempfile(tmpdir = dirname(p)); on.exit(unlink(t))
  writeBin(charToRaw(paste0(paste(x, collapse = "\n"), "\n")), t)
  if (!file.rename(t, p)) fail("Cannot replace configuration file")
}
# retain the last confirmed version even when the network is unavailable
policy <- function(root, refresh = TRUE) {
  cache <- file.path(root, "source.git")
  path <- file.path(root, "latest-version.txt")
  latest <- version(read_one(path))
  online <- FALSE

  if (refresh) {
    online <- tryCatch(neutral({
      git(c(paste0("--git-dir=", cache), "fetch", "--quiet", "origin",
            "+refs/heads/main:refs/heads/main"), timeout = 12)
      TRUE
    }), error = function(e) FALSE)

    if (online) {
      confirmed <- neutral(git(c(paste0("--git-dir=", cache), "show",
                                 "refs/heads/main:VERSION")))
      current <- version(confirmed)
      if (current < latest) fail("Central version decreased; contact the maintainer.")
      latest <- current
      write_one(latest, path)
    }
  }
  list(latest = latest, online = online)
}

# packages are installed manually into the normal r user/site library.
deps <- function(release) {
  if (!requireNamespace("yaml", quietly = TRUE))
    fail("Required R package yaml is missing or cannot load. Open RStudio outside renv, run install.packages('yaml'), then retry. See required-packages.txt.")
  invisible(TRUE)
}
load_config <- function(path) {
  cfg <- yaml::read_yaml(path, eval.expr = FALSE)
  expected <- c("root", "remote")
  if (!is.list(cfg) || anyDuplicated(names(cfg)) || !setequal(names(cfg), expected) ||
     !all(vapply(cfg, function(x) is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x), TRUE)))
    fail("Invalid config.yaml; expected root and remote.")
  if (!identical(cfg$root, "C:/cdsc-pii-guard")) fail("This Windows pilot requires root C:/cdsc-pii-guard.")
  if (!grepl("^https://", cfg$remote))
    fail("Use approved HTTPS repository URLs in config.yaml.")
  cfg
}

# validate a release in the same r runtime used by the hooks
check_release <- function(release) {
  deps(release)
  version(read_one(file.path(release, "VERSION")))
  invisible(load_config(file.path(release, "config.yaml")))
  sys.source(file.path(release, "engine/scan.R"), envir = environment())
  rules <- load_rules(release)
  cat("[CDSC PII Guard] Packages and rules ready: ",
      sum(vapply(rules$rules, function(rule) rule$enabled, TRUE)),
      " active rules.\n", sep = "")
}
