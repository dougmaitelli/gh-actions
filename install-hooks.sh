#!/bin/sh
set -eu

install_hooks() {
  if [ "$#" -gt 1 ]; then
    echo 'Usage: install-hooks.sh ["pre-push command"]' >&2
    exit 2
  fi
  command -v node >/dev/null || { echo 'Git hooks require Node.js.' >&2; exit 1; }

  git_dir=$(git rev-parse --absolute-git-dir)
  dir="$git_dir/gh-actions/latest"
  if [ -d "$dir/.git" ]; then
    git -C "$dir" pull --ff-only
  else
    git clone --depth 1 --branch latest https://github.com/dougmaitelli/gh-actions.git "$dir"
  fi

  # Only an explicit install can change the command, not a branch checkout.
  git config --local gh-actions.prePush "${1-}"
  git config --local core.hooksPath "$dir/hooks"
}

install_hooks "$@"
