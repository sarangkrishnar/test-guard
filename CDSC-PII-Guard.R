# Open this file in RStudio and click Source; or run Rscript --vanilla with its path.
main <- function() {
  # Find this script rather than depending on the project working directory.
  arg <- grep("^--file=",commandArgs(FALSE),value=TRUE)
  frames <- sys.frames()
  files <- unlist(lapply(frames,function(f) if(!is.null(f$ofile)) as.character(f$ofile)))
  here <- if(length(files)) dirname(normalizePath(tail(files,1))) else
    if(length(arg)) dirname(normalizePath(sub("^--file=","",arg[1]))) else stop("Use RStudio Source or Rscript.")
  source(file.path(here,"engine/common.R"),local=TRUE)
  source(file.path(here,"engine/registration.R"),local=TRUE)
  source(file.path(here,"engine/uninstall.R"),local=TRUE)
  original_libs <- .libPaths(); on.exit(.libPaths(original_libs),add=TRUE)
  # Stable launcher location is needed even when YAML is missing or damaged.
  root <- "C:/cdsc-pii-guard"
  include <- file.path(root,"gitconfig"); hooks <- file.path(root,"hooks")
  owner <- file.path(root,"owner.txt")
  owned <- function() file.exists(owner)&&identical(read_one(owner),"CDSC-GUARD-V4")
  input <- if(!interactive()) file("stdin",open="r") else NULL
  if(!is.null(input)) on.exit(close(input),add=TRUE)
  ask <- function(prompt) {
    if(interactive()) return(trimws(readline(prompt)))
    cat(prompt); flush.console()
    x <- readLines(input,n=1L,warn=FALSE)
    if(length(x)) trimws(x) else ""
  }
  oldwd <- getwd(); on.exit(setwd(oldwd),add=TRUE)
  setwd(tempdir())
  # Do not operate with a project-specific Git environment.
  n <- git(c("rev-parse","--local-env-vars"))
  saved <- Sys.getenv(n,unset=NA_character_); names(saved)<-n
  on.exit({Sys.unsetenv(n); if(any(!is.na(saved))) do.call(Sys.setenv,as.list(saved[!is.na(saved)]))},add=TRUE)
  Sys.unsetenv(setdiff(n,"GIT_CONFIG_GLOBAL"))
  includes <- function() git(c("config","--global","--get-all","include.path"),allowed=c(0L,1L))
  effective <- function() git(c("config","--get","core.hooksPath"),allowed=c(0L,1L))
  active <- function() {
    sha <- read_one(file.path(root,"active.txt"))
    if(!grepl("^[a-f0-9]{40}$",sha)) fail("Invalid active release")
    file.path(root,"releases",sha)
  }
  r <- normalizePath(file.path(R.home("bin"),if(.Platform$OS.type=="windows") "Rscript.exe" else "Rscript"),winslash="/",mustWork=TRUE)
  cat("1. Install / Update   2. Uninstall   3. Status   4. Health Check   5. Exit\n")
  choice <- ask("Choose option: ")
  if(!length(choice)||choice=="5") return(invisible(NULL))
  if(choice %in% c("3","4")) {
    if(!owned()) {cat("[CDSC] Not installed\n");return()}
    rel <- active()
    cat("Installed:",read_one(file.path(rel,"VERSION")),"\n")
    verify_contexts(hooks)
    if(choice=="4") {
      deps(rel); source(file.path(rel,"tests/self-test.R"),local=TRUE); self_test(rel)
    }
    return()
  }
  if(choice=="2") {
    if(!owned()) fail("Not an owned V4 installation; use original V3 manager if applicable")
    if(!identical(ask("Complete removal disables protection. Type UNINSTALL: "),"UNINSTALL")) return()
    uninstall_guard(root)
    return(invisible(NULL))
  }
  if(choice!="1"||!identical(toupper(ask("Install/update from configured main and install required R packages? [Y/N]: ")),"Y")) return()
  if(file.exists(file.path(root,"uninstall.pending.rds"))) fail("Uninstallation pending. Choose Uninstall to resume first.")
  # Bootstrap YAML before parsing configuration. Use the existing guard library
  # when possible, otherwise a temporary library; never change project packages.
  bootstrap_tmp <- tempfile("cdsc-bootstrap-")
  bootstrap <- bootstrap_tmp
  dir.create(bootstrap_tmp)
  on.exit(unlink(bootstrap_tmp,recursive=TRUE),add=TRUE)
  if(owned()&&file.exists(file.path(root,"active.txt"))) {
    existing <- tryCatch(library_path(active()),error=function(e) "")
    if(nzchar(existing)&&dir.exists(existing)) {
      ok <- tryCatch({ensure_packages(existing);TRUE},error=function(e) FALSE)
      if(ok) bootstrap <- existing else ensure_packages(bootstrap,BOOTSTRAP_REPO)
    } else ensure_packages(bootstrap,BOOTSTRAP_REPO)
  } else ensure_packages(bootstrap,BOOTSTRAP_REPO)
  cfg <- load_config(file.path(here,"config.yaml"))
  url <- cfg$remote; repo <- cfg$package_repo
  if(dir.exists(root)&&!owned()) fail("Unowned or V3 directory; uninstall V3 first")
  if(!dir.exists(root)) {
    if(!dir.create(root,recursive=TRUE)) fail("Cannot create guard directory")
    write_one("CDSC-GUARD-V4",owner)
  }
  if(file.exists(file.path(root,"active.txt"))&&!file.exists(file.path(root,"registrations.rds"))) fail("Legacy pilot detected. Uninstall v0.4.1 and remove manual registration first.")
  dir.create(file.path(root,"releases"),showWarnings=FALSE)
  cache <- file.path(root,"source.git")
  if(!dir.exists(cache)) {
    git(c("init","--bare",cache)); git(c(paste0("--git-dir=",cache),"remote","add","origin",url))
  }
  if(!identical(git(c(paste0("--git-dir=",cache),"remote","get-url","origin")),url)) fail("Unexpected remote")
  git(c(paste0("--git-dir=",cache),"fetch","origin","+refs/heads/main:refs/heads/main"),timeout=120)
  sha <- git(c(paste0("--git-dir=",cache),"rev-parse","refs/heads/main"))
  if(!grepl("^[0-9a-f]{40}$",sha)) fail("Invalid release")
  dest <- file.path(root,"releases",sha)
  if(!dir.exists(dest)) {
    stage <- tempfile("release-",tmpdir=file.path(root,"releases")); dir.create(stage)
    on.exit(unlink(stage,recursive=TRUE),add=TRUE)
    zip <- tempfile(fileext=".zip"); on.exit(unlink(zip),add=TRUE)
    git(c(paste0("--git-dir=",cache),"archive","--format=zip",paste0("--output=",zip),sha))
    unzip(zip,exdir=stage)
    if(!file.rename(stage,dest)) fail("Cannot create release")
  }
  v <- version(read_one(file.path(dest,"VERSION")))
  min <- version(read_one(file.path(dest,"MINIMUM_VERSION")))
  if(min>v) fail("Invalid minimum version")
  if(file.exists(file.path(root,"active.txt"))&&v<version(read_one(file.path(active(),"VERSION")))) fail("Downgrade refused")
  # Guard dependency installation occurs only in manager.
  release_cfg <- load_config(file.path(dest,"config.yaml"))
  if(!identical(release_cfg$remote,url)) fail("Central release changed its source URL; review the configuration.")
  # Reuse a compatible package already installed from the same approved source.
  # The release still has its own independent library.
  if(identical(release_cfg$package_repo,BOOTSTRAP_REPO)&&identical(repo,BOOTSTRAP_REPO)) {
    lib <- library_path(dest)
    dir.create(lib,recursive=TRUE,showWarnings=FALSE)
    for(pkg in names(REQUIRED_PACKAGES)) {
      from <- file.path(bootstrap,pkg)
      if(dir.exists(from)&&!dir.exists(file.path(lib,pkg)))
        if(!file.copy(from,lib,recursive=TRUE)) fail(paste("Cannot copy bootstrapped package",pkg))
    }
  }
  deps(dest,release_cfg$package_repo)
  source(file.path(dest,"tests/self-test.R"),local=TRUE); self_test(dest)
  required <- c("hooks/dispatch.sh","hooks/pre-commit","hooks/commit-msg","hooks/pre-push","engine/run.R")
  if(!all(file.exists(file.path(dest,required)))) fail("Incomplete release")
  # Keep the stable hook launcher unchanged on ordinary updates.
  if(!file.exists(file.path(root,"active.txt")) || identical(dest,active())) {
    dir.create(hooks,showWarnings=FALSE)
    if(!all(file.copy(list.files(file.path(dest,"hooks"),full.names=TRUE),hooks,overwrite=TRUE))) fail("Hook copy failed")
    Sys.chmod(list.files(hooks,full.names=TRUE),"0755")
  }
  recovery <- file.path(root,"recovery"); dir.create(recovery,showWarnings=FALSE)
  if(!all(file.copy(file.path(dest,"engine",c("common.R","registration.R","uninstall.R")),recovery,overwrite=TRUE)))
    fail("Cannot install recovery manager.")
  if(!file.copy(file.path(dest,"Manage.R"),file.path(root,"Manage.R"),overwrite=TRUE)) fail("Manager launcher copy failed")
  write_one(r,file.path(root,"rscript.txt"))
  write_one(c(paste("Latest:",v),paste("Minimum:",min),paste("Checked:",as.numeric(Sys.time()))),file.path(root,"policy.dcf"))
  git(c("config","--file",include,"core.hooksPath",hooks))
  # Activate only after both environments are verified. Keep old release on failed registration.
  prior <- registered_paths(root)
  register_all(root,include,hooks)
  tryCatch(write_one(sha,file.path(root,"active.txt")),error=function(e) {
    now <- registered_paths(root)
    extra <- if(length(now)>length(prior)) now[seq.int(length(prior)+1L,length(now))] else list()
    for(rec in rev(extra)) remove_registration(rec,include)
    save_registrations(root,prior)
    for(rec in extra) unlink(rec$backup)
    stop(e)
  })
  cat("[CDSC] Installed ",as.character(v),". Use this manager for future updates.\n",sep="")
}
tryCatch(main(),error=function(e) {message("[CDSC] Management failed: ",conditionMessage(e));if(!interactive()) quit(status=1)})
