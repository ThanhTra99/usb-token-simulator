#!/usr/bin/env bash
#
# verify-token.sh — read-only inspection of the token. Shows the slot, label,
# object ids, the certificate (subject + serial, read back FROM the token), and
# the private-key metadata. The private key is never exported off the token.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
# shellcheck source=/dev/null
. "$SCRIPT_DIR/common.sh"

trap 'rc=$?; [ "$rc" -ne 0 ] && log_error "verify-token.sh failed (exit $rc)"; exit $rc' EXIT

require_tools
ensure_softhsm_conf

if ! token_exists; then
  die "Token '$TOKEN_LABEL' is not initialized. Run ./scripts/init-token.sh first."
fi

log_step "Slot / token"
"$PKCS11_TOOL" --module "$PKCS11_MODULE" --list-slots 2>/dev/null \
  | grep -A3 -iE "token label[[:space:]]*:[[:space:]]*${TOKEN_LABEL}|^Slot" \
  | sed 's/^/  /' || true
slot="$(token_slot_id || true)"
printf "  ${C_BOLD}Slot ID${C_RESET}      : %s\n" "${slot:-<see list above>}"
printf "  ${C_BOLD}Token label${C_RESET}  : %s\n" "$TOKEN_LABEL"

log_step "Objects in token"
"$PKCS11_TOOL" --module "$PKCS11_MODULE" \
  --token-label "$TOKEN_LABEL" --login --pin "$TOKEN_USER_PIN" \
  --list-objects 2>/dev/null | sed 's/^/  /'

log_step "Certificate (read back from the token)"
mkdir -p "$LOGS_DIR"
token_cert_der="$LOGS_DIR/token-cert.der"
if "$PKCS11_TOOL" --module "$PKCS11_MODULE" \
      --token-label "$TOKEN_LABEL" --login --pin "$TOKEN_USER_PIN" \
      --read-object --type cert --id "$OBJ_ID" \
      --output-file "$token_cert_der" >/dev/null 2>&1 && [ -s "$token_cert_der" ]; then
  subject="$("$OPENSSL_BIN" x509 -inform DER -in "$token_cert_der" -noout -subject 2>/dev/null)"
  serial="$( "$OPENSSL_BIN" x509 -inform DER -in "$token_cert_der" -noout -serial  2>/dev/null)"
  dates="$(  "$OPENSSL_BIN" x509 -inform DER -in "$token_cert_der" -noout -dates   2>/dev/null)"
  printf "  Object ID    : %s\n" "$OBJ_ID"
  printf "  %s\n" "$subject"
  printf "  %s\n" "$serial"
  printf "%s\n" "$dates" | sed 's/^/  /'
  log_ok "Certificate successfully read from the token."
else
  log_warn "Could not read the certificate object from the token (id=$OBJ_ID)."
fi

log_step "Private key (metadata only — key material stays on the token)"
"$PKCS11_TOOL" --module "$PKCS11_MODULE" \
  --token-label "$TOKEN_LABEL" --login --pin "$TOKEN_USER_PIN" \
  --list-objects --type privkey 2>/dev/null | sed 's/^/  /'

log_ok "Verification complete."
