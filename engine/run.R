a <- commandArgs(TRUE)
tryCatch({
  if(length(a)<3L) stop("Missing arguments")
  root <- a[1]; release <- a[2]; mode <- a[3]
  source(file.path(release,"engine/common.R"))
  v <- version(read_one(file.path(release,"VERSION")))
  m <- policy(root,mode!="message")
  latest <- version(m[["Latest"]])
  if(v != latest) {
    cat("[CDSC] BLOCKED: installed version ",v,", central version ",latest,". Run source('C:/cdsc-pii-guard/Manage.R') and choose Install / Update.\n",sep="",file=stderr())
    quit(status=3)
  }
  tryCatch(deps(release),error=function(e) {
    cat("[CDSC] BLOCKED: ",conditionMessage(e),"\n",sep="",file=stderr())
    quit(status=2)
  })
  source(file.path(release,"engine/scan.R"))
  quit(status=scan_main(mode,a[-(1:3)],release))
},error=function(e){cat("[CDSC] BLOCKED: guard unavailable or policy invalid; check connection or run manager to repair.\n",file=stderr());quit(status=2)})
