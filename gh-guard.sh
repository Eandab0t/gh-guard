#!/usr/bin/env bash
# gh-guard - protect a GitHub repo against accidental code loss.
#
# Applies three guards:
#   1. Branch ruleset  - force-pushes and default-branch deletion blocked
#                        for everyone, including you.
#   2. Dependabot      - vulnerability alerts for dependencies.
#   3. Secret push     - pushes containing API keys/tokens are rejected.
#
# Usage:
#   gh-guard.sh --repo OWNER/REPOSITORY protect one repo
#   gh-guard.sh --all                  protect every repo you own
#   gh-guard.sh --repo ... --dry-run   preview only, change nothing
#   gh-guard.sh --repo ... --quiet     warnings and failures only
#
# Output: [+] ok, [!] needs attention, [x] failure. Plain text when stdout is
# piped or when NO_COLOR is set.
#
# Requires: gh CLI authenticated (gh auth login), admin rights on the repo.
# Note: branch rules on PRIVATE repos need GitHub Pro; free plan = public only.
# Safe to re-run: existing rules are skipped.

set -u

DRY_RUN=0
REPO=""
ALL=0
QUIET=0

BRANCH_JSON='{"name":"protect-default-branch","target":"branch","enforcement":"active","conditions":{"ref_name":{"include":["~DEFAULT_BRANCH"],"exclude":[]}},"bypass_actors":[],"rules":[{"type":"deletion"},{"type":"non_fast_forward"}]}'
SECRET_JSON='{"security_and_analysis":{"secret_scanning_push_protection":{"status":"enabled"}}}'

# --- output: [+] ok  [!] needs attention  [x] failure -------------------------

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
    C_OK=$'\033[32m'; C_MUTE=$'\033[90m'; C_WARN=$'\033[33m'; C_ERR=$'\033[31m'; C_OFF=$'\033[0m'
else
    C_OK=""; C_MUTE=""; C_WARN=""; C_ERR=""; C_OFF=""
fi

say() {  # say LABEL STATE
    local sym="!" color="$C_WARN"
    case "$2" in
        done)   sym="+" ; color="$C_OK"   ;;
        exists) sym="+" ; color="$C_MUTE" ;;
    esac
    if [ "$QUIET" -eq 1 ] && [ "$sym" = "+" ]; then return 0; fi
    printf '%s[%s]%s %-13s: %s\n' "$color" "$sym" "$C_OFF" "$1" "$2"
}

section() {
    [ "$QUIET" -eq 1 ] && return 0
    printf '\n== %s ==\n' "$1"
}

fail() {
    printf '%s[x]%s %s\n' "$C_ERR" "$C_OFF" "$1" >&2
}

usage() {
    printf 'Usage: gh-guard.sh --repo OWNER/REPOSITORY [--dry-run] [--quiet]  |  --all [--dry-run] [--quiet]\n' >&2
    exit 1
}

guard() {
    local repo=$1
    section "$repo"

    # 1. Branch ruleset (force-push + deletion on the default branch)
    if gh api "repos/$repo/rulesets" --jq '.[].name' 2>/dev/null | grep -qx 'protect-default-branch'; then
        say "branch rules" "exists"
    elif [ "$DRY_RUN" -eq 1 ]; then
        say "branch rules" "would-create"
    else
        local f
        f=$(mktemp)
        printf '%s' "$BRANCH_JSON" >"$f"
        if gh api -X POST "repos/$repo/rulesets" --input "$f" >/dev/null 2>&1; then
            say "branch rules" "done"
        else
            say "branch rules" "plan-limited (private needs GitHub Pro)"
        fi
        rm -f "$f"
    fi

    # 2. Dependabot vulnerability alerts
    if [ "$DRY_RUN" -eq 1 ]; then
        say "dependabot" "would-enable"
    elif gh api -X PUT "repos/$repo/vulnerability-alerts" --silent >/dev/null 2>&1; then
        say "dependabot" "done"
    else
        say "dependabot" "unavailable"
    fi

    # 3. Secret push protection
    if [ "$DRY_RUN" -eq 1 ]; then
        say "secret push" "would-enable"
    else
        local f st
        f=$(mktemp)
        printf '%s' "$SECRET_JSON" >"$f"
        st=$(gh api -X PATCH "repos/$repo" --input "$f" 2>/dev/null \
             --jq '.security_and_analysis.secret_scanning_push_protection.status' || true)
        if [ "$st" = "enabled" ]; then
            say "secret push" "done"
        else
            say "secret push" "manual (UI toggle)"
        fi
        rm -f "$f"
    fi
}

# --- run only when invoked directly; skipped when sourced by the tests --------
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    while [ $# -gt 0 ]; do
        case "$1" in
            --repo)    [ -n "${2:-}" ] || usage; REPO="$2"; shift 2 ;;
            --all)     ALL=1; shift ;;
            --dry-run) DRY_RUN=1; shift ;;
            --quiet)   QUIET=1; shift ;;
            -h|--help) usage ;;
            *) echo "unknown arg: $1" >&2; usage ;;
        esac
    done

    command -v gh >/dev/null 2>&1 || { fail "gh CLI not found - https://cli.github.com"; exit 1; }

    if [ "$ALL" -eq 1 ]; then
        me=$(gh api user --jq .login 2>/dev/null)
        if [ -z "$me" ]; then
            fail "could not read the logged-in GitHub user - run: gh auth login"
            exit 1
        fi
        repos=$(gh api "user/repos?per_page=100" --paginate \
                --jq ".[] | select(.owner.login==\"$me\") | .full_name") || {
            fail "could not list repositories for $me"
            exit 1
        }
        for r in $repos; do guard "$r"; done
    elif [ -n "$REPO" ]; then
        guard "$REPO"
    else
        usage
    fi

    [ "$QUIET" -eq 1 ] || printf '\nDone.\n'
fi
