#!/usr/bin/env bash
# Stage the patch a refresh job produced, and refuse it if it touches anything
# but the files that refresh is allowed to move.
#
# The refresh job downloads the newest release of a tool or provider and runs
# it — before anyone has read a release note. It therefore holds no token that
# can write. What it hands over is this patch, and the job that does hold the
# token must not take the patch on trust: a compromised binary upstream could
# have written anything into it.
#
# Usage: apply-refresh-patch.sh <patch> <allowed-path-regex>
# Leaves the changes staged in the index of the current repository.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "${SCRIPT_DIR}/common.sh"

PATCH="${1:?Usage: apply-refresh-patch.sh <patch> <allowed-path-regex>}"
ALLOWED="${2:?Usage: apply-refresh-patch.sh <patch> <allowed-path-regex>}"

# An empty or missing patch fails here too: git refuses both.
git apply --index "$PATCH" || error_exit 1 "Patch does not apply: ${PATCH}"

# --no-renames: a rename would otherwise be listed under its new name only.
staged="$(git diff --cached --name-only --no-renames)"

outside="$(grep -vE "$ALLOWED" <<<"$staged" || true)"
if [ -n "$outside" ]; then
  log_error "The refresh patch touches files it has no business touching:"
  sed 's/^/    /' <<<"$outside" >&2
  error_exit 1 "Refusing to commit it."
fi

log_success "Patch staged: $(wc -l <<<"$staged" | tr -d ' ') file(s), all allowed."
