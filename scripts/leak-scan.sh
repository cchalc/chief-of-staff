#!/usr/bin/env bash
# Leak scan for a PUBLIC repo. Fails when tracked files, unignored new files, or unpushed commit
# messages contain credentials, personal paths, real email addresses, private terms, or values from
# .env.local. Runs in `just check` and the worktrunk pre-merge hook. See
# .agents/behaviors/public-repo-hygiene/BEHAVIOR.md.
#
# Private terms (an employer's name, internal tool and project names) cannot be listed in a public
# file without leaking them, so they live in the gitignored .leak-terms.local: one term per line,
# matched case-insensitively, `#` comments allowed. Set COS_LEAK_TERMS_REQUIRED=1 in .env.local so
# a missing list fails the scan instead of warning.
#
# Exit codes: 0 clean, 1 findings, 2 the scan could not complete (never reported as clean).
set -euo pipefail
cd "$(dirname "$0")/.."
fail=0
self='scripts/leak-scan.sh'

# scan <label> <E|F|Fi> <pattern> [allow]
# One line per match (-o), so the allowlist judges a match, not a whole line. allow is an ERE that
# must match the whole matched text. git grep: 0 = match, 1 = none, 2+ = error (stops the scan).
scan() {
  local label="$1" mode="$2" pattern="$3" allow="${4:-}" out rc=0
  local -a flags=(-nIo -E)
  case "$mode" in F) flags=(-nIo -F) ;; Fi) flags=(-nIo -F -i) ;; esac
  out=$(git grep "${flags[@]}" --untracked --exclude-standard -e "$pattern" -- . ":!$self") || rc=$?
  case "$rc" in
    0) ;;
    1) return 0 ;;
    *) echo "leak-scan: git grep failed in '$label' (exit $rc); scan incomplete" >&2; exit 2 ;;
  esac
  if [ -n "$allow" ]; then
    out=$(printf '%s\n' "$out" | grep -vE ":($allow)\$" || true)
  fi
  if [ -n "$out" ]; then
    printf '%s\n' "$out"
    echo "leak-scan: $label (above)"
    fail=1
  fi
}

# scan_paths <label> <grep-flag> <pattern>: the same check over tracked and unignored file paths.
# git grep reads contents only, and a file or directory name is published too.
scan_paths() {
  local label="$1" pflag="$2" pattern="$3" out
  out=$(git ls-files --cached --others --exclude-standard | grep "$pflag" -e "$pattern" || true)
  if [ -n "$out" ]; then
    printf '  %s\n' "$out"
    echo "leak-scan: $label in a file path (above)"
    fail=1
  fi
}

# scan_messages <label> <grep-flag> <pattern>: the same check over unpushed commit messages.
# grep-flag is one token (-E, -F or -Fi).
# Co-authored-by trailers are skipped: tooling may require one, and it names a tool, not content.
scan_messages() {
  local label="$1" mflag="$2" pattern="$3" out
  out=$(printf '%s\n' "$messages" | grep -v '^Co-authored-by:' | grep "$mflag" -e "$pattern" || true)
  if [ -n "$out" ]; then
    printf '  %s\n' "$out"
    echo "leak-scan: $label in an unpushed commit message (above); reword it before pushing"
    fail=1
  fi
}

# git grep skips tracked files missing from the working tree; refuse to scan an incomplete tree.
missing=$(git ls-files --deleted)
if [ -n "$missing" ]; then
  printf '%s\n' "$missing"
  echo "leak-scan: tracked files are missing from the working tree; restore or git rm them" >&2
  exit 2
fi

# Unpushed commit messages: everything not on origin/main, or every commit when there is no remote.
messages=""
if git rev-parse --verify -q HEAD >/dev/null; then
  if git rev-parse --verify -q origin/main >/dev/null; then
    messages=$(git log --format=%B origin/main..HEAD)
  else
    messages=$(git log --format=%B HEAD)
  fi
fi

# 1. Credentials: cloud, VCS, chat and model-provider tokens, OAuth tokens, private keys.
cred='AKIA[0-9A-Z]{16}|gh[pousr]_[0-9A-Za-z]{30,}|github_pat_[0-9A-Za-z_]{40,}|xox[abprs]-[0-9A-Za-z-]{10,}'
cred="$cred"'|sk-(ant-)?[A-Za-z0-9_-]{20,}|AIza[0-9A-Za-z_-]{35}|ya29\.[0-9A-Za-z_-]+|dapi[0-9a-f]{32}'
cred="$cred"'|"refresh_token"[[:space:]]*:|BEGIN [A-Z ]*PRIVATE KEY'
scan "possible credential" E "$cred"
scan_messages "possible credential" -E "$cred"

# 2. Personal absolute paths. Use ~ or $HOME in docs and code.
paths='/(Users|home)/[A-Za-z0-9._-]+/'
scan "personal path; use ~ or \$HOME" E "$paths"
scan_paths "personal path" -E "$paths"
scan_messages "personal path" -E "$paths"

# 3. Email addresses, except reserved example domains (RFC 2606).
email='[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}'
scan "email address" E "$email" '[A-Za-z0-9._%+-]+@example\.(com|org|net)'
scan_messages "email address" -E "$email"

# The primary worktree holds the real .env.local and .leak-terms.local; a child links to them.
primary=$(git worktree list --porcelain | sed -n '1s/^worktree //p')
local_file() {  # local_file <name>: the worktree's file, else the primary's, else nothing
  if [ -f "$1" ]; then echo "$1"; elif [ -f "$primary/$1" ]; then echo "$primary/$1"; fi
}

# 4. Private terms from the gitignored list.
terms_file=$(local_file .leak-terms.local)
if [ -n "$terms_file" ]; then
  while IFS= read -r term || [ -n "$term" ]; do
    term="${term%%#*}"
    term="$(printf '%s' "$term" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g')"
    [ -n "$term" ] || continue
    scan "private term from .leak-terms.local" Fi "$term"
    scan_paths "private term from .leak-terms.local" -Fi "$term"
    scan_messages "private term from .leak-terms.local" -Fi "$term"
  done < "$terms_file"
elif [ "${COS_LEAK_TERMS_REQUIRED:-}" = 1 ]; then
  echo "leak-scan: COS_LEAK_TERMS_REQUIRED=1 but no .leak-terms.local here or in the primary" >&2
  exit 2
else
  echo "leak-scan: note: no .leak-terms.local; private-term scan skipped (generic scans ran)"
fi

# 5. Values from .env.local must never appear in tracked files. Lists (COS_DOMAIN_PATHS) are
# split on ':'. Values shorter than 8 characters are too generic to scan.
env_file=$(local_file .env.local)
if [ -n "$env_file" ]; then
  while IFS='=' read -r key value || [ -n "$key" ]; do
    case "$key" in ''|\#*|COS_MODEL_PROVIDER|COS_PORT|COS_LEAK_TERMS_REQUIRED) continue ;; esac
    value="${value%%#*}"; value="${value//\"/}"; value="${value//\'/}"
    value="$(printf '%s' "$value" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g')"
    IFS=':' read -r -a parts <<< "$value"
    for part in "${parts[@]}"; do
      [ ${#part} -ge 8 ] || continue
      scan "value of $key from .env.local" F "$part"
      scan_messages "value of $key from .env.local" -F "$part"
    done
  done < "$env_file"
fi

if [ "$fail" -ne 0 ]; then
  echo "leak-scan: FAILED"
  exit 1
fi
echo "leak-scan: clean"
