valid_nhs <- function(x) {
  d <- as.integer(strsplit(gsub("[^0-9]", "", x), "")[[1]])
  if (length(d) != 10L) return(FALSE)
  k <- 11-sum(d[1:9]*10:2)%%11
  if (k == 11) k <- 0
  k != 10 && k == d[10]
}
load_rules <- function(release) {
  y <- yaml::read_yaml(file.path(release, "rules.yaml"), eval.expr = FALSE)
  if (!identical(y$schema_version, 1L) ||
     !is.numeric(y$max_bytes) || length(y$max_bytes) != 1L || !is.finite(y$max_bytes) || y$max_bytes < 1 ||
     !is.character(y$restricted_extensions) || !is.character(y$restricted_names) || !length(y$rules)) fail("Invalid rule schema")
  ids <- character()
  for (i in seq_along(y$rules)) {
    r <- y$rules[[i]]
    if (!is.list(r) || anyDuplicated(names(r))) fail("Invalid rule")
    if (is.null(r$enabled)) r$enabled <- TRUE
    if (!is.character(r$id) || length(r$id) != 1L || is.na(r$id) ||
        !grepl("^[A-Z0-9_-]+$", r$id) || r$id %in% ids ||
        !is.logical(r$enabled) || length(r$enabled) != 1L || is.na(r$enabled) ||
        !is.character(r$pattern) || length(r$pattern) != 1L ||
        is.na(r$pattern) || !nzchar(r$pattern) ||
        (!is.null(r$validator) && !identical(r$validator, "nhs_checksum"))) {
      fail("Invalid rule")
    }
    if (length(setdiff(names(r), c("id", "enabled", "pattern", "validator")))) {
      fail("Unknown rule field")
    }
    withCallingHandlers(grepl(r$pattern, "", perl = TRUE),
                        warning = function(w) fail("Invalid pattern"))
    ids <- c(ids, r$id)
    y$rules[[i]] <- r
  }
  y
}
scan_main <- function(mode, args, release) {
  y <- load_rules(release)
  findings <- character()
  flag <- function(label, line, id) {
    findings <<- c(findings, paste(label, line, id, sep = " | "))
  }

  # check each line against every enabled rule
  scan <- function(x, label) {
    lines <- strsplit(x, "\n", fixed = TRUE)[[1]]
    for (r in y$rules) {
      if (!r$enabled) next
      match_rule <- function(s) {
        if (is.null(r$validator)) return(grepl(r$pattern, s, perl = TRUE))
        matches <- regmatches(s, gregexpr(r$pattern, s, perl = TRUE))[[1]]
        any(vapply(matches, valid_nhs, TRUE))
      }
      hit <- which(vapply(lines, match_rule, TRUE))
      for (i in hit) flag(label, i, r$id)
    }
  }
  raw_git <- function(a) {
    f <- tempfile(); on.exit(unlink(f))
    s <- system2("git", vapply(a, shQuote, ""), stdout = f, stderr = FALSE)
    if (s != 0L) fail("Git read failed")
    readBin(f, "raw", n = file.info(f)$size)
  }
  txt <- function(a) rawToChar(raw_git(a))
  paths <- function(a) {
    b <- raw_git(a); e <- which(b == as.raw(0))
    if (!length(e)) return(character())
    start <- c(1L, head(e, -1L)+1L)
    vapply(seq_along(e), function(i) rawToChar(b[seq.int(start[i], e[i]-1L)]), "")
  }
  blob <- function(obj, p, label) {
    # a filename may itself contain pii. suppress it if any configured rule matches.
    before <- length(findings)
    scan(p, paste(label, "filename"))
    if (length(findings) == before) label <- encodeString(p, quote = '"')
    else label <- paste(label, "[filename redacted]")
    if (tolower(tools::file_ext(p)) %in% y$restricted_extensions || tolower(basename(p)) %in% y$restricted_names) {
      flag(label, "-", "RESTRICTED_FILE");return()
    }
    size <- as.numeric(txt(c("cat-file", "-s", obj)))
    if (!is.finite(size) || size > y$max_bytes) {flag(label, "-", "SIZE_LIMIT");return()}
    b <- raw_git(c("cat-file", "blob", obj))
    if (any(b == as.raw(0))) {flag(label, "-", "BINARY");return()}
    x <- iconv(rawToChar(b), from = "UTF-8", to = "UTF-8", sub = NA)
    if (is.na(x)) {flag(label, "-", "ENCODING");return()}
    scan(x, label)
  }
  commit <- function(sha) {
    scan(txt(c("show", "-s", "--format=%B", sha)), "commit message")
    pp <- unique(paths(c("diff-tree", "--root", "-m", "-r", "--no-commit-id", "--name-only", "--no-renames", "--diff-filter=ACMT", "-z", sha)))
    for (i in seq_along(pp)) blob(paste0(sha, ":", pp[i]), pp[i], paste0("commit file ", i))
  }
  if (mode == "staged") {
    pp <- paths(c("diff", "--cached", "--name-only", "--no-renames", "--diff-filter=ACMT", "-z"))
    for (i in seq_along(pp)) blob(paste0(":", pp[i]), pp[i], paste0("staged file ", i))
  } else if (mode == "message") {
    scan(paste(readLines(args[1], warn = FALSE, encoding = "UTF-8"), collapse = "\n"), "commit message")
  } else if (mode == "push") {
    for (line in readLines(args[1], warn = FALSE)) {
      f <- strsplit(trimws(line), "\\s+")[[1]]
      if (length(f) != 4L || !all(grepl("^[0-9a-f]{40}$", f[c(2, 4)]))) fail("Invalid push input")
      if (grepl("^0+$", f[2])) next
      range <- if (grepl("^0+$", f[4])) f[2] else paste0(f[4], "..", f[2])
      ids <- git(c("rev-list", range))
      for (id in ids[nzchar(ids)]) commit(id)
    }
  } else fail("Unknown scan mode")
  if (length(findings)) {
    operation <- if (mode == "push") "PUSH" else "COMMIT"
    cat("[CDSC PII Guard] ", operation, " BLOCKED\n", sep = "")
    cat("File | Line | Rule\n")
    cat(paste(unique(findings), collapse = "\n"), "\n", sep = "")
    cat("Remove sensitive information and retry.\n")
    return(1L)
  }
  cat("[CDSC PII Guard] PASS\n")
  0L
}
