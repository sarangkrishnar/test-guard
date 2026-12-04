# stable installed launcher, including interrupted-uninstall recovery.
local({
  root <- "C:/cdsc-pii-guard"
  if (file.exists(file.path(root, "uninstall.pending.rds"))) {
    source(file.path(root, "recovery/common.R"), local = TRUE)
    source(file.path(root, "recovery/registration.R"), local = TRUE)
    source(file.path(root, "recovery/uninstall.R"), local = TRUE)
    cat("[CDSC] An uninstall is pending.\n")
    answer <- if (interactive()) readline("Type UNINSTALL to resume: ") else {
      cat("Type UNINSTALL to resume: "); readLines(file("stdin"), n = 1L, warn = FALSE)
    }
    if (identical(trimws(answer), "UNINSTALL")) {
      oldwd <- getwd()
      setwd(tempdir())
      tryCatch(uninstall_guard(root), error = function(e) {
        message("[CDSC] Management failed: ", conditionMessage(e))
        if (!interactive()) quit(status = 1)
      }, finally = setwd(oldwd))
    } else cat("[CDSC] Removal cancelled.\n")
  } else {
    sha <- trimws(readLines(file.path(root, "active.txt"), warn = FALSE))
    if (length(sha) != 1L || !grepl("^[0-9a-f]{40}$", sha)) stop("Invalid guard release; use the original installer.")
    source(file.path(root, "releases", sha, "CDSC-PII-Guard.R"), local = TRUE)
  }
})
