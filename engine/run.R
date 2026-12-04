# run a validation check or scan from the git hook
args <- commandArgs(TRUE)
tryCatch({
  if (length(args) == 2L && args[1] == "check") {
    source(file.path(args[2], "engine/common.R"))
    check_release(args[2])
    quit(status = 0)
  }

  if (length(args) < 3L) stop("Missing hook arguments")
  root <- args[1]
  release <- args[2]
  mode <- args[3]
  source(file.path(release, "engine/common.R"))

  installed <- version(read_one(file.path(release, "VERSION")))
  state <- policy(root, refresh = mode != "message")
  if (installed != state$latest) {
    cat("[CDSC PII Guard] UPDATE REQUIRED\n",
        "Installed version: ", installed, "\n",
        "Latest confirmed version: ", state$latest, "\n",
        'Run source("C:/cdsc-pii-guard/Manage.R") in RStudio.\n',
        "Select 1 - Install / Update, then retry.\n", sep = "")
    quit(status = 3)
  }
  if (mode != "message" && !state$online) {
    cat("[CDSC PII Guard] Version check unavailable. Scanning with version ",
        installed, ".\n", sep = "")
  }

  deps(release)
  source(file.path(release, "engine/scan.R"))
  result <- tryCatch(scan_main(mode, args[-(1:3)], release), error = function(e) {
    message("[CDSC PII Guard] Scan could not finish. Contact the maintainer.")
    2L
  })
  quit(status = result)
}, error = function(e) {
  message("[CDSC PII Guard] BLOCKED: ", conditionMessage(e))
  quit(status = 2)
})
