#!/usr/bin/env bash
# Whether CI's `android` job has work (.github/workflows/ci.yml). A step and
# not a job-level `if`: the final `test` job fails on a skipped job. Prints
# the answer and writes `run=true|false` to $GITHUB_OUTPUT; always exits 0.
# Unsure is `true`: only a proven "nothing changed" skips the Android build.
#
# Both comparisons are of two trees (no merge base), so they need no history:
#   pull_request: HEAD is GitHub's merge commit (checkout with fetch-depth 2),
#     so HEAD^1..HEAD is what the PR changes on main as it is now.
#   push to main: HEAD against the last commit whose push run here was green,
#     not the push's `before`: a push whose Android build failed, or whose
#     queued run was cancelled by a newer push, stays untested until a run
#     builds it, so a later docs-only push cannot turn green and deploy it.
#     Merge commits and force pushes need nothing special.
# Needs GH_TOKEN for `gh` (push only).
set -uo pipefail
export GIT_TERMINAL_PROMPT=0

# Everything the build reads: the Kotlin tests read contract/ (schema, rules,
# fixtures) and the web's sign-in phrases, plaque and tokens. The workflow and this script count too
paths=(androidClient contract .github/workflows/ci.yml scripts/ci-android-gate.sh scripts/ci-android-build.sh
    scripts/ci-android-robolectric.sh client/src/ui/screens/SignIn.js
    client/src/ui/screens/splashFit.js client/styles/screens.css client/tokens/tokens.json
    client/assets/logo-letters.svg client/assets/logo-jokers.png)

answer() {
    echo "android gate: run=$1 ($2)"
    if [ -n "${GITHUB_OUTPUT:-}" ]; then echo "run=$1" >> "$GITHUB_OUTPUT"; fi
    exit 0
}

cd "$(git rev-parse --show-toplevel)" || answer true 'no checkout to read'
[ -e androidClient ] || answer false 'no androidClient/ in this commit'

case "${GITHUB_EVENT_NAME:-}" in
    pull_request)
        [ "$(git rev-list --parents -n 1 HEAD 2>/dev/null | wc -w)" -eq 3 ] \
            || answer true 'HEAD is not a pull request merge commit'
        base="$(git rev-parse --verify --quiet 'HEAD^1^{commit}')" \
            || answer true 'the base commit is not in the checkout'
        ;;
    push)
        [ "${GITHUB_REF:-}" = refs/heads/main ] || answer true 'a push to another branch'
        base="$(gh api "repos/${GITHUB_REPOSITORY:-}/actions/workflows/ci.yml/runs?branch=main&event=push&status=success&per_page=1" \
            --jq '.workflow_runs[0].head_sha // ""')" || answer true 'could not list the runs on main'
        [[ "$base" =~ ^[0-9a-f]{40}$ ]] || answer true 'no green run on main found'
        git cat-file -e "$base^{commit}" 2>/dev/null \
            || git fetch --quiet --no-tags --depth=1 origin "$base" \
            || answer true "could not fetch the last green commit $base"
        ;;
    *) answer true "event '${GITHUB_EVENT_NAME:-}'" ;;
esac

git diff --quiet --no-ext-diff "$base" HEAD -- "${paths[@]}"
case $? in
    0) answer false "no change in ${paths[*]} since $base" ;;
    1) answer true "changed since $base: $(git diff --name-only "$base" HEAD -- "${paths[@]}" | sed -n '1,5p' | tr '\n' ' ')" ;;
    *) answer true "git diff failed against $base" ;;
esac
