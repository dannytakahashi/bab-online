#!/usr/bin/env bash
# The Android jar the Robolectric tests run on (@Config(sdk = [34]), Robolectric
# 4.14.1). Robolectric downloads it inside the tests, where Gradle's retries and
# cache do not reach: one refused download turned main red and held the production
# deploy (2026-12-01). Put it where Robolectric looks first (~/.m2), from Maven
# Central or its Google mirror, checked against the pinned sha512.
# A new @Config sdk or Robolectric version needs its jar here; until then that jar
# is downloaded inside the tests, as before.
set -euo pipefail
version=14-robolectric-10818077-i7
jar=7cdc0b1306e7865f1acd25a363073149654caee5b8e278c5ae37ff4724185724eff39f0b0111800b521e640bb28698d9d2e655134a801569a0f07470e7b5f455
pom=fb97a3028bb1eb4c4b3d1ab9c23c8b6b245842139f76194afc16afe002a212c2f93baff400a83cb6f35e525d0753e5b13aeda172fbdf0f628b25d21aa4a065d6

dir="${M2_REPOSITORY:-$HOME/.m2/repository}/org/robolectric/android-all-instrumented/$version"
base="android-all-instrumented-$version"
mkdir -p "$dir"
sum() { if command -v sha512sum > /dev/null; then sha512sum "$1"; else shasum -a 512 "$1"; fi | cut -d' ' -f1; }

get() {
    local file="$base.$1" want="$2" mirror try
    for try in 1 2 3; do
        for mirror in https://repo1.maven.org/maven2 https://maven-central.storage-download.googleapis.com/maven2; do
            if [ -f "$dir/$file" ] && [ "$(sum "$dir/$file")" = "$want" ]; then
                printf %s "$want" > "$dir/$file.sha512"
                return 0
            fi
            rm -f "$dir/$file"
            curl -fsSL --connect-timeout 20 --max-time 240 -o "$dir/$file" \
                "$mirror/org/robolectric/android-all-instrumented/$version/$file" ||
                echo "::warning::Robolectric: $file from $mirror failed (try $try)"
        done
        sleep "$((try * ${CI_ROBOLECTRIC_PAUSE:-15}))"
    done
    [ -f "$dir/$file" ] && [ "$(sum "$dir/$file")" = "$want" ] && printf %s "$want" > "$dir/$file.sha512"
}

get pom "$pom"
get jar "$jar"
echo "Robolectric: $dir/$base.jar"
