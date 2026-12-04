# Run using the same Rscript --vanilla runtime as the scanner.
tryCatch({
  release <- commandArgs(TRUE)[1]
  source(file.path(release,"engine/common.R"))
  deps(release)
  version(read_one(file.path(release,"VERSION")))
  invisible(load_config(file.path(release,"config.yaml")))
  source(file.path(release,"engine/scan.R"))
  invisible(load_rules(release))
  cat("[PASS] Runtime dependencies and YAML validated.\n")
},error=function(e) {message("[CDSC] ",conditionMessage(e)); quit(status=2)})
