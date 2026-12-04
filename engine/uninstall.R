# Resumable, guard-owned cleanup. Called only after explicit confirmation.
uninstall_guard <- function(root) {
  n <- git(c("rev-parse","--local-env-vars"))
  n <- setdiff(n,"GIT_CONFIG_GLOBAL")
  saved <- Sys.getenv(n,unset=NA_character_); names(saved)<-n
  on.exit({Sys.unsetenv(n); if(any(!is.na(saved))) do.call(Sys.setenv,as.list(saved[!is.na(saved)]))},add=TRUE)
  Sys.unsetenv(n)
  owner <- file.path(root,"owner.txt")
  marker <- file.path(root,"uninstall.pending.rds")
  include <- file.path(root,"gitconfig"); hooks <- file.path(root,"hooks")
  if(!file.exists(owner)||!identical(read_one(owner),"CDSC-GUARD-V4"))
    fail("Not an owned CDSC guard installation.")
  # Refuse linked directories before making any configuration changes.
  paths <- c(root,list.files(root,all.files=TRUE,full.names=TRUE,no..=TRUE,
                           recursive=TRUE,include.dirs=TRUE))
  if(any(nzchar(Sys.readlink(paths)),na.rm=TRUE)) fail("Linked path found; review installation before removal.")
  if(!file.exists(marker)) {
    records <- registered_paths(root)
    if(!file.exists(file.path(root,"registrations.rds"))) fail("No registration journal; legacy interrupted uninstall requires review.")
    unregister_all(root,include,hooks)
    for(rec in records) {
      if(include %in% config_values(rec$path,"include.path")) fail("Guard registration remains.")
      unchanged <- if(rec$existed&&file.exists(rec$backup)&&file.exists(rec$path))
        identical(unname(tools::md5sum(rec$path)),unname(tools::md5sum(rec$backup))) else !rec$existed&&!file.exists(rec$path)
      cat("[PASS] Guard registration removed: ",rec$path,
          if(unchanged) " (original contents restored)" else " (other configuration changes preserved)","\n",sep="")
    }
    t <- tempfile(tmpdir=root); on.exit(unlink(t),add=TRUE)
    saveRDS(list(backups=basename(vapply(records,function(r) r$backup,""))),t)
    if(!file.rename(t,marker)) fail("Cannot record completed registration cleanup.")
  }
  state <- readRDS(marker)
  if(!is.list(state)||!is.character(state$backups)||any(!grepl("^gitconfig-original-[A-Za-z0-9]+$",state$backups)))
    fail("Invalid uninstall recovery record.")
  # Retry safety: never delete files while a detected environment still points here.
  if(file.exists(file.path(root,"registrations.rds"))) unregister_all(root,include,hooks)
  for(env in git_contexts()) {
    if(with_git_env(env,include %in% git(c("config","--global","--get-all","include.path"),allowed=c(0L,1L))) ||
       with_git_env(env,hooks %in% git(c("config","--get-all","core.hooksPath"),allowed=c(0L,1L))))
      fail("Guard reference remains; recovery files retained.")
  }
  # Only unload packages whose actual namespace lives inside the guard.
  # Never unload analyst/project packages.
  prefix <- paste0(tolower(normalizePath(root,winslash="/",mustWork=TRUE)),"/")
  for(pkg in rev(loadedNamespaces())) {
    loc <- tryCatch(normalizePath(getNamespaceInfo(asNamespace(pkg),"path"),winslash="/",mustWork=FALSE),
                    error=function(e) "")
    if(length(loc)==1L&&startsWith(tolower(loc),prefix)) {
      tryCatch(unloadNamespace(pkg),error=function(e)
        fail(paste0("Guard package ",pkg," is in use. Close RStudio and rerun Manage.R with Rscript.")))
    }
  }
  remove_owned <- function(n) {
    p <- file.path(root,n)
    if(!file.exists(p)&&!dir.exists(p)) return(invisible(NULL))
    status <- unlink(p,recursive=TRUE,force=TRUE)
    if(status!=0L||file.exists(p)||dir.exists(p))
      fail(paste0("Unable to remove ",p,". Close applications using it and retry Manage.R; recovery records retained."))
    cat("[PASS] Removed ",n,"\n",sep="")
  }
  # Bare Git objects may be read-only; force=TRUE handles removable attributes.
  for(n in c("source.git","hooks","releases","gitconfig","active.txt","policy.dcf","rscript.txt")) remove_owned(n)
  # Keep the standalone recovery launcher and metadata until payload cleanup succeeds.
  for(n in state$backups) remove_owned(n)
  remove_owned("registrations.rds")
  # Recovery launcher remains usable until this final stage.
  remove_owned("recovery")
  remove_owned("Manage.R")
  remove_owned("uninstall.pending.rds")
  remove_owned("owner.txt")
  if(!length(list.files(root,all.files=TRUE,no..=TRUE))) {
    if(unlink(root,recursive=TRUE,force=TRUE)!=0L||dir.exists(root)) fail("Guard payload removed; empty root could not be deleted.")
  } else cat("[CDSC] Unrelated files retained in guard directory.\n")
  cat("[CDSC] Uninstallation complete. Original Git settings preserved.\n")
}
