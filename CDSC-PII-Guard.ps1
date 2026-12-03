$ErrorActionPreference = 'Stop'
$root = 'C:/cdsc-pii-guard'
$url = 'https://github.com/sarangkrishnar/test-guard.git'
$include = "$root/gitconfig"
$hooks = "$root/hooks"
function Git-Run { & git @args; if ($LASTEXITCODE -ne 0) { throw 'Git command failed' } }
function Find-R {
    $cmd = Get-Command Rscript.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $dirs = @("$env:ProgramFiles/R", "$env:LOCALAPPDATA/Programs/R")
    $r = Get-ChildItem $dirs -Filter Rscript.exe -Recurse -File -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -First 1
    if (!$r) { throw 'Rscript.exe not found; install R or add it to PATH' }
    return $r.FullName
}
function Owned { (Test-Path "$root/owner.txt") -and ((Get-Content "$root/owner.txt" -Raw).Trim() -eq 'CDSC-GUARD-V3') }
function Includes { @(& git config --global --get-all include.path) }
try {
    # Do not inherit a project Git environment; management is run from a neutral directory.
    foreach ($n in @(& git rev-parse --local-env-vars)) { Remove-Item "Env:$n" -ErrorAction SilentlyContinue }
    Set-Location $env:TEMP
    Write-Host '1. Install / Update   2. Uninstall   3. Status   4. Exit'
    $choice = Read-Host 'Choose option'
    if ($choice -eq '4') { exit 0 }
    if ($choice -eq '3') {
        & git config --show-origin --get-all core.hooksPath
        if ((Owned) -and (Test-Path "$root/active.txt")) { $a=(Get-Content "$root/active.txt" -Raw).Trim(); Get-Content "$root/releases/$a/VERSION" } else { Write-Host 'Guard not installed' }
        exit 0
    }
    if ($choice -eq '2') {
        if (!(Owned)) { throw 'No owned V3 installation; no files changed' }
        if ((Get-Item -LiteralPath $root).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Guard root is a reparse point' }
        if (Get-ChildItem -LiteralPath $root -Recurse -Force | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }) { throw 'Reparse point found; manual review required' }
        Write-Host 'Complete removal disables PII protection for all repositories using this guard.'
        if ((Read-Host 'Type UNINSTALL to confirm') -cne 'UNINSTALL') { exit 0 }
        if ((Includes) -contains $include) { Git-Run config --global --fixed-value --unset-all include.path $include }
        if ((Includes) -contains $include) { throw 'Registration remains; files retained' }
        if (@(& git config --get-all core.hooksPath) -contains $hooks) { throw 'Another registration remains; files retained' }
        # Remove only named guard-owned entries, not arbitrary files at the root.
        foreach ($name in @('hooks','releases','source.git','gitconfig','active.txt','active.next','active.previous','metadata.json','rscript.txt','run-guard.ps1','CDSC-PII-Guard.bat','CDSC-PII-Guard.ps1','self-test.txt','download.zip')) {
            $p=Join-Path $root $name
            if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force }
        }
        Remove-Item "$root/owner.txt" -Force
        if (!(Get-ChildItem -LiteralPath $root -Force)) { Remove-Item -LiteralPath $root }
        Write-Host '[CDSC] Removed. Original configuration entries were not modified.'; exit 0
    }
    if ($choice -ne '1') { exit 0 }
    if ((Read-Host 'Install or update from GitHub main? [Y/N]') -ne 'Y') { exit 0 }
    $r=Find-R
    if ((Test-Path $root) -and !(Owned)) { throw 'Existing unowned guard folder; migrate manually first' }
    if (!(Test-Path $root)) { New-Item -ItemType Directory $root | Out-Null; Set-Content "$root/owner.txt" 'CDSC-GUARD-V3' -Encoding ASCII }
    $item=Get-Item -LiteralPath $root
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Guard root must not be a reparse point' }
    New-Item -ItemType Directory -Force "$root/releases" | Out-Null
    $cache="$root/source.git"
    if (!(Test-Path $cache)) { Git-Run init --bare $cache; Git-Run --git-dir=$cache remote add origin $url }
    if ((Git-Run --git-dir=$cache remote get-url origin) -ne $url) { throw 'Unexpected source URL' }
    Git-Run --git-dir=$cache fetch origin '+refs/heads/main:refs/heads/main'
    $sha=(Git-Run --git-dir=$cache rev-parse refs/heads/main).Trim()
    $v=[version](Git-Run --git-dir=$cache show "${sha}:VERSION")
    $min=[version](Git-Run --git-dir=$cache show "${sha}:MINIMUM_VERSION")
    if ($min -gt $v) { throw 'Invalid version policy' }
    if (Test-Path "$root/active.txt") { $a=(Get-Content "$root/active.txt" -Raw).Trim(); if ($a -notmatch '^[0-9a-f]{40}$') { throw 'Invalid active release' }; if ($v -lt [version](Get-Content "$root/releases/$a/VERSION" -Raw).Trim()) { throw 'Downgrade refused' } }
    $dest="$root/releases/$sha"
    if (!(Test-Path $dest)) {
        $zip="$root/download.zip"
        Git-Run --git-dir=$cache archive --format=zip --output=$zip $sha
        Expand-Archive -LiteralPath $zip -DestinationPath "$dest.tmp" -Force
        Move-Item -LiteralPath "$dest.tmp" -Destination $dest
        Remove-Item $zip
    }
    $test="$root/self-test.txt"
    Set-Content $test 'Routine analytical change' -Encoding ASCII
    & $r --vanilla "$dest/scanner/scan.R" message $test
    if ($LASTEXITCODE -ne 0) { throw 'Safe self-test failed' }
    Set-Content $test ('patient_' + 'id: ' + '12345') -Encoding ASCII
    & $r --vanilla "$dest/scanner/scan.R" message $test
    if ($LASTEXITCODE -ne 1) { throw 'Sensitive self-test failed' }
    Remove-Item $test
    foreach ($f in @('hooks/dispatch.sh','hooks/pre-commit','hooks/commit-msg','hooks/pre-push','scripts/entry.ps1','scripts/run-guard.ps1','CDSC-PII-Guard.bat','CDSC-PII-Guard.ps1')) { if (!(Test-Path "$dest/$f" -PathType Leaf)) { throw "Missing release file: $f" } }
    New-Item -ItemType Directory -Force $hooks | Out-Null
    Copy-Item "$dest/hooks/*" $hooks -Force
    Copy-Item "$dest/scripts/entry.ps1" "$root/run-guard.ps1" -Force
    Copy-Item "$dest/CDSC-PII-Guard.bat","$dest/CDSC-PII-Guard.ps1" $root -Force
    Set-Content "$root/rscript.txt" $r -Encoding UTF8
    @{latest="$v";minimum="$min";checked=[DateTime]::UtcNow.ToString('o')} | ConvertTo-Json | Set-Content "$root/metadata.json" -Encoding ASCII
    Set-Content "$root/active.next" $sha -Encoding ASCII
    if (Test-Path "$root/active.txt") { [IO.File]::Replace("$root/active.next","$root/active.txt","$root/active.previous") } else { Move-Item "$root/active.next" "$root/active.txt" }
    # Add an include rather than replacing any original hooksPath value.
    Git-Run config --file $include core.hooksPath $hooks
    $added=$false
    if ((Includes) -notcontains $include) { Git-Run config --global --add include.path $include; $added=$true }
    if ((& git config --get core.hooksPath) -ne $hooks) {
        if ($added) { Git-Run config --global --fixed-value --unset-all include.path $include }
        throw 'Another configuration takes precedence; registration not effective'
    }
    Write-Host "[CDSC] Installed $v. Check each existing repo for local overrides."
} catch { Write-Host "[CDSC] Setup failed: $($_.Exception.Message)"; exit 1 }
