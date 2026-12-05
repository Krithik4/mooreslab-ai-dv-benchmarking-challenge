#!/usr/bin/env bash
# Build a submission archive for each named design:
#   ./package.sh arbiter serial_rx ...   ->   <design>/tb/submission.zip
# The archive holds the files under <design>/tb and <design>/docs that Git does
# not ignore (so no tb/build output, no supplied RTL or specification), under a
# top-level <design>/ folder. It packages the working tree; a warning is
# printed when that differs from the last commit.
set -euo pipefail
cd "$(dirname "$0")"
for d in "$@"; do
  [ -d "$d/tb" ] && [ -d "$d/docs" ] || { echo "no such design: $d"; exit 1; }
  [ -z "$(git status --porcelain -- "$d/tb" "$d/docs")" ] || echo "warning: $d has uncommitted changes"
  out="$d/tb/submission.zip"
  rm -f "$out"
  git ls-files --cached --others --exclude-standard -- "$d/tb" "$d/docs" | grep -v "/.gitkeep$" | sort | TZ=UTC zip -X -q "$out" -@
  n=$(unzip -Z1 "$out" | wc -l)
  echo "$out: $n files, $(stat -c %s "$out") bytes, sha256 $(sha256sum "$out" | cut -c1-16)"
done
