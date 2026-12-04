a <- commandArgs(TRUE)
tryCatch({
  if(length(a)<3L) stop("Missing arguments")
  root <- a[1]; release <- a[2]; mode <- a[3]
  source(file.path(release,"engine/common.R"))
  v <- version(read_one(file.path(release,"VERSION")))
  m <- policy(root,mode!="message")
  if(v<version(m[["Minimum"]])) {cat("[CDSC] Mandatory update: run CDSC-PII-Guard.R\n");quit(status=3)}
  if(v<version(m[["Latest"]])) cat("[CDSC] Optional update available: ",m[["Latest"]],"\n",sep="")
  tryCatch(deps(release),error=function(e) {
    cat("[CDSC] BLOCKED: ",conditionMessage(e),"\n",sep="",file=stderr())
    quit(status=2)
  })
  source(file.path(release,"engine/scan.R"))
  quit(status=scan_main(mode,a[-(1:3)],release))
},error=function(e){cat("[CDSC] BLOCKED: guard unavailable or policy invalid; run manager to repair.\n",file=stderr());quit(status=2)})
