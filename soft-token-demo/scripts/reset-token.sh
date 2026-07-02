#!/usr/bin/env bash
#
# reset-token.sh — return the environment to a clean state, then rebuild it:
#   delete token -> wipe project token store -> regenerate cert -> re-import.
#
# SAFETY: every destructive action is confined to THIS project's tokens/ and
# certs/ directories (guarded by assert_project_tokendir). The system SoftHSM
# directory (/usr/local/var/lib/softhsm, /opt/homebrew/var/lib/softhsm, …) is
# NEVER touched.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
# shellcheck source=/dev/null
. "$SCRIPT_DIR/common.sh"

trap 'rc=$?; [ "$rc" -ne 0 ] && log_error "reset-token.sh failed (exit $rc)"; exit $rc' EXIT

require_tools
assert_project_tokendir
ensure_softhsm_conf

log_step "Reset — wiping the project token store (project-only)"
log_info "Token store : $TOKENS_DIR"
delete_token
clean_token_store
log_ok "Token store is clean."

log_step "Rebuild — fresh token, certificate and import"
init_token
generate_certificate
import_key_and_cert

log_step "Verification"
verify_objects_present

log_ok "Reset complete — a fresh, clean test environment is ready."
printf "  Next: ${C_CYN}./scripts/verify-token.sh${C_RESET}  then  ${C_CYN}./scripts/test-sign.sh${C_RESET}\n"
