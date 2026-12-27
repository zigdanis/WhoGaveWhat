#!/bin/sh

set -eu

cd "$(dirname "$0")/.."

patterns='(TELEGRAM_BOT_TOKEN|BEGIN (RSA|OPENSSH|EC|DSA) PRIVATE KEY|https?://[^[:space:]]+:[^[:space:]@]+@|/Users/[^/[:space:]]+/)'

# git grep exits with 1 when nothing matches; any other failure means the files were not checked.
matches=$(git grep -nIE "$patterns" -- ':!scripts/check-secrets.sh') || [ $? -eq 1 ]

if [ -n "$matches" ]; then
	printf '%s\n' "Potential secret material or machine-specific paths found in tracked files:" >&2
	printf '%s\n' "$matches" >&2
	exit 1
fi

printf '%s\n' "No known secret patterns or machine-specific paths found in tracked files."
