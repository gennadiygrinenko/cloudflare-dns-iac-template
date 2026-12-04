#!/usr/bin/env bash
# Terraform state operations: import-domain, remove-domain, move-domain.
# Called by the state-ops GitHub Actions workflow.
#
# Usage: state-ops.sh <operation> <zone> <domain> [from_zone]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "${SCRIPT_DIR}/common.sh"

OPERATION="${1:?operation required}"
ZONE="${2:?zone required}"
DOMAIN="${3:?domain required}"
FROM_ZONE="${4:-}"

# These arrive from a workflow_dispatch form and end up in a path, a URL query
# and a regular expression. A zone is a directory name; a domain is a hostname.
valid_zone() { [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]]; }
valid_zone "$ZONE" || error_exit 1 "Invalid zone name: ${ZONE}"
[ -z "$FROM_ZONE" ] || valid_zone "$FROM_ZONE" || error_exit 1 "Invalid source zone name: ${FROM_ZONE}"
[[ "$DOMAIN" =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z0-9-]+$ ]] ||
  error_exit 1 "Invalid domain: ${DOMAIN} (lowercase hostname expected, e.g. acme-corp.io)"

# Absolute, because tg_init leaves the process inside a zone directory: with a
# relative path, move-domain resolved the target against the source directory
# and failed after it had already emptied the source state.
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
ZONES_DIR="${REPO_ROOT}/envs/cloudflare/zones"
ZONE_DIR="${ZONES_DIR}/${ZONE}"

# Resources for one domain carry two key shapes: ["domain"] for the zone, its
# settings and rulesets, and ["domain__type__name__hash"] for DNS records.
# Anchor on the opening bracket and quote, then accept either ending.
#
# A state that cannot be read is not an empty one. With the listing piped
# straight into grep and its stderr discarded, an expired token read as "domain
# not in state": remove-domain reported success having removed nothing, and
# move-domain went on to import into the target while the source still held
# the domain.
domain_resources() {
  local escaped="${DOMAIN//./\\.}" listing
  listing="$(terragrunt state list)" || error_exit 1 "Could not read state in $(pwd) — refusing to treat it as empty."
  grep -E "\[\"${escaped}(\"|__)" <<<"$listing" || true
}

get_zone_id() {
  local domain="$1"
  curl -sSf -X GET "https://api.cloudflare.com/client/v4/zones?name=${domain}" \
    -H "Authorization: Bearer ${CLOUDFLARE_API_TOKEN}" \
    -H "Content-Type: application/json" \
    | jq -r '.result[0].id // empty'
}

tg_init() {
  local dir="$1"
  cd "$dir"
  terragrunt init --non-interactive -reconfigure 2>&1 | tail -5
}

import_domain() {
  log_section "Import domain: ${DOMAIN} → zone: ${ZONE}"
  [ -d "$ZONE_DIR" ] || error_exit 1 "Zone directory not found: ${ZONE_DIR}"

  ZONE_ID=$(get_zone_id "$DOMAIN") || error_exit 1 "Could not fetch zone ID for ${DOMAIN}"
  [ -n "$ZONE_ID" ]                || error_exit 1 "Zone ID empty for ${DOMAIN} — is it in Cloudflare?"

  log_info "Zone ID: ${ZONE_ID}"
  tg_init "$ZONE_DIR"

  RESOURCE="module.dns_zone.cloudflare_zone.this[\"${DOMAIN}\"]"
  # A failed listing is tolerated here and nowhere else: a zone that has never
  # been applied has no state to list, and that is the usual first import. If
  # the listing failed for a worse reason, the import below fails loudly too.
  # Not piped into grep -q, which under pipefail can report a match as failure.
  listing="$(terragrunt state list 2>/dev/null || true)"
  if grep -qF "$RESOURCE" <<<"$listing"; then
    log_warning "${DOMAIN} already in state — skipping zone import."
  else
    log_info "Importing zone ${DOMAIN}..."
    terragrunt import --non-interactive "$RESOURCE" "$ZONE_ID"
    log_success "Zone imported."
  fi

  log_warning "Only the zone is imported. Records that already exist in Cloudflare are not,"
  log_warning "and an apply would try to create them again — run \`make imports zone=${ZONE}\` first."
}

remove_domain() {
  log_section "Remove domain: ${DOMAIN} from zone: ${ZONE}"
  [ -d "$ZONE_DIR" ] || error_exit 1 "Zone directory not found: ${ZONE_DIR}"

  tg_init "$ZONE_DIR"

  RESOURCES=$(domain_resources)
  if [ -z "$RESOURCES" ]; then
    log_warning "${DOMAIN} not found in state — nothing to remove."
    exit 0
  fi

  log_info "Resources to remove:"
  echo "$RESOURCES" | sed 's/^/    /'

  echo "$RESOURCES" | while IFS= read -r resource; do
    [ -z "$resource" ] && continue
    log_info "Removing: ${resource}"
    terragrunt state rm "$resource"
  done

  log_success "All resources for ${DOMAIN} removed from state."
}

move_domain() {
  log_section "Move domain: ${DOMAIN} from ${FROM_ZONE} → ${ZONE}"
  [ -n "$FROM_ZONE" ] || error_exit 1 "from_zone required for move-domain"

  FROM_DIR="${ZONES_DIR}/${FROM_ZONE}"
  [ -d "$FROM_DIR" ] || error_exit 1 "Source zone directory not found: ${FROM_DIR}"
  [ -d "$ZONE_DIR" ] || error_exit 1 "Target zone directory not found: ${ZONE_DIR}"

  log_info "Removing ${DOMAIN} from ${FROM_ZONE} state..."
  tg_init "$FROM_DIR"
  RESOURCES=$(domain_resources)
  if [ -n "$RESOURCES" ]; then
    echo "$RESOURCES" | while IFS= read -r resource; do
      [ -z "$resource" ] && continue
      terragrunt state rm "$resource"
    done
    log_success "Removed from ${FROM_ZONE}."
  else
    log_warning "${DOMAIN} not found in ${FROM_ZONE} state."
  fi

  log_info "Importing ${DOMAIN} into ${ZONE}..."
  import_domain
  log_success "${DOMAIN} moved from ${FROM_ZONE} to ${ZONE}."
}

case "$OPERATION" in
  import-domain) import_domain ;;
  remove-domain) remove_domain ;;
  move-domain)   move_domain ;;
  *) error_exit 1 "Unknown operation: ${OPERATION}. Use: import-domain | remove-domain | move-domain" ;;
esac
