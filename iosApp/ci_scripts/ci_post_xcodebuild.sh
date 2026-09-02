#!/bin/sh
# Saves the cold Kotlin/Native and Gradle costs into DerivedData - the one
# directory Xcode Cloud keeps between builds - so ci_post_clone.sh can restore
# them and later builds skip the twenty-minute toolchain download.
set -e
[ -n "${CI_DERIVED_DATA_PATH:-}" ] || exit 0

CACHE="$CI_DERIVED_DATA_PATH/kmp-cache"
rm -rf "$CACHE"
mkdir -p "$CACHE"
[ -d "$HOME/.konan" ] && cp -R "$HOME/.konan" "$CACHE/konan"
[ -d "$HOME/.gradle/wrapper" ] && cp -R "$HOME/.gradle/wrapper" "$CACHE/gradle-wrapper"
echo "==> cached kmp toolchains for the next build"
