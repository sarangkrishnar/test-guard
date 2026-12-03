$ErrorActionPreference = 'Stop'
try {
    $root = 'C:/cdsc-pii-guard'
    $a = (Get-Content "$root/active.txt" -Raw).Trim()
    if ($a -notmatch '^[0-9a-f]{40}$') { throw 'Invalid active release' }
    & "$root/releases/$a/scripts/run-guard.ps1" @args
    exit $LASTEXITCODE
} catch { Write-Host '[CDSC] BLOCKED: repair guard using management file.'; exit 2 }
