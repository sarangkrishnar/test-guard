# Stable installed launcher. Run from RStudio Source or Rscript --vanilla.
local({
  root <- "C:/cdsc-pii-guard"
  sha <- trimws(readLines(file.path(root,"active.txt"),warn=FALSE))
  if(length(sha)!=1L || !grepl("^[0-9a-f]{40}$",sha)) stop("Invalid guard release; use the original installer.")
  source(file.path(root,"releases",sha,"CDSC-PII-Guard.R"),local=TRUE)
})
