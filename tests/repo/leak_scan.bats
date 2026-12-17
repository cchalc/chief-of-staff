#!/usr/bin/env bats
# Tests for scripts/leak-scan.sh. Each test builds a throwaway git repo with a copy of the script.
# Planted leaks are assembled at runtime so this file never matches the scan itself.

setup() {
  repo="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$repo/scripts"
  cp "$BATS_TEST_DIRNAME/../../scripts/leak-scan.sh" "$repo/scripts/"
  cd "$repo"
  # No template and no hooks: the machine's own git hooks must not judge these throwaway commits.
  git init -q -b main --template=
  mkdir -p "$BATS_TEST_TMPDIR/nohooks"
  git config core.hooksPath "$BATS_TEST_TMPDIR/nohooks"
  git config user.name "Test"
  git config user.email "test@example.com"
  git config commit.gpgsign false
  echo "hello" > README.md
  git add . && git commit -qm "Initial commit"
  at="@"
  unset COS_LEAK_TERMS_REQUIRED
}

scan() { run bash scripts/leak-scan.sh; }

@test "a clean repo passes" {
  scan
  [ "$status" -eq 0 ]
  [[ "$output" == *"leak-scan: clean"* ]]
}

@test "a real-looking email address fails" {
  echo "contact: someone${at}corp-mail.test" > notes.md
  scan
  [ "$status" -eq 1 ]
  [[ "$output" == *"email address"* ]]
}

@test "an example.com email passes" {
  echo "contact: someone${at}example.com" > notes.md
  scan
  [ "$status" -eq 0 ]
}

@test "a personal absolute path fails" {
  echo "see /Us""ers/somebody/projects/x" > notes.md
  scan
  [ "$status" -eq 1 ]
  [[ "$output" == *"personal path"* ]]
}

@test "a credential-shaped token fails" {
  printf 'token = gh%s_%s\n' p "abcdefghijklmnopqrstuvwxyz0123456789" > config.txt
  scan
  [ "$status" -eq 1 ]
  [[ "$output" == *"possible credential"* ]]
}

@test "a private term from .leak-terms.local fails, case-insensitively" {
  printf '# private\nAcmeCorp\n' > .leak-terms.local
  echo ".leak-terms.local" > .gitignore
  echo "notes about acmecorp tooling" > notes.md
  scan
  [ "$status" -eq 1 ]
  [[ "$output" == *"private term"* ]]
}

@test "a private term in an unpushed commit message fails" {
  printf 'AcmeCorp\n' > .leak-terms.local
  echo ".leak-terms.local" > .gitignore
  git add .gitignore && git commit -qm "Add the AcmeCorp sync"
  scan
  [ "$status" -eq 1 ]
  [[ "$output" == *"unpushed commit message"* ]]
}

@test "a private term in a file or directory name fails" {
  printf 'AcmeCorp\n' > .leak-terms.local
  echo ".leak-terms.local" > .gitignore
  mkdir -p .acmecorp && echo "{}" > .acmecorp/config.json
  scan
  [ "$status" -eq 1 ]
  [[ "$output" == *"in a file path"* ]]
}

@test "a Co-authored-by trailer is not scanned" {
  git commit -q --allow-empty -m "Tidy" -m "Co-authored-by: Bot <bot${at}corp-mail.test>"
  scan
  [ "$status" -eq 0 ]
}

@test "a missing term list fails closed when required" {
  COS_LEAK_TERMS_REQUIRED=1 run bash scripts/leak-scan.sh
  [ "$status" -eq 2 ]
}

@test "a missing term list only warns when not required" {
  scan
  [ "$status" -eq 0 ]
  [[ "$output" == *"private-term scan skipped"* ]]
}

@test "a value from .env.local in a tracked file fails" {
  printf 'COS_HOME=/var/state/very-private-dir\n' > .env.local
  echo ".env.local" > .gitignore
  echo "state is in /var/state/very-private-dir" > notes.md
  scan
  [ "$status" -eq 1 ]
  [[ "$output" == *"value of COS_HOME"* ]]
}

@test "each COS_DOMAIN_PATHS entry is scanned" {
  printf 'COS_DOMAIN_PATHS=/opt/packs/first-pack:/opt/packs/second-pack\n' > .env.local
  echo ".env.local" > .gitignore
  echo "uses /opt/packs/second-pack" > notes.md
  scan
  [ "$status" -eq 1 ]
  [[ "$output" == *"value of COS_DOMAIN_PATHS"* ]]
}

@test "a tracked file missing from the tree stops the scan" {
  rm README.md
  scan
  [ "$status" -eq 2 ]
}
