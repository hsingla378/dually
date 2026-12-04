#!/bin/bash
# Prints the release notes for a version: a signing notice for ad-hoc builds, the version's
# CHANGELOG section and install instructions. Used by .github/workflows/release.yml.
#
#   scripts/release-notes.sh <version> [adhoc|developer-id]
#
# GitHub keeps single line breaks in release notes, so the CHANGELOG's hard-wrapped paragraphs and
# list items are joined into single lines. The CHANGELOG uses only headings, paragraphs and flat
# lists; keep it that way or extend the joining below.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=${1:?usage: scripts/release-notes.sh <version> [adhoc|developer-id]}
MODE=${2:-adhoc}
REPO=${GITHUB_REPOSITORY:-hsingla378/dually}
REF=${GITHUB_SHA:-main}

grep -q "^## \[$VERSION\]" CHANGELOG.md || { echo "CHANGELOG.md has no section for $VERSION" >&2; exit 1; }

if [[ $MODE == adhoc ]]; then
  echo "> [!IMPORTANT]"
  echo "> This build is **ad-hoc signed**. It isn't signed with an Apple Developer ID or notarized, so macOS blocks it the first time you open it. Open it once, then go to System Settings → Privacy & Security and click **Open Anyway** next to the message about Dually. You don't need to turn off Gatekeeper."
  echo
fi

# The section for this version, without its heading, up to the next version; wrapped lines joined.
awk -v v="$VERSION" '
  index($0, "## [" v "]") == 1 { f = 1; next }
  f && /^## \[/ { exit }
  !f { next }
  function flush() { if (buf != "") print buf; buf = "" }
  /^$/ { flush(); print ""; next }
  /^#/ { flush(); print; next }
  /^[-*] / { flush(); buf = $0; next }
  { line = $0; sub(/^ +/, "", line); buf = (buf == "" ? line : buf " " line) }
  END { flush() }
' CHANGELOG.md

cat <<EOF

## Install

Requires macOS 14.2 or later, on Apple silicon or Intel. Download the DMG, open it and drag Dually to Applications. Check the download against \`SHA256SUMS\` with \`shasum -a 256 -c SHA256SUMS --ignore-missing\`. Full instructions, including moving from Mezzo builds: [Installation](https://github.com/$REPO/blob/$REF/docs/INSTALLATION.md).

What has been tested, and how: [Feature status](https://github.com/$REPO/blob/$REF/docs/FEATURES.md).
EOF
