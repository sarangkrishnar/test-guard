self_test <- function(release) {
  source(file.path(release,"engine/scan.R"),local=TRUE)
  f <- tempfile(); on.exit(unlink(f))
  writeLines("Routine analytical change",f)
  stopifnot(scan_main("message",f,release)==0L)
  for(x in c('data$patient_id', 'report_date <- "2026-01-01"', 'Sys.getenv("API_KEY")', 'x <- c(1,2,3)')) {
    writeLines(x,f)
    stopifnot(scan_main("message",f,release)==0L)
  }
  stopifnot(valid_nhs("0000000000"),!valid_nhs("0000000001"))
  for(x in c('reference <- "0000000000"', 'patient_id <- "SYNTHETIC-001"', 'patient_name <- "Example Person"',
             'dob <- "1990-01-01"', 'password <- "synthetic-only"',
             'example@example.invalid','patient_id <-\n "SYNTHETIC-001"')) {
    writeLines(x,f)
    stopifnot(scan_main("message",f,release)==1L)
  }
  cat("[CDSC] Synthetic self-tests passed\n")
}
