# Run from the central repository: Rscript --vanilla install.R <samples-folder>
a <- commandArgs(TRUE)
if(length(a)!=1L) stop("Provide the existing samples folder")
if(!nzchar(Sys.getenv("LOCALAPPDATA"))) stop("Windows LOCALAPPDATA missing")
if(!nzchar(Sys.which("git"))) stop("Git not found")
scope <- normalizePath(a[1],winslash="/",mustWork=TRUE)
if(grepl("[*?\\[\\]\\\\]",scope)) stop("Use a simple folder path")
root <- file.path(Sys.getenv("LOCALAPPDATA"),"NHS-PII-Guard-Demo")
if(dir.exists(root)) stop("Demo already exists; uninstall first")
run <- function(a) {if(system2("git",vapply(a,shQuote,""))!=0L) stop("Git configuration failed")}
get <- function(a) suppressWarnings(system2("git",vapply(a,shQuote,""),stdout=TRUE,stderr=FALSE))
if(length(get(c("config","--get-all","core.hooksPath")))) stop("Existing hooksPath; investigate first")
# Refuse active default hooks or overrides in the immediate sample repos.
for(d in list.dirs(scope,recursive=FALSE)) if(dir.exists(file.path(d,".git"))) {
  if(length(get(c("-C",d,"config","--get-all","core.hooksPath")))) stop("Sample has existing hooksPath")
  h <- list.files(file.path(d,".git","hooks"),all.files=TRUE,no..=TRUE)
  if(any(!endsWith(h,".sample"))) stop("Sample has existing hooks")
}
dir.create(root,recursive=TRUE); root <- normalizePath(root,winslash="/")
dir.create(file.path(root,"hooks")); dir.create(file.path(root,"scanner"))
stopifnot(file.copy("scanner/scan.R",file.path(root,"scanner","scan.R")))
rs <- normalizePath(file.path(R.home("bin"),"Rscript.exe"),winslash="/",mustWork=TRUE)
q <- function(x) paste0("'",gsub("'","'\"'\"'",x,fixed=TRUE),"'")
for(h in c("pre-commit","commit-msg","pre-push")) {
  mode <- switch(h,"pre-commit"="staged","commit-msg"="message","pre-push"="push")
  cmd <- paste("exec",q(rs),"--vanilla",q(file.path(root,"scanner","scan.R")),mode)
  if(h=="commit-msg") cmd <- paste(cmd,'"$1"')
  f <- file(file.path(root,"hooks",h),"wb");writeLines(c("#!/bin/sh","set -eu",cmd),f,sep="\n",useBytes=TRUE);close(f)
  Sys.chmod(file.path(root,"hooks",h),"0755")
}
config <- file.path(root,"gitconfig")
key <- paste0("includeIf.gitdir/i:",scope,"/.path")
run(c("config","--file",config,"core.hooksPath",file.path(root,"hooks")))
writeLines(key,file.path(root,"include-key"));writeLines("0.1.0",file.path(root,"VERSION"))
run(c("config","--global","--add",key,config))
cat("[PII Guard] Installed for repositories under",scope,"\n")
