#!/bin/sh

# Xcode Cloud runs this automatically right after cloning, before the build.
# Longshore's .xcodeproj is not committed — it is generated from project.yml
# by XcodeGen — so generate it here or the build fails with
# "Project Longshore.xcodeproj does not exist at the root of the repository".

set -e

echo "Installing XcodeGen..."
brew install xcodegen

echo "Generating Longshore.xcodeproj from project.yml..."
cd "$CI_PRIMARY_REPOSITORY_PATH"
xcodegen generate

echo "Done. Project generated:"
ls -d Longshore.xcodeproj
