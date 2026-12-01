#!/usr/bin/env bash
# The android job's Gradle run (.github/workflows/ci.yml). A red job here holds
# the production deploy, so a failed DOWNLOAD (Maven Central answered 429 on the
# job's first run, 2026-12-01) is tried again after a pause. A compile error, a
# failed test or lint is never retried: a retry must not hide a flaky test.
# Usage: scripts/ci-android-build.sh <gradle args> (run from androidClient/)
set -u -o pipefail
log="$(mktemp)"
trap 'rm -f "$log"' EXIT
downloads='Received status code (408|429|5[0-9][0-9]) from server|Could not (GET|HEAD) |Failed to fetch maven artifact|Connect timed out|Read timed out|Connection reset|Connection refused|Temporary failure in name resolution|Remote host terminated the handshake'
tests='There were failing tests|Compilation error|e: file:|Lint found (fatal )?errors'
for pause in ${CI_ANDROID_PAUSES:-30 90 0}; do
    ./gradlew "$@" 2>&1 | tee "$log"
    rc=${PIPESTATUS[0]}
    [ "$rc" -eq 0 ] && exit 0
    if grep -qE "$tests" "$log" || ! grep -qE "$downloads" "$log"; then
        exit "$rc"
    fi
    [ "$pause" -eq 0 ] && break
    echo "::warning::Android: a download failed; trying again in ${pause}s"
    sleep "$pause"
done
exit "$rc"
