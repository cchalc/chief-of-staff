#!/usr/bin/env bash
# Create the next ADR from docs/adr/0000-template.md and add a Proposed row to the index.
# Usage: scripts/adr-new.sh "Decision title as a sentence"
set -euo pipefail
cd "$(dirname "$0")/.."

title="${1:-}"
if [ -z "$title" ]; then
  echo "usage: $0 \"Decision title\"" >&2
  exit 2
fi

last=$(find docs/adr -maxdepth 1 -name '[0-9][0-9][0-9][0-9]-*.md' -exec basename {} \; |
  sort | tail -1 | cut -c1-4)
next=$(printf '%04d' $((10#${last:-0} + 1)))
slug=$(printf '%s' "$title" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+|-+$//g')
file="docs/adr/$next-$slug.md"
today=$(date +%Y-%m-%d)
# Escape sed replacement metacharacters so a title with / or & is written as typed.
esc=$(printf '%s' "$title" | sed 's/[&/\\]/\\&/g')

sed -e "s/^# NNNN\. Title$/# $next. $esc/" \
    -e "s/^\*\*Status:\*\* .*/**Status:** Proposed/" \
    -e "s/^\*\*Date:\*\* .*/**Date:** $today/" \
    docs/adr/0000-template.md > "$file"

printf '| [%s](%s) | %s | Proposed | %s |\n' "$next" "$(basename "$file")" "$title" "$today" \
  >> docs/adr/README.md

echo "$file"
