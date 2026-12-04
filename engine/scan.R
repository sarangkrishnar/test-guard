valid_nhs <- function(x) {
  d <- as.integer(strsplit(gsub("[^0-9]","",x),"")[[1]])
  if(length(d)!=10L) return(FALSE)
  k <- 11-sum(d[1:9]*10:2)%%11
  if(k==11) k<-0
  k!=10 && k==d[10]
}
load_rules <- function(release) {
  y <- yaml::read_yaml(file.path(release,"rules/pii-rules.yml"),eval.expr=FALSE)
  if(!identical(y$schema_version,1L)||
     !is.numeric(y$max_bytes)||length(y$max_bytes)!=1L||!is.finite(y$max_bytes)||y$max_bytes<1||
     !is.character(y$restricted_extensions)||!is.character(y$restricted_names)||!length(y$rules)) fail("Invalid rule schema")
  ids <- character()
  for(r in y$rules) {
    if(!is.character(r$id)||length(r$id)!=1L||!grepl("^[A-Z0-9_-]+$",r$id)||r$id %in% ids||
       !is.logical(r$enabled)||length(r$enabled)!=1L||is.na(r$enabled)||
       length(r$action)!=1L||!r$action %in% c("block","warn")||
       !is.character(r$pattern)||length(r$pattern)!=1L||!nzchar(r$pattern)||
       !length(r$scope)||!all(r$scope %in% c("line","multiline"))||
       (!is.null(r$validator)&&!identical(r$validator,"nhs_checksum"))) fail("Invalid rule")
    if(length(setdiff(names(r),c("id","enabled","action","scope","pattern","validator")))) fail("Unknown rule field")
    withCallingHandlers(grepl(r$pattern,"",perl=TRUE),warning=function(w) fail("Invalid pattern"))
    ids <- c(ids,r$id)
  }
  y
}
scan_main <- function(mode,args,release) {
  y <- load_rules(release)
  blocking <- FALSE; findings <- character()
  flag <- function(label,line,id,action="block") {
    findings <<- c(findings,paste(toupper(action),label,line,id,sep=" | "))
    if(action=="block") blocking <<- TRUE
  }
  scan <- function(x,label) {
    lines <- strsplit(x,"\n",fixed=TRUE)[[1]]
    for(r in y$rules) if(r$enabled) {
      match_rule <- function(s) {
        if(is.null(r$validator)) return(grepl(r$pattern,s,perl=TRUE))
        m <- regmatches(s,gregexpr(r$pattern,s,perl=TRUE))[[1]]
        any(vapply(m,valid_nhs,TRUE))
      }
      hit <- integer()
      if("line" %in% r$scope) {
        hit <- which(vapply(lines,match_rule,TRUE))
        for(i in hit) flag(label,i,r$id,r$action)
      }
      if("multiline" %in% r$scope) {
        flat <- paste(lines,collapse=" ")
        m <- gregexpr(r$pattern,flat,perl=TRUE)[[1]]
        if(m[1]!=-1L) {
          ends <- cumsum(nchar(lines,type="chars")+1L)
          for(j in seq_along(m)) {
            first <- findInterval(m[j]-1L,ends)+1L
            last <- findInterval(m[j]+attr(m,"match.length")[j]-2L,ends)+1L
            if(last>first || !first %in% hit)
              flag(label,if(first==last) first else paste0(first,"-",last),r$id,r$action)
          }
        }
      }
    }
  }
  raw_git <- function(a) {
    f <- tempfile(); on.exit(unlink(f))
    s <- system2("git",vapply(a,shQuote,""),stdout=f,stderr=FALSE)
    if(s!=0L) fail("Git read failed")
    readBin(f,"raw",n=file.info(f)$size)
  }
  txt <- function(a) rawToChar(raw_git(a))
  paths <- function(a) {
    b <- raw_git(a); e <- which(b==as.raw(0))
    if(!length(e)) return(character())
    start <- c(1L,head(e,-1L)+1L)
    vapply(seq_along(e),function(i) rawToChar(b[seq.int(start[i],e[i]-1L)]),"")
  }
  blob <- function(obj,p,label) {
    # A filename may itself contain PII. Suppress it if any configured rule matches.
    before <- length(findings)
    scan(p,paste(label,"filename"))
    if(length(findings)==before) label <- encodeString(p,quote='"')
    else label <- paste(label,"[filename redacted]")
    if(tolower(tools::file_ext(p)) %in% y$restricted_extensions||tolower(basename(p)) %in% y$restricted_names) {
      flag(label,"-","RESTRICTED_FILE");return()
    }
    size <- as.numeric(txt(c("cat-file","-s",obj)))
    if(!is.finite(size)||size>y$max_bytes) {flag(label,"-","SIZE_LIMIT");return()}
    b <- raw_git(c("cat-file","blob",obj))
    if(any(b==as.raw(0))) {flag(label,"-","BINARY");return()}
    x <- iconv(rawToChar(b),from="UTF-8",to="UTF-8",sub=NA)
    if(is.na(x)) {flag(label,"-","ENCODING");return()}
    scan(x,label)
  }
  commit <- function(sha) {
    scan(txt(c("show","-s","--format=%B",sha)),"commit message")
    pp <- unique(paths(c("diff-tree","--root","-m","-r","--no-commit-id","--name-only","--no-renames","--diff-filter=ACMT","-z",sha)))
    for(i in seq_along(pp)) blob(paste0(sha,":",pp[i]),pp[i],paste0("commit file ",i))
  }
  if(mode=="staged") {
    pp <- paths(c("diff","--cached","--name-only","--no-renames","--diff-filter=ACMT","-z"))
    for(i in seq_along(pp)) blob(paste0(":",pp[i]),pp[i],paste0("staged file ",i))
  } else if(mode=="message") {
    scan(paste(readLines(args[1],warn=FALSE,encoding="UTF-8"),collapse="\n"),"commit message")
  } else if(mode=="push") {
    for(line in readLines(args[1],warn=FALSE)) {
      f <- strsplit(trimws(line),"\\s+")[[1]]
      if(length(f)!=4L||!all(grepl("^[0-9a-f]{40}$",f[c(2,4)]))) fail("Invalid push input")
      if(grepl("^0+$",f[2])) next
      range <- if(grepl("^0+$",f[4])) f[2] else paste0(f[4],"..",f[2])
      ids <- git(c("rev-list",range))
      for(id in ids[nzchar(ids)]) commit(id)
    }
  } else fail("Unknown scan mode")
  if(length(findings)) cat(paste(unique(findings),collapse="\n"),"\n",sep="")
  cat(if(blocking) "[PII Guard] BLOCKED: remove sensitive content and retry.\n" else "[PII Guard] PASS\n")
  if(blocking) 1L else 0L
}
