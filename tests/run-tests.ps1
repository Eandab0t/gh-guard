# Offline tests for gh-guard's output layer. No network, no gh calls.
# Each case runs in a child powershell with redirected handles, which is
# exactly the "color-disabled output" path real pipelines see.
# Run: powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-tests.ps1

$ghGuard = Join-Path $PSScriptRoot "..\gh-guard.ps1"

$script:pass = 0
$script:fail = 0
function Assert([string]$Name, [bool]$Condition) {
    if ($Condition) { $script:pass++; Write-Host "ok   - $Name" }
    else            { $script:fail++; Write-Host "FAIL - $Name" }
}

function Invoke-Case([string]$Case) {
    $harness = Join-Path $env:TEMP "ghg-case-harness.ps1"
    $outFile = Join-Path $env:TEMP "ghg-case.out"
    $errFile = Join-Path $env:TEMP "ghg-case.err"
    Set-Content $harness @"
param([string]`$Case)
. '$ghGuard'
`$script:UseColor = `$false
switch (`$Case) {
    'format-ok'     { Format-Line 'branch rules' 'done' }
    'format-warn'   { Format-Line 'dependabot' 'would-enable' }
    'say-plain'     { Say 'secret push' 'manual (UI toggle)' }
    'quiet-ok'      { `$script:Quiet = `$true; Say 'branch rules' 'done' }
    'quiet-warn'    { `$script:Quiet = `$true; Say 'branch rules' 'would-create' }
    'quiet-section' { `$script:Quiet = `$true; Section 'owner/repo' }
    'section'       { Section 'owner/repo' }
    'fail'          { Fail 'gh CLI not found' }
}
"@
    $p = Start-Process powershell -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $harness, "-Case", $Case) `
        -Wait -PassThru -RedirectStandardOutput $outFile -RedirectStandardError $errFile
    $out = Get-Content $outFile -Raw
    $err = Get-Content $errFile -Raw
    Remove-Item $outFile, $errFile -Force -ErrorAction SilentlyContinue
    return @{ Exit = $p.ExitCode; Out = $out; Err = $err }
}

$r = Invoke-Case "format-ok"
Assert "success line format"   ($r.Out -eq "[+] branch rules : done`r`n")
$r = Invoke-Case "format-warn"
Assert "warning line format"   ($r.Out -eq "[!] dependabot   : would-enable`r`n")
$r = Invoke-Case "say-plain"
Assert "say prints plain line" ($r.Out -eq "[!] secret push  : manual (UI toggle)`r`n")

$r = Invoke-Case "quiet-ok"
Assert "quiet hides success" (-not $r.Out)
$r = Invoke-Case "quiet-warn"
Assert "quiet keeps warning" ($r.Out -eq "[!] branch rules : would-create`r`n")
$r = Invoke-Case "quiet-section"
Assert "quiet hides section" (-not $r.Out)

$r = Invoke-Case "section"
Assert "section separates checks" ($r.Out -eq "`r`n== owner/repo ==`r`n")

$r = Invoke-Case "fail"
Assert "failure line to stderr"  ($r.Err -eq "[x] gh CLI not found`r`n")
Assert "failure prints no stdout" (-not $r.Out)

$all = (Invoke-Case "say-plain").Out + (Invoke-Case "fail").Err
Assert "no color codes when redirected" ($all.IndexOf([char]27) -lt 0)

# Missing gh: failure formatting + exit code, without personal paths in output.
$child   = Join-Path $env:TEMP "gh-guard-test-nogh.ps1"
$outFile = "$child.out"
$errFile = "$child.err"
Set-Content $child "`$env:PATH = ''; & '$ghGuard' -Repo 'x/y'; exit `$LASTEXITCODE"
$p = Start-Process powershell -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $child) `
    -Wait -PassThru -RedirectStandardOutput $outFile -RedirectStandardError $errFile
$errText = Get-Content $errFile -Raw
Assert "missing gh exits 1"          ($p.ExitCode -eq 1)
Assert "missing gh prints [x] once"  ((@($errText -split "`r?`n") | Where-Object { $_ -match "\[x\]" }).Count -eq 1)
Assert "missing gh leaks no paths"   ($errText -notmatch [regex]::Escape($env:TEMP))
Assert "missing gh leaks no user dirs" ($errText -notmatch "Users\\")
Remove-Item $child, $outFile, $errFile -Force -ErrorAction SilentlyContinue

Write-Host ""
if ($script:fail -gt 0) { Write-Host "$($script:fail) test(s) failed"; exit 1 }
Write-Host "all $script:pass tests passed"
