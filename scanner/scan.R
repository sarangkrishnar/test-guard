args <- commandArgs(TRUE)
findings <- character()
git_raw <- function(a) {
  f <- tempfile(); on.exit(unlink(f))
  status <- system2("git", vapply(a, shQuote, ""), stdout=f, stderr=FALSE)
  if (status != 0L) stop("Git read failed")
  readBin(f, "raw", n=file.info(f)$size)
}
git_text <- function(a) rawToChar(git_raw(a))
paths <- function(a) {
  b <- git_raw(a); e <- which(b == as.raw(0)); if (!length(e)) return(character())
  starts <- c(1L, head(e,-1L)+1L)
  vapply(seq_along(e), function(i) rawToChar(b[starts[i]:(e[i]-1L)]), "")
}
flag <- function(label, line, rule) findings <<- c(findings, paste(label, line, rule, sep=" | "))
valid_nhs <- function(x) {
  d <- as.integer(strsplit(gsub("[^0-9]", "", x), "")[[1]])
  if(length(d)!=10L) return(FALSE)
  k <- 11 - sum(d[1:9]*10:2) %% 11
  if(k==11) k <- 0
  k!=10 && k==d[10]
}
rules <- c(
  PATIENT_ID="(?i)\\b(patient_id|patientid|hospital_number|mrn|nhs_number|nhs_no)\\s*(==|!=|<-|=|:|%in%\\s*c\\s*\\()\\s*(['\"][^'\"]+['\"]|[0-9]+)",
  PATIENT_NAME="(?i)\\b(patient[ _]name|forename|surname)\\s*(:|<-|=|==)\\s*(['\"][^'\"]+['\"]|[A-Za-z]+[ ]+[A-Za-z]+)",
  DOB="(?i)\\b(dob|date_of_birth)\\s*(==|<-|=|:)\\s*['\"]?[0-9]{1,4}[-/][0-9]{1,2}[-/][0-9]{1,4}",
  CREDENTIAL="(?i)\\b(password|api_key|access_token|client_secret)\\s*(<-|=|:)\\s*['\"][^'\"]+['\"]",
  EMAIL="[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}",
  POSTCODE="(?i)\\b[A-Z]{1,2}[0-9][A-Z0-9]?\\s?[0-9][A-Z]{2}\\b"
)
scan <- function(text,label) {
  lines <- strsplit(text,"\n",fixed=TRUE)[[1]]
  for(i in seq_along(lines)) {
    x <- lines[i]
    for(r in names(rules)) if(grepl(rules[[r]],x,perl=TRUE)) flag(label,i,r)
    n <- regmatches(x,gregexpr("(?<![0-9])[0-9]{3}[ -]?[0-9]{3}[ -]?[0-9]{4}(?![0-9])",x,perl=TRUE))[[1]]
    if(length(n) && any(vapply(n,valid_nhs,TRUE))) flag(label,i,"NHS_NUMBER")
  }
  # Detect contextual literals across line breaks as well.
  flat <- paste(lines,collapse=" ")
  if(grepl(rules[["PATIENT_ID"]],flat,perl=TRUE)) flag(label,"review file","PATIENT_ID_CONTEXT")
}
blob <- function(obj,path,label) {
  scan(path,paste(label,"path"))
  if(tolower(tools::file_ext(path)) %in% c("csv","tsv","xlsx","xls","rds","rdata","rda","parquet","db","sqlite","zip","pdf") || tolower(basename(path)) %in% c(".env",".renviron",".rhistory",".rdata")) {flag(label,"-","RESTRICTED_FILE");return()}
  size <- as.numeric(git_text(c("cat-file","-s",obj)))
  if(is.na(size)||size>2*1024^2) {flag(label,"-","SIZE_LIMIT");return()}
  b <- git_raw(c("cat-file","blob",obj))
  if(any(b==as.raw(0))) {flag(label,"-","BINARY");return()}
  x <- iconv(rawToChar(b),from="UTF-8",to="UTF-8",sub=NA)
  if(is.na(x)) {flag(label,"-","ENCODING");return()}
  scan(x,label)
}
commit <- function(sha) {
  scan(git_text(c("show","-s","--format=%B",sha)),"commit message")
  pp <- unique(paths(c("diff-tree","--root","-m","-r","--no-commit-id","--name-only","--no-renames","--diff-filter=ACMT","-z",sha)))
  for(i in seq_along(pp)) blob(paste0(sha,":",pp[i]),pp[i],paste0("commit file ",i))
}
main <- function() {
  if(args[1]=="staged") {
    pp <- paths(c("diff","--cached","--name-only","--no-renames","--diff-filter=ACMT","-z"))
    for(i in seq_along(pp)) blob(paste0(":",pp[i]),pp[i],paste0("staged file ",i))
  } else if(args[1]=="message") {
    scan(paste(readLines(args[2],warn=FALSE),collapse="\n"),"commit message")
  } else if(args[1]=="push") {
    for(line in readLines(file("stdin"),warn=FALSE)) {
      f <- strsplit(trimws(line),"\\s+")[[1]]; if(length(f)!=4) stop("Invalid push input")
      if(grepl("^0+$",f[2])) next
      range <- if(grepl("^0+$",f[4])) f[2] else paste0(f[4],"..",f[2])
      ids <- strsplit(trimws(git_text(c("rev-list",range))),"\n",fixed=TRUE)[[1]]
      for(id in ids[nzchar(ids)]) commit(id)
    }
  } else stop("Unknown mode")
  if(length(findings)) {cat("[PII Guard] BLOCKED\n",paste(unique(findings),collapse="\n"),"\nRemove sensitive content, stage again and retry.\n",sep="");quit(status=1)}
  cat("[PII Guard] PASS\n");quit(status=0)
}
tryCatch(main(),error=function(e){cat("[PII Guard] Scanner error; operation blocked.\n");quit(status=2)})
