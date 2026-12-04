fail <- function(msg) stop(msg, call.=FALSE)
read_one <- function(p) {
  x <- readLines(p, warn=FALSE, encoding="UTF-8")
  if(length(x)!=1L || !nzchar(trimws(x))) fail("Invalid configuration file")
  trimws(x)
}
version <- function(x) {
  if(length(x)!=1L || !grepl("^[0-9]+[.][0-9]+[.][0-9]+$",x)) fail("Invalid version")
  package_version(x)
}
git <- function(a, allowed=0L, timeout=0) {
  f <- tempfile(); on.exit(unlink(f))
  s <- system2("git", vapply(a, shQuote, ""), stdout=f, stderr=FALSE, timeout=timeout)
  if(!s %in% allowed) fail("Git command failed or timed out")
  readLines(f,warn=FALSE,encoding="UTF-8")
}
neutral <- function(code) {
  n <- unique(c(git(c("rev-parse","--local-env-vars")), "GIT_TERMINAL_PROMPT","GCM_INTERACTIVE"))
  old <- Sys.getenv(n,unset=NA_character_); names(old)<-n
  on.exit({Sys.unsetenv(n); if(any(!is.na(old))) do.call(Sys.setenv,as.list(old[!is.na(old)]))},add=TRUE)
  Sys.unsetenv(n)
  Sys.setenv(GIT_TERMINAL_PROMPT="0",GCM_INTERACTIVE="Never")
  force(code)
}
write_one <- function(x,p) {
  t <- tempfile(tmpdir=dirname(p)); on.exit(unlink(t))
  writeBin(charToRaw(paste0(paste(x,collapse="\n"),"\n")),t)
  if(!file.rename(t,p)) fail("Cannot replace configuration file")
}
policy <- function(root, refresh=TRUE) {
  cache <- file.path(root,"source.git")
  p <- file.path(root,"policy.dcf")
  if(refresh) {
    ok <- tryCatch(neutral({
      git(c(paste0("--git-dir=",cache),"fetch","--quiet","origin","+refs/heads/main:refs/heads/main"),timeout=12)
      TRUE
    }),error=function(e) FALSE)
    if(ok) {
      neutral({
        sha <- git(c(paste0("--git-dir=",cache),"rev-parse","refs/heads/main"))
        latest <- git(c(paste0("--git-dir=",cache),"show",paste0(sha,":VERSION")))
        minimum <- git(c(paste0("--git-dir=",cache),"show",paste0(sha,":MINIMUM_VERSION")))
        if(version(minimum)>version(latest)) fail("Invalid online policy")
        write_one(c(paste("Latest:",latest),paste("Minimum:",minimum),paste("Checked:",as.numeric(Sys.time()))),p)
      })
    } else cat("[CDSC] Online check unavailable; checking cached policy.\n",file=stderr())
  }
  m <- read.dcf(p)[1,]
  age <- as.numeric(Sys.time())-as.numeric(m[["Checked"]])
  if(!is.finite(age)||age<0||age>7*86400||version(m[["Minimum"]])>version(m[["Latest"]])) fail("Invalid or expired version policy")
  m
}
library_path <- function(release) file.path(release,"r-library",paste(R.version$major,strsplit(R.version$minor,".",fixed=TRUE)[[1]][1],sep="."))
# Required packages are declared in R, not in a dependency manifest.
# Bootstrap source is deliberately fixed: YAML is needed to read config.yaml.
BOOTSTRAP_REPO <- "https://cloud.r-project.org"
REQUIRED_PACKAGES <- c(yaml="2.3.10")
ensure_packages <- function(lib, repo=NULL) {
  if(!is.null(repo)) dir.create(lib,recursive=TRUE,showWarnings=FALSE)
  if(!dir.exists(lib)) fail("Required R package library missing. Run Manage.R > Install / Update to repair.")
  .libPaths(c(lib,.Library),include.site=FALSE)
  for(p in names(REQUIRED_PACKAGES)) {
    v <- package_version(REQUIRED_PACKAGES[[p]])
    available <- function() tryCatch(packageVersion(p,lib.loc=lib)>=v,error=function(e) FALSE)
    if(!available()&&!is.null(repo)) {
      cat("[CDSC] Installing ",p," into the guard library.\n",sep="")
      tryCatch(install.packages(p,lib=lib,repos=repo,dependencies=NA,
        type=if(.Platform$OS.type=="windows") "binary" else "source"),
        error=function(e) fail(paste("Unable to install required R package",p,". Check approved package repository access.")))
    }
    if(!available()) fail(paste0("Required R package '",p,"' (>= ",v,") is missing or outdated. Run Manage.R > Install / Update; check package repository access."))
    if(!requireNamespace(p,lib.loc=lib,quietly=TRUE))
      fail(paste0("Required R package '",p,"' failed to load. Run Manage.R > Install / Update to repair."))
  }
  invisible(lib)
}
deps <- function(release, repo=NULL) ensure_packages(library_path(release),repo)

load_config <- function(path) {
  cfg <- yaml::read_yaml(path,eval.expr=FALSE)
  expected <- c("root","remote","package_repo")
  if(!is.list(cfg)||anyDuplicated(names(cfg))||!setequal(names(cfg),expected)||
     !all(vapply(cfg,function(x) is.character(x)&&length(x)==1L&&!is.na(x)&&nzchar(x),TRUE)))
    fail("Invalid config.yaml; expected root, remote and package_repo.")
  if(!identical(cfg$root,"C:/cdsc-pii-guard")) fail("This Windows pilot requires root C:/cdsc-pii-guard.")
  if(!grepl("^https://",cfg$remote)||!grepl("^https://",cfg$package_repo))
    fail("Use approved HTTPS repository URLs in config.yaml.")
  cfg
}
