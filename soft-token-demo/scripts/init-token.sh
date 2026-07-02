#!/usr/bin/env bash
#
# init-token.sh — create the test token end-to-end:
#   1. generate softhsm2.conf (tokendir = project tokens/)
#   2. init the SoftHSM token  (label=CMC_TEST)
#   3. generate the RSA-2048 self-signed certificate
#   4. import the private key (PKCS#8 DER) + certificate (DER)
#   5. verify both objects are present in the token
#
# If the token already exists it asks "Reset? (Y/N)". On any mid-run failure it
# rolls back the half-created token so you never end up in a broken state.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
# shellcheck source=/dev/null
. "$SCRIPT_DIR/common.sh"

ROLLBACK=0
cleanup() {
  local rc=$?
  if [ "$rc" -ne 0 ] && [ "$ROLLBACK" -eq 1 ]; then
    log_warn "Failure detected — rolling back the partially-created token..."
    delete_token || true
  fi
  [ "$rc" -ne 0 ] && log_error "init-token.sh failed (exit $rc)."
  exit $rc
}
trap cleanup EXIT

require_tools
ensure_softhsm_conf

log_step "Token initialization (label='$TOKEN_LABEL')"

if token_exists; then
  log_warn "A token labelled '$TOKEN_LABEL' already exists in $TOKENS_DIR."
  if [ "${ASSUME_YES:-0}" = "1" ]; then
    reply="Y"; log_info "ASSUME_YES=1 -> resetting without prompting."
  else
    printf "Reset? (Y/N) "
    read -r reply
  fi
  case "$reply" in
    [Yy]*)
      ROLLBACK=1
      delete_token
      clean_token_store
      ;;
    *)
      log_info "Keeping the existing token. Nothing changed."
      ROLLBACK=0
      exit 0
      ;;
  esac
fi

ROLLBACK=1
init_token
generate_certificate
import_key_and_cert

log_step "Post-import verification"
verify_objects_present

ROLLBACK=0
log_ok "Token '$TOKEN_LABEL' is ready."
printf "  Module : %s\n" "$PKCS11_MODULE"
printf "  Next   : ${C_CYN}./scripts/verify-token.sh${C_RESET}  then  ${C_CYN}./scripts/test-sign.sh${C_RESET}\n"
