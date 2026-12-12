#!/bin/bash
# Xcode Cloud post-clone hook: download DuckDB and generate Xcode project
set -euo pipefail

echo "Running ci_post_clone: downloading DuckDB dylib..."
bash "$CI_PRIMARY_REPOSITORY_PATH/Libraries/download-duckdb.sh"

echo "Installing XcodeGen..."
brew install xcodegen

echo "Generating Xcode project from project.yml..."
cd "$CI_PRIMARY_REPOSITORY_PATH"

# App Store Connect rejects a build number it has already seen, so the value
# committed in project.yml can only be uploaded once. Use Xcode Cloud's
# monotonically increasing build number instead.
if [ -n "${CI_BUILD_NUMBER:-}" ]; then
    echo "Setting CURRENT_PROJECT_VERSION to Xcode Cloud build ${CI_BUILD_NUMBER}..."
    sed -i '' "s/CURRENT_PROJECT_VERSION: \"[0-9]*\"/CURRENT_PROJECT_VERSION: \"${CI_BUILD_NUMBER}\"/g" project.yml
    grep -q "CURRENT_PROJECT_VERSION: \"${CI_BUILD_NUMBER}\"" project.yml
fi

xcodegen generate
