#!/bin/sh
set -eu

root=$(pwd)
policy=$root/scripts/commits.mjs
repo=$(mktemp -d)
trap 'rm -rf "$repo"' EXIT
export GITHUB_OUTPUT="$repo/output"
cd "$repo"
git init -q -b main
git config user.email test@example.com
git config user.name Test
git config commit.gpgSign false
git config core.hooksPath "$root/hooks"

commit() { git commit -q --allow-empty -m "$1"; }
expect_failure() {
  reason=$1
  shift
  if "$@" >"$repo/diagnostics" 2>&1 || ! grep -Fq "$reason" "$repo/diagnostics"; then
    echo "Expected '$reason' from: $*" >&2
    cat "$repo/diagnostics" >&2
    exit 1
  fi
}
plan() {
  : >"$GITHUB_OUTPUT"
  node "$policy" monthly v1.9.9
  if [ "$1" = skip ]; then
    test ! -s "$GITHUB_OUTPUT"
  else
    grep -Fxq "tag=$1" "$GITHUB_OUTPUT"
  fi
}

commit 'chore: initialize'
git tag v1.9.9
plan skip
expect_failure 'expected type(scope)' commit 'Add Arabic translation'
commit 'fix(api): handle expired certificates'
commit 'build(deps-dev): bump eslint'
commit 'test(deps): bump playwright'
commit 'docs(deps): bump astro'
commit 'ci(deps): bump checkout'
plan skip
commit 'build(deps): update application packages'
plan v1.9.10
deps=$(git rev-parse HEAD)

# Model the interval between planning and tagging in a separate checkout.
git clone -q . snapshot
verify() { (cd snapshot && node "$policy" verify "$1" main); }
verify v1.9.9
expect_failure 'published release disagree' verify v1.10.0
git tag v1.10.0
expect_failure 'version tags changed' verify v1.9.9
git tag -d v1.10.0 >/dev/null
commit 'feat(ui): add Arabic translation'
expect_failure 'Default branch or version tags changed' verify v1.9.9
commit 'chore(deps): bump Go packages'
plan skip

# PRs can squash work in progress; the same commits must not be pushed directly.
git checkout -q --detach "$deps"
git commit -q --allow-empty --no-verify -m 'Unclassified change'
commit 'fix: correct the error message'
printf 'fix: correct the error message\n' | node "$policy" pr "$deps..HEAD"
printf 'Invalid PR title\n' | expect_failure 'expected type(scope)' node "$policy" pr "$deps..HEAD"
expect_failure 'expected type(scope)' node "$policy" monthly v1.9.9
expect_failure 'expected type(scope)' "$root/hooks/pre-push" origin <<EOF
refs/heads/main $(git rev-parse HEAD) refs/heads/main $deps
EOF

for message in 'build(deps)!: incompatible upgrade' 'fix: change API

BREAKING CHANGE: remove endpoint' 'refactor: change format

BREAKING-CHANGE: remove field'; do
  git checkout -q --detach "$deps"
  commit "$message"
  commit 'test: cover new behavior'
  printf 'fix(api): change endpoint\n' | expect_failure 'Add ! to the PR title' node "$policy" pr "$deps..HEAD"
  printf 'fix(api)!: change endpoint\n' | node "$policy" pr "$deps..HEAD"
  plan skip
done

git checkout -q --detach "$deps"
git tag v1.10.0-rc.1
plan skip
git tag v1.9.10
# A failed dispatch leaves a tag but no new release. Even subsequent dependency
# updates must wait for that exact tag to be published.
commit 'build(deps): update another package'
: >"$GITHUB_OUTPUT"
expect_failure 'incomplete release' node "$policy" monthly v1.9.9
test ! -s "$GITHUB_OUTPUT"
node "$policy" monthly v1.9.10
grep -Fxq 'tag=v1.9.11' "$GITHUB_OUTPUT"

# Exercise the installer and real pushes without contacting GitHub.
export GIT_CONFIG_GLOBAL="$repo/gitconfig"
git config --global user.email test@example.com
git config --global user.name Test
git init -q -b latest automation
cp -R "$root/hooks" "$root/scripts" automation/
git -C automation add hooks scripts
git -C automation commit -qm 'chore: publish hooks'
git config --global url."file://$repo/automation".insteadOf https://github.com/dougmaitelli/gh-actions.git
git init -q --bare remote
git init -q -b main 'work tree'
cd 'work tree'
git remote add origin "$repo/remote"
sh "$root/install-hooks.sh" 'printf x >> checks'
expect_failure 'expected type(scope)' commit 'No prefix'
commit 'chore: initialize'
git branch other
git push -q origin main other
test "$(cat checks)" = x

git commit -q --allow-empty --no-verify -m 'No prefix'
expect_failure 'expected type(scope)' git push -q origin main
test "$(cat checks)" = x
git checkout -q other
commit 'fix: correct the output'
sh "$root/install-hooks.sh" 'echo "local lint failed" >&2; exit 1'
expect_failure 'local lint failed' git push -q origin other
sh "$root/install-hooks.sh"
git push -q origin other
