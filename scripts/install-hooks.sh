#!/usr/bin/env sh
set -eu
cd "$(dirname "$0")/.."
git config core.hooksPath scripts/hooks
echo "Installed git hooks (core.hooksPath=scripts/hooks)"
