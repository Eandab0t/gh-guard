# gh-guard

One-command protection for GitHub projects: blocks force-pushes over the default
branch, blocks branch deletion (applies to you too), and enables Dependabot +
secret-push protection. Safe to re-run — existing rules are skipped.

## Every new project

**Windows (PowerShell):**
```powershell
.\gh-guard.ps1 -Repo OWNER/REPOSITORY
```

**Linux / macOS / Git Bash:**
```bash
./gh-guard.sh --repo OWNER/REPOSITORY
```

## Protect everything you own

```powershell
.\gh-guard.ps1 -All          # Windows
./gh-guard.sh --all          # Linux
```

## Preview without changing anything

Add `--dry-run` / `-DryRun` to any invocation.

## Quieter output

Add `--quiet` / `-Quiet` to print warnings and failures only (skips `[+]`
lines and section headers).

## Output format

Each check prints `[+] label : state` when fine and `[!] label : state` when
it needs attention; hard failures print `[x] message` on stderr. Output is
plain text when piped or when `NO_COLOR` is set. Nothing sensitive (tokens,
local paths) is ever printed.

## Tests

Offline, no `gh` calls:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-tests.ps1
bash tests/run-tests.sh
```

## What each guard does

| Guard | Effect |
|---|---|
| `protect-default-branch` ruleset | Force-push blocked, branch deletion blocked — `bypass: never`, so it applies to the owner too |
| Dependabot alerts | Email alerts for vulnerable dependencies |
| Secret push protection | Pushes containing API keys/tokens are rejected |

## Plan limitation

Branch rulesets on **private** repos require **GitHub Pro** (~$4/mo). On the
free plan they work on **public** repos only. The script reports
`plan-limited` for private repos — if you upgrade later, just re-run and it
applies everywhere.

## One-time manual toggles

Repos showing `secret push : manual (UI toggle)` need one click:
Repo → Settings → Advanced Security → enable "Secret scanning push protection".

## Requirements

- `gh` CLI installed and logged in (`gh auth login`)
- Admin rights on the target repo
