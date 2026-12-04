#!/usr/bin/env bash
# Move every tool pin to the newest release, then let the pins check confirm
# the result is still declared in one place.
#
# No Dependabot ecosystem reads mise.toml, so nothing tells anyone a newer
# release exists. This is the half that does, with `mise latest`. It only ever
# rewrites mise.toml: GITHUB_TOKEN may not push edits to .github/workflows/.
#
# Outputs (via GITHUB_OUTPUT when set):
#   changed - "true" | "false"
#   summary - one markdown line per tool that moved
#
# It also rewrites mise.lock, which holds a checksum for every tool on every
# platform it is installed on. mise.toml pins a version; the lock pins the
# bytes, so a release whose assets are replaced after the fact no longer
# installs.
#
# Testing hooks: PINS_ROOT=<dir> points at another repository root; `mise` and
# `gh` are found on PATH, so a test can stub them.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "${SCRIPT_DIR}/common.sh"

ROOT="${PINS_ROOT:-$(cd "${SCRIPT_DIR}/../.." && pwd)}"
MISE="${ROOT}/mise.toml"
LOCK="${ROOT}/mise.lock"
# CI runners and the laptops this is developed on.
LOCK_PLATFORMS="linux-x64,macos-arm64"

# tool : GitHub repository, for the release-notes link in the summary.
MISE_TOOLS=(
  "terraform:hashicorp/terraform"
  "terragrunt:gruntwork-io/terragrunt"
  "tflint:terraform-linters/tflint"
  "pre-commit:pre-commit/pre-commit"
  "shellcheck:koalaman/shellcheck"
  "jq:jqlang/jq"
  "gitleaks:gitleaks/gitleaks"
  "zizmor:zizmorcore/zizmor"
)

summary=""

mise_pin() {
  sed -nE "s/^${1}[[:space:]]*=[[:space:]]*\"([^\"]*)\".*/\1/p" "$MISE" | head -1
}

# A tool pinned in mise.toml but missing above is never refreshed, and nothing
# says so -- gitleaks sat that way from the day it was added.
known=" ${MISE_TOOLS[*]%%:*} "
while IFS= read -r tool; do
  case "$known" in *" ${tool} "*) ;; *) error_exit 1 "mise.toml pins ${tool}, which refresh-tools.sh does not know; add it to MISE_TOOLS" ;; esac
done < <(awk '/^\[/ { tools = ($0 == "[tools]") } tools && /^[A-Za-z0-9_-]+[[:space:]]*=/ { sub(/[[:space:]]*=.*/, ""); print }' "$MISE")

for entry in "${MISE_TOOLS[@]}"; do
  tool="${entry%%:*}"; repo="${entry#*:}"
  current="$(mise_pin "$tool")"
  [ -n "$current" ] || continue # not pinned here; nothing to move
  latest="$(mise latest "$tool" 2>/dev/null | tr -d '[:space:]')"
  [ -n "$latest" ] || error_exit 1 "mise could not resolve the latest ${tool}"
  if [ "$current" = "$latest" ]; then
    log_info "${tool}: ${current} is current"
    continue
  fi
  log_warning "${tool}: ${current} → ${latest}"
  summary="${summary}- \`${tool}\`: ${current} → ${latest} ([release notes](https://github.com/${repo}/releases/tag/v${latest}))"$'\n'
  sed -i.bak -E "s|^(${tool}[[:space:]]*=[[:space:]]*)\"${current}\"|\1\"${latest}\"|" "$MISE"
  rm -f "${MISE}.bak"
done

# A rewrite that left a second declaration behind, or broke a pin, is exactly
# what the pins check exists to catch. Use it.
PINS_ROOT="$ROOT" bash "${SCRIPT_DIR}/check-version-pins.sh" >/dev/null ||
  error_exit 1 "Rewrite left the tool pins in a state the pins check rejects"

# Every run, not only when a pin moved: a lock that is missing, or lacks an
# entry, is as much a finding as an old pin.
lock_before="$(cat "$LOCK" 2>/dev/null || true)"
(cd "$ROOT" && mise lock --platform "$LOCK_PLATFORMS") || error_exit 1 "mise could not write mise.lock"
[ -s "$LOCK" ] || error_exit 1 "mise lock reported success but left no mise.lock"
if [ -z "$summary" ] && [ "$lock_before" != "$(cat "$LOCK")" ]; then
  log_warning "mise.lock changed although no pin moved"
  summary="- \`mise.lock\` changed although **no pin moved**: either it was missing or incomplete, or a release replaced its assets after publication. Read the diff — a checksum that changed for a version already locked is the second case."$'\n'
fi

if [ -z "$summary" ]; then
  log_success "Every tool pin is already on the newest release."
  changed=false
else
  changed=true
fi

if [ -n "${GITHUB_OUTPUT:-}" ]; then
  {
    echo "changed=${changed}"
    echo "summary<<EOF"
    printf '%s' "$summary"
    echo "EOF"
  } >>"$GITHUB_OUTPUT"
fi
