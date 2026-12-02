root <- file.path(Sys.getenv("LOCALAPPDATA"),"NHS-PII-Guard-Demo")
if(!file.exists(file.path(root,"include-key"))) stop("Demo not found")
key <- readLines(file.path(root,"include-key"))[1]
config <- normalizePath(file.path(root,"gitconfig"),winslash="/",mustWork=TRUE)
a <- c("config","--global","--fixed-value","--unset-all",key,config)
if(system2("git",vapply(a,shQuote,""))!=0L) stop("Unable to remove include; files retained")
unlink(root,recursive=TRUE);cat("Demo removed\n")
