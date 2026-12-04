fail <- function(msg) stop(msg, call.=FALSE)
read_one <- function(p) {
  x <- readLines(p, warn=FALSE, encoding="UTF-8")
  if(length(x)!=1L || !nzchar(trimws(x))) fail("Invalid configuration file")
  trimws(x)
}
version <- function(x) {
  if(length(x)!=1L || is.na(x) || !grepl("^[1-9][0-9]*$",x)) fail("Invalid positive integer VERSION")
  v <- suppressWarnings(as.integer(x))
  if(is.na(v)) fail("VERSION exceeds integer range")
  v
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
        version(latest)
        write_one(c(paste("Latest:",latest),paste("Checked:",as.numeric(Sys.time()))),p)
      })
    } else cat("[CDSC] Online check unavailable; checking cached policy.\n",file=stderr())
  }
  m <- read.dcf(p)[1,]
  age <- as.numeric(Sys.time())-as.numeric(m[["Checked"]])
  if(!is.finite(age)||age<0||age>7*86400) fail("Invalid or expired version policy")
  m
}
# Packages are installed manually into the normal R user/site library.
deps <- function(release) {
  if(!requireNamespace("yaml",quietly=TRUE))
    fail("Required R package yaml is missing or cannot load. Open RStudio outside renv, run install.packages('yaml'), then retry. See required-packages.txt.")
  invisible(TRUE)
}
load_config <- function(path) {
  cfg <- yaml::read_yaml(path,eval.expr=FALSE)
  expected <- c("root","remote")
  if(!is.list(cfg)||anyDuplicated(names(cfg))||!setequal(names(cfg),expected)||
     !all(vapply(cfg,function(x) is.character(x)&&length(x)==1L&&!is.na(x)&&nzchar(x),TRUE)))
    fail("Invalid config.yaml; expected root and remote.")
  if(!identical(cfg$root,"C:/cdsc-pii-guard")) fail("This Windows pilot requires root C:/cdsc-pii-guard.")
  if(!grepl("^https://",cfg$remote))
    fail("Use approved HTTPS repository URLs in config.yaml.")
  cfg
}
