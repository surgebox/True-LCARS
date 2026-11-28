#!/usr/bin/env bash
set -euo pipefail

repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
branch=henry/lcars-dev-alternative

if ! git -C "$repo_dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    printf 'LCARS updater: this script must be run from a True-LCARS checkout.\n' >&2
    exit 1
fi

current_branch=$(git -C "$repo_dir" branch --show-current)
if [[ "$current_branch" != "$branch" ]]; then
    printf 'LCARS updater: expected branch %s, found %s.\n' "$branch" "${current_branch:-detached HEAD}" >&2
    exit 1
fi

git -C "$repo_dir" pull --ff-only origin "$branch"
exec "$repo_dir/install-fedora.sh"
