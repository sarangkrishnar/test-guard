# open this file in rstudio and click source; or run rscript --vanilla with its path.
main <- function() {
  # find this script rather than depending on the project working directory.
  arg <- grep("^--file=", commandArgs(FALSE), value = TRUE)
  frames <- sys.frames()
  files <- unlist(lapply(frames, function(f) if (!is.null(f$ofile)) as.character(f$ofile)))
  here <- if (length(files)) dirname(normalizePath(tail(files, 1))) else
    if (length(arg)) dirname(normalizePath(sub("^--file=", "", arg[1]))) else stop("Use RStudio Source or Rscript.")
  source(file.path(here, "engine/common.R"), local = TRUE)
  source(file.path(here, "engine/registration.R"), local = TRUE)
  source(file.path(here, "engine/uninstall.R"), local = TRUE)
  # stable launcher location is needed even when yaml is missing or damaged.
  root <- "C:/cdsc-pii-guard"
  include <- file.path(root, "gitconfig"); hooks <- file.path(root, "hooks")
  owner <- file.path(root, "owner.txt")
  owned <- function() file.exists(owner) && identical(read_one(owner), "CDSC-GUARD-V1-DEMO")
  input <- if (!interactive()) file("stdin", open = "r") else NULL
  if (!is.null(input)) on.exit(close(input), add = TRUE)
  ask <- function(prompt) {
    if (interactive()) return(trimws(readline(prompt)))
    cat(prompt); flush.console()
    x <- readLines(input, n = 1L, warn = FALSE)
    if (length(x)) trimws(x) else ""
  }
  oldwd <- getwd(); on.exit(setwd(oldwd), add = TRUE)
  setwd(tempdir())
  # do not operate with a project-specific git environment.
  n <- git(c("rev-parse", "--local-env-vars"))
  saved <- Sys.getenv(n, unset = NA_character_); names(saved) <- n
  on.exit({Sys.unsetenv(n); if (any(!is.na(saved))) do.call(Sys.setenv, as.list(saved[!is.na(saved)]))}, add = TRUE)
  Sys.unsetenv(setdiff(n, "GIT_CONFIG_GLOBAL"))
  includes <- function() git(c("config", "--global", "--get-all", "include.path"), allowed = c(0L, 1L))
  effective <- function() git(c("config", "--get", "core.hooksPath"), allowed = c(0L, 1L))
  active <- function() {
    sha <- read_one(file.path(root, "active.txt"))
    if (!grepl("^[a-f0-9]{40}$", sha)) fail("Invalid active release")
    file.path(root, "releases", sha)
  }
  r <- normalizePath(file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript"), winslash = "/", mustWork = TRUE)
  r_user <- normalizePath(path.expand("~"), winslash = "/", mustWork = TRUE)
  check_runtime <- function(rel, executable = r, user = r_user) {
    old <- Sys.getenv("R_USER", unset = NA_character_)
    on.exit(if (is.na(old)) Sys.unsetenv("R_USER") else Sys.setenv(R_USER = old))
    Sys.setenv(R_USER = user)
    system2(executable, c("--vanilla", shQuote(file.path(rel, "engine/run.R")), "check", shQuote(rel)))
  }
  cat("1. Install / Update   2. Uninstall   3. Status   4. Exit\n")
  choice <- ask("Choose option: ")
  if (!length(choice) || choice == "4") return(invisible(NULL))
  if (choice == "3") {
    if (!owned()) {
      cat("[CDSC PII Guard] Not installed.\n")
      return()
    }
    rel <- active()
    installed <- version(read_one(file.path(rel, "VERSION")))
    cat("Installed version: ", installed, "\n", sep = "")
    state <- policy(root)
    cat(if (state$online) "Latest version: " else "Last confirmed version (offline): ",
        state$latest, "\n", sep = "")
    verify_contexts(hooks)
    required_hooks <- c("pre-commit", "commit-msg", "pre-push", "dispatch.sh")
    if (!all(file.exists(file.path(hooks, required_hooks)))) fail("Guard hooks missing; reinstall.")
    if (check_runtime(rel, read_one(file.path(root, "rscript.txt")),
                      read_one(file.path(root, "r-user.txt"))) != 0L) {
      fail("Runtime check failed.")
    }
    cat(if (installed != state$latest) "Guard status: UPDATE REQUIRED\n"
        else "Guard status: ACTIVE (global configuration)\n")
    return()
  }
  if (choice == "2") {
    if (!owned()) fail("Not a v1 installation; use the previous manager to uninstall first")
    if (!identical(ask("Complete removal disables protection. Type UNINSTALL: "), "UNINSTALL")) return()
    uninstall_guard(root)
    return(invisible(NULL))
  }
  if (choice != "1" || !identical(toupper(ask("Install or update guard? [Y/N]: ")), "Y")) return()
  if (file.exists(file.path(root, "uninstall.pending.rds"))) fail("Uninstallation pending. Choose Uninstall to resume first.")
  deps(here)
  cfg <- load_config(file.path(here, "config.yaml"))
  url <- cfg$remote
  if (dir.exists(root) && !owned()) fail("Previous or unowned directory; uninstall previous guard first")
  if (!dir.exists(root)) {
    if (!dir.create(root, recursive = TRUE)) fail("Cannot create guard directory")
    write_one("CDSC-GUARD-V1-DEMO", owner)
    save_registrations(root, list())
  }
  if (file.exists(file.path(root, "active.txt")) && !file.exists(file.path(root, "registrations.rds"))) fail("Legacy pilot detected. Uninstall v0.4.1 and remove manual registration first.")
  dir.create(file.path(root, "releases"), showWarnings = FALSE)
  cache <- file.path(root, "source.git")
  if (!dir.exists(cache)) {
    git(c("init", "--bare", cache)); git(c(paste0("--git-dir=", cache), "remote", "add", "origin", url))
  }
  if (!identical(git(c(paste0("--git-dir=", cache), "remote", "get-url", "origin")), url)) fail("Unexpected remote")
  git(c(paste0("--git-dir=", cache), "fetch", "origin", "+refs/heads/main:refs/heads/main"), timeout = 120)
  sha <- git(c(paste0("--git-dir=", cache), "rev-parse", "refs/heads/main"))
  if (!grepl("^[0-9a-f]{40}$", sha)) fail("Invalid release")
  # record the confirmed version before validating the update
  v <- version(git(c(paste0("--git-dir=", cache), "show", paste0(sha, ":VERSION"))))
  cache_path <- file.path(root, "latest-version.txt")
  if (file.exists(cache_path) && v < version(read_one(cache_path))) {
    fail("Central version decreased; contact the maintainer.")
  }
  write_one(v, cache_path)
  dest <- file.path(root, "releases", sha)
  activated <- FALSE
  on.exit({
    if (!activated && dir.exists(dest)) {
      active_path <- file.path(root, "active.txt")
      still_active <- file.exists(active_path) &&
        identical(tryCatch(read_one(active_path), error = function(e) ""), sha)
      if (!still_active) unlink(dest, recursive = TRUE, force = TRUE)
    }
  }, add = TRUE)
  if (!dir.exists(dest)) {
    stage <- tempfile("release-", tmpdir = file.path(root, "releases")); dir.create(stage)
    on.exit(unlink(stage, recursive = TRUE), add = TRUE)
    zip <- tempfile(fileext = ".zip"); on.exit(unlink(zip), add = TRUE)
    git(c(paste0("--git-dir=", cache), "archive", "--format=zip", paste0("--output=", zip), sha))
    unzip(zip, exdir = stage)
    if (!file.rename(stage, dest)) fail("Cannot create release")
  }
  v <- version(read_one(file.path(dest, "VERSION")))
  if (file.exists(file.path(root, "active.txt")) && v < version(read_one(file.path(active(), "VERSION")))) fail("Downgrade refused")
  # validate using the candidate release in the same vanilla r runtime as the hooks.
  status <- check_runtime(dest)
  if (!identical(as.integer(status), 0L)) fail("Candidate dependency or configuration check failed. See required-packages.txt.")
  release_cfg <- load_config(file.path(dest, "config.yaml"))
  if (!identical(release_cfg$remote, url)) fail("Central release changed its source URL; review the configuration.")
  required <- c("hooks/dispatch.sh", "hooks/pre-commit", "hooks/commit-msg", "hooks/pre-push", "engine/run.R")
  if (!all(file.exists(file.path(dest, required)))) fail("Incomplete release")
  # install hook wrappers and dispatcher
  {
    dir.create(hooks, showWarnings = FALSE)
    if (!all(file.copy(list.files(file.path(dest, "hooks"), full.names = TRUE), hooks, overwrite = TRUE))) fail("Hook copy failed")
    forwarding <- c("applypatch-msg", "pre-applypatch", "post-applypatch", "pre-merge-commit",
      "prepare-commit-msg", "post-commit", "pre-rebase", "post-checkout", "post-merge",
      "pre-receive", "update", "proc-receive", "post-receive", "post-update", "reference-transaction",
      "push-to-checkout", "pre-auto-gc", "post-rewrite", "sendemail-validate", "post-index-change",
      "p4-changelist", "p4-prepare-changelist", "p4-post-changelist", "p4-pre-submit")
    for (n in forwarding) write_one(c("#!/bin/sh",
      paste0('exec "$(dirname "$0")/dispatch.sh" "', n, '" "$@"')), file.path(hooks, n))
    Sys.chmod(list.files(hooks, full.names = TRUE), "0755")
  }
  recovery <- file.path(root, "recovery"); dir.create(recovery, showWarnings = FALSE)
  if (!all(file.copy(file.path(dest, "engine", c("common.R", "registration.R", "uninstall.R")), recovery, overwrite = TRUE)))
    fail("Cannot install recovery manager.")
  if (!file.copy(file.path(dest, "Manage.R"), file.path(root, "Manage.R"), overwrite = TRUE)) fail("Manager launcher copy failed")
  write_one(r, file.path(root, "rscript.txt"))
  write_one(r_user, file.path(root, "r-user.txt"))
  git(c("config", "--file", include, "core.hooksPath", hooks))
  # activate only after both environments are verified. keep old release on failed registration.
  prior <- registered_paths(root)
  register_all(root, include, hooks)
  tryCatch(write_one(sha, file.path(root, "active.txt")), error = function(e) {
    now <- registered_paths(root)
    extra <- if (length(now) > length(prior)) now[seq.int(length(prior)+1L, length(now))] else list()
    for (rec in rev(extra)) remove_registration(rec, include)
    save_registrations(root, prior)
    for (rec in extra) unlink(rec$backup)
    stop(e)
  })
  activated <- TRUE

  # remove old release folders only after the new release is active
  release_dirs <- list.dirs(file.path(root, "releases"),
                            recursive = FALSE, full.names = TRUE)
  old_releases <- release_dirs[basename(release_dirs) != sha]
  for (old in old_releases) {
    if (!grepl("^[a-f0-9]{40}$|^release-[A-Za-z0-9]+$", basename(old))) next
    if (nzchar(Sys.readlink(old)) && !is.na(Sys.readlink(old))) next
    if (unlink(old, recursive = TRUE, force = TRUE) != 0L || dir.exists(old)) {
      warning("Old release could not be removed; retry Install / Update.")
    }
  }
  cat("[CDSC PII Guard] Installation successful.\nVersion: ", v,
      "\nProtection is configured.\n", sep = "")
}
tryCatch(main(), error = function(e) {message("[CDSC] Management failed: ", conditionMessage(e));if (!interactive()) quit(status = 1)})
