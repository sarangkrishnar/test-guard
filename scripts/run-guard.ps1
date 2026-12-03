param([Parameter(Mandatory=$true)][ValidateSet('staged','message','push')][string]$Mode,[Parameter(ValueFromRemainingArguments=$true)][string[]]$HookArgs)
$ErrorActionPreference = 'Stop'
try {
    $root = 'C:/cdsc-pii-guard'
    $active = (Get-Content -LiteralPath "$root/active.txt" -Raw).Trim()
    if ($active -notmatch '^[0-9a-f]{40}$') { throw 'Invalid active release' }
    $release = Join-Path $root "releases/$active"
    $version = [version](Get-Content "$release/VERSION" -Raw).Trim()
    $r = (Get-Content "$root/rscript.txt" -Raw).Trim()
    if (!(Test-Path -LiteralPath $r -PathType Leaf)) { throw 'R missing' }
    # Use a separate Git process with repository-specific environment removed.
    $env:GIT_TERMINAL_PROMPT = '0'
    $env:GCM_INTERACTIVE = 'Never'
    $cache = "$root/source.git"
    $envNames = @(& git rev-parse --local-env-vars)
    $saved = @{}
    foreach ($n in $envNames) { if (Test-Path "Env:$n") { $saved[$n] = (Get-Item "Env:$n").Value; Remove-Item "Env:$n" } }
    try {
        if ($Mode -ne 'message') {
            # Background job gives network requests a bounded wait.
            $job = Start-Job -ArgumentList $cache -ScriptBlock { param($c) $env:GIT_TERMINAL_PROMPT='0'; $env:GCM_INTERACTIVE='Never'; & git --git-dir=$c fetch --quiet origin '+refs/heads/main:refs/heads/main' 2>$null; $LASTEXITCODE }
            try {
                if (!(Wait-Job $job -Timeout 12)) { throw 'Version check timed out' }
                $result = @(Receive-Job $job)
                if ($result[-1] -ne 0) { throw 'Version check failed' }
                $latest = [version](& git --git-dir=$cache show 'refs/heads/main:VERSION')
                if ($LASTEXITCODE -ne 0) { throw 'Version unavailable' }
                $minimum = [version](& git --git-dir=$cache show 'refs/heads/main:MINIMUM_VERSION')
                if ($LASTEXITCODE -ne 0 -or $minimum -gt $latest) { throw 'Invalid policy' }
                @{latest="$latest";minimum="$minimum";checked=[DateTime]::UtcNow.ToString('o')} | ConvertTo-Json | Set-Content "$root/metadata.json" -Encoding ASCII
            } catch { Write-Host '[CDSC] Online version check failed; checking cached policy.' }
            finally { Remove-Job $job -Force -ErrorAction SilentlyContinue }
        }
        $meta = Get-Content "$root/metadata.json" -Raw | ConvertFrom-Json
        if (([DateTime]::UtcNow - ([DateTime]$meta.checked).ToUniversalTime()).TotalDays -gt 7) { throw 'Version metadata expired' }
        if ($version -lt [version]$meta.minimum) { Write-Host '[CDSC] Mandatory update: run C:/cdsc-pii-guard/CDSC-PII-Guard.bat'; exit 3 }
        if ($version -lt [version]$meta.latest) { Write-Host "[CDSC] Update available: $($meta.latest). Run C:/cdsc-pii-guard/CDSC-PII-Guard.bat." }
    } finally { foreach ($n in $saved.Keys) { Set-Item "Env:$n" $saved[$n] } }
    # Invoke R directly from the hook shell for push stdin via a saved input file.
    if ($Mode -eq 'push') {
        if ($HookArgs.Count -ne 1) { throw 'Missing push input' }
        Get-Content -LiteralPath $HookArgs[0] | & $r --vanilla "$release/scanner/scan.R" push
    } elseif ($Mode -eq 'message') {
        & $r --vanilla "$release/scanner/scan.R" message $HookArgs[0]
    } else { & $r --vanilla "$release/scanner/scan.R" staged }
    exit $LASTEXITCODE
} catch { Write-Host '[CDSC] BLOCKED: guard or version policy failed. Run management file.'; exit 2 }
