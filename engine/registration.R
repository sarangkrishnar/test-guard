# git registration management. no permanent environment changes.
with_git_env <- function(env, code) {
  old <- Sys.getenv(names(env), unset = NA_character_); names(old) <- names(env)
  on.exit({Sys.unsetenv(names(env)); if (any(!is.na(old))) do.call(Sys.setenv, as.list(old[!is.na(old)]))})
  Sys.unsetenv(names(env))
  if (any(nzchar(env))) do.call(Sys.setenv, as.list(env[nzchar(env)]))
  force(code)
}
git_contexts <- function() {
  home <- Sys.getenv("HOME")
  profile <- Sys.getenv("USERPROFILE")
  override <- Sys.getenv("GIT_CONFIG_GLOBAL")
  xdg <- Sys.getenv("XDG_CONFIG_HOME")
  if (!nzchar(profile)) fail("Windows USERPROFILE missing; cannot identify Git configuration.")
  list(R = c(HOME = if (nzchar(home)) home else profile, GIT_CONFIG_GLOBAL = override, XDG_CONFIG_HOME = xdg),
       Windows = c(HOME = profile, GIT_CONFIG_GLOBAL = "", XDG_CONFIG_HOME = xdg))
}
canonical <- function(p) {
  if (!nzchar(p) || !grepl("^(?:[A-Za-z]:[/\\\\]|/)", p, perl = TRUE)) fail("Git configuration path must be absolute.")
  normalizePath(p, winslash = "/", mustWork = FALSE)
}
config_target <- function(env) {
  if (nzchar(env[["GIT_CONFIG_GLOBAL"]])) return(canonical(env[["GIT_CONFIG_GLOBAL"]]))
  h <- env[["HOME"]]; x <- env[["XDG_CONFIG_HOME"]]
  primary <- file.path(h, ".gitconfig")
  secondary <- file.path(if (nzchar(x)) x else file.path(h, ".config"), "git", "config")
  canonical(if (!file.exists(primary) && file.exists(secondary)) secondary else primary)
}
config_values <- function(p, key) {
  if (!file.exists(p)) return(character())
  git(c("config", "--file", p, "--no-includes", "--get-all", key), allowed = c(0L, 1L))
}
registered_paths <- function(root) {
  f <- file.path(root, "registrations.rds")
  if (!file.exists(f)) return(list())
  readRDS(f)
}
save_registrations <- function(root, records) {
  p <- file.path(root, "registrations.rds"); t <- tempfile(tmpdir = root)
  on.exit(unlink(t)); saveRDS(records, t)
  if (!file.rename(t, p)) fail("Cannot save registration journal.")
}
verify_contexts <- function(hooks) {
  for (n in names(git_contexts())) {
    env <- git_contexts()[[n]]
    v <- with_git_env(env, git(c("config", "--get", "core.hooksPath"), allowed = c(0L, 1L)))
    if (!identical(v, hooks)) fail(paste(n, "Git hook configuration is not effective; check overrides."))
    cat("[PASS] ", n, " Git configuration: ", config_target(env), "\n", sep = "")
  }
}
remove_registration <- function(rec, include) {
  p <- rec$path
  if (!file.exists(p)) return(invisible(NULL))
  values <- config_values(p, "include.path")
  if (!include %in% values) return(invisible(NULL))
  if (sum(values == include) > 1L) fail("Duplicate guard includes; review configuration before removal.")
  # if nobody edited the file since our registration, restore exact original bytes.
  if (!is.null(rec$after) && identical(unname(tools::md5sum(p)), rec$after)) {
    if (rec$existed) {
      t <- tempfile(tmpdir = dirname(p)); on.exit(unlink(t))
      if (!file.copy(rec$backup, t, overwrite = TRUE) || !file.rename(t, p)) fail("Cannot restore original Git configuration.")
    } else if (unlink(p) != 0L) fail("Cannot remove guard-created Git configuration.")
  } else if (include %in% values) {
    git(c("config", "--file", p, "--fixed-value", "--unset-all", "include.path", include))
  }
  if (include %in% config_values(p, "include.path")) fail("Guard registration remains.")
}
register_all <- function(root, include, hooks) {
  records <- registered_paths(root)
  original <- records
  targets <- vapply(git_contexts(), config_target, "")
  targets <- targets[!duplicated(tolower(targets))]
  # never claim an old/manual include without a journal. clean legacy installation first.
  for (p in targets) {
    v <- config_values(p, "include.path")
    tracked <- any(vapply(records, function(r) identical(tolower(r$path), tolower(p)), TRUE))
    if (sum(v == include) > 1L || (!tracked && include %in% v))
      fail("Untracked or duplicate old registration. Uninstall the previous pilot and remove its manual registration before installing.")
  }
  ok <- FALSE
  on.exit(if (!ok) {
    new <- if (length(records) > length(original)) records[seq.int(length(original)+1L, length(records))] else list()
    for (rec in rev(new)) try(remove_registration(rec, include), silent = TRUE)
    # retain journal if rollback is incomplete, so uninstallation can retry.
    if (all(vapply(new, function(r) !include %in% config_values(r$path, "include.path"), TRUE)))
      { save_registrations(root, original); for (rec in new) unlink(rec$backup) }
  }, add = TRUE)
  for (p in targets) {
    tracked <- which(vapply(records, function(r) identical(tolower(r$path), tolower(p)), TRUE))
    if (length(tracked)) {
      if (!include %in% config_values(p, "include.path")) fail("Tracked registration was manually changed; uninstall and reinstall.")
      next
    }
    if (!dir.exists(dirname(p))) fail("Git config parent directory missing.")
    existed <- file.exists(p)
    backup <- tempfile("gitconfig-original-", tmpdir = root)
    if (existed && !file.copy(p, backup, overwrite = FALSE)) fail("Cannot back up Git configuration.")
    rec <- list(path = p, existed = existed, backup = backup, after = NULL)
    records[[length(records)+1L]] <- rec
    save_registrations(root, records)
    git(c("config", "--file", p, "--add", "include.path", include))
    records[[length(records)]]$after <- unname(tools::md5sum(p))
    save_registrations(root, records)
  }
  verify_contexts(hooks)
  ok <- TRUE
  invisible(records)
}
unregister_all <- function(root, include, hooks) {
  records <- registered_paths(root)
  if (!file.exists(file.path(root, "registrations.rds"))) fail("No registration journal; use previous pilot uninstaller first.")
  for (rec in rev(records)) remove_registration(rec, include)
  for (env in git_contexts()) {
    if (with_git_env(env, include %in% git(c("config", "--global", "--get-all", "include.path"), allowed = c(0L, 1L))) ||
       with_git_env(env, hooks %in% git(c("config", "--get-all", "core.hooksPath"), allowed = c(0L, 1L))))
      fail("Another guard reference remains; installation files retained for review.")
  }
}
