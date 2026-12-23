<#
.SYNOPSIS
  gh-guard - protect a GitHub repo against accidental code loss.

.DESCRIPTION
  Applies three guards to a repo:
    1. Branch ruleset  - force-pushes and default-branch deletion are blocked
                         for everyone, including you (bypass: never).
    2. Dependabot      - vulnerability alerts for dependencies.
    3. Secret push     - pushes containing API keys/tokens are rejected.

  Safe to re-run: existing rules are skipped, nothing is duplicated.

  Output: [+] ok, [!] needs attention, [x] failure. Plain text when output is
  redirected or NO_COLOR is set. -Quiet prints warnings and failures only.

.EXAMPLE
  .\gh-guard.ps1 -Repo OWNER/REPOSITORY         # protect one repo
  .\gh-guard.ps1 -All                           # protect every repo you own
  .\gh-guard.ps1 -Repo OWNER/REPOSITORY -DryRun # preview only, change nothing
  .\gh-guard.ps1 -Repo OWNER/REPOSITORY -Quiet  # warnings and failures only

.NOTES
  Requires the gh CLI authenticated (gh auth login) and admin rights on the
  target repo. Branch rules on PRIVATE repos require GitHub Pro; on the free
  plan they apply to public repos only - the script reports the difference.
#>
param(
    [string]$Repo,
    [switch]$All,
    [switch]$DryRun,
    [switch]$Quiet
)

# gh reports errors on stderr; Stop would turn that into script-path dumps
# (which leak local paths). Failures are handled via $LASTEXITCODE instead.
$ErrorActionPreference = "Continue"

$branchJson = '{"name":"protect-default-branch","target":"branch","enforcement":"active","conditions":{"ref_name":{"include":["~DEFAULT_BRANCH"],"exclude":[]}},"bypass_actors":[],"rules":[{"type":"deletion"},{"type":"non_fast_forward"}]}'
$secretJson = '{"security_and_analysis":{"secret_scanning_push_protection":{"status":"enabled"}}}'

# --- output: [+] ok  [!] needs attention  [x] failure -------------------------

$script:UseColor = $false
try {
    $script:UseColor = [bool]($Host.UI.SupportsForegroundColor) -and
                       -not [Console]::IsOutputRedirected -and
                       -not $env:NO_COLOR
} catch { }
$script:Quiet = [bool]$Quiet

function Format-Line([string]$Label, [string]$State) {
    $symbol = "+"
    if ($State -notin "done", "exists") { $symbol = "!" }
    return "[$symbol] {0,-13}: {1}" -f $Label, $State
}

function Say([string]$Label, [string]$State) {
    if ($script:Quiet -and $State -in "done", "exists") { return }
    $line = Format-Line $Label $State
    if (-not $script:UseColor) { [Console]::Out.WriteLine($line); return }
    $color = [ConsoleColor]::Yellow
    if ($State -eq "done") { $color = [ConsoleColor]::Green }
    elseif ($State -eq "exists") { $color = [ConsoleColor]::DarkGray }
    try {
        [Console]::ForegroundColor = $color
        [Console]::Out.WriteLine($line)
    }
    finally { [Console]::ResetColor() }
}

function Fail([string]$Text) {
    if ($script:UseColor) { try { [Console]::ForegroundColor = [ConsoleColor]::Red } catch { } }
    [Console]::Error.WriteLine("[x] $Text")
    if ($script:UseColor) { try { [Console]::ResetColor() } catch { } }
}

function Section([string]$Name) {
    if ($script:Quiet) { return }
    [Console]::Out.WriteLine("")
    [Console]::Out.WriteLine("== $Name ==")
}

function Protect-Repo([string]$FullName) {
    Section $FullName

    # 1. Branch ruleset (force-push + deletion on the default branch)
    $names = gh api "repos/$FullName/rulesets" --jq ".[].name" 2>$null
    if ($names -contains "protect-default-branch") { Say "branch rules" "exists" }
    elseif ($DryRun) { Say "branch rules" "would-create" }
    else {
        gh api -X POST "repos/$FullName/rulesets" --input $fRuleset *>$null
        Say "branch rules" $(if ($LASTEXITCODE -eq 0) { "done" } else { "plan-limited (private needs GitHub Pro)" })
    }

    # 2. Dependabot vulnerability alerts
    if ($DryRun) { Say "dependabot" "would-enable" }
    else {
        gh api -X PUT "repos/$FullName/vulnerability-alerts" --silent *>$null
        Say "dependabot" $(if ($LASTEXITCODE -eq 0) { "done" } else { "unavailable" })
    }

    # 3. Secret push protection
    if ($DryRun) { Say "secret push" "would-enable" }
    else {
        $resp = gh api -X PATCH "repos/$FullName" --input $fSecret 2>$null
        $state = try { ($resp | ConvertFrom-Json).security_and_analysis.secret_scanning_push_protection.status } catch { "" }
        Say "secret push" $(if ($state -eq "enabled") { "done" } else { "manual (UI toggle)" })
    }
}

# --- run only when invoked directly; skipped when dot-sourced by the tests ----
if ($MyInvocation.InvocationName -ne ".") {
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        Fail "gh CLI not found - https://cli.github.com"
        exit 1
    }

    if ($All) {
        $me = gh api user --jq .login 2>$null
        if (-not $me) {
            Fail "could not read the logged-in GitHub user - run: gh auth login"
            exit 1
        }
        # --paginate walks past the first 100 repos; one user lookup, not one per repo.
        $targets = @(gh api "user/repos?per_page=100&sort=full_name" --paginate `
            --jq ".[] | select(.owner.login == `"$me`") | .full_name" 2>$null)
    }
    elseif ($Repo) {
        $targets = @($Repo)
    }
    else {
        [Console]::Error.WriteLine("Usage: gh-guard.ps1 -Repo OWNER/REPOSITORY [-DryRun] [-Quiet]  |  -All [-DryRun] [-Quiet]")
        exit 1
    }

    # Unique temp names: a fixed name in the shared temp folder can be clobbered
    # or pre-created by another user, and two runs at once would overwrite each other.
    $enc      = [Text.UTF8Encoding]::new($false)
    $tag      = [Guid]::NewGuid().ToString("N")
    $fRuleset = Join-Path ([IO.Path]::GetTempPath()) "gh-guard-ruleset-$tag.json"
    $fSecret  = Join-Path ([IO.Path]::GetTempPath()) "gh-guard-secret-$tag.json"
    try {
        [IO.File]::WriteAllText($fRuleset, $branchJson, $enc)
        [IO.File]::WriteAllText($fSecret,  $secretJson,  $enc)
        foreach ($t in $targets) { Protect-Repo $t }
    }
    finally {
        Remove-Item $fRuleset, $fSecret -ErrorAction SilentlyContinue
    }
    if (-not $script:Quiet) {
        [Console]::Out.WriteLine("")
        [Console]::Out.WriteLine("Done.")
    }
}
