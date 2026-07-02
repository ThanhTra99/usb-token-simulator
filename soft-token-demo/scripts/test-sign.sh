#!/usr/bin/env bash
#
# test-sign.sh — prove the token can sign:
#   1. create a small TEST file (clearly labelled as test data, not a contract)
#   2. sign it on the token with pkcs11-tool --mechanism RSA-PKCS
#   3. verify the signature with the public key (openssl)
#   4. print a clear PASS / FAIL
#
# RSA-PKCS (CKM_RSA_PKCS) is raw PKCS#1 v1.5 over the input bytes, so we verify
# by recovering the signed bytes with the public key and comparing them.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
# shellcheck source=/dev/null
. "$SCRIPT_DIR/common.sh"

trap 'rc=$?; [ "$rc" -ne 0 ] && log_error "test-sign.sh failed (exit $rc)"; exit $rc' EXIT

require_tools
ensure_softhsm_conf

if ! token_exists; then
  die "Token '$TOKEN_LABEL' is not initialized. Run ./scripts/init-token.sh first."
fi
[ -f "$CERTS_DIR/public.pem" ] || die "Missing $CERTS_DIR/public.pem. Run ./scripts/init-token.sh first."

mkdir -p "$LOGS_DIR"
TEST_FILE="$LOGS_DIR/test.txt"
SIG_FILE="$LOGS_DIR/test.sig"
REC_FILE="$LOGS_DIR/test.recovered.bin"

log_step "1. Create test data"
# Raw RSA-PKCS (CKM_RSA_PKCS) is single-shot and the input must fit in one
# block: for a 2048-bit key that is keysize/8 - 11 = 245 bytes. We keep the
# sample well under that (a longer file would force pkcs11-tool into multi-part
# C_SignUpdate, which RSA-PKCS does not support).
cat > "$TEST_FILE" <<EOF
TEST DATA - NOT A REAL CONTRACT.
soft-token-demo PKCS#11 RSA-PKCS sign test (label=$TOKEN_LABEL).
No legal value.
EOF
bytes="$(wc -c < "$TEST_FILE" | tr -d ' ')"
log_ok "Wrote $TEST_FILE ($bytes bytes)"
if [ "$bytes" -gt 245 ]; then
  die "Test data is $bytes bytes (> 245). Shorten it for raw RSA-PKCS signing."
fi

log_step "2. Sign on the token (mechanism RSA-PKCS)"
"$PKCS11_TOOL" --module "$PKCS11_MODULE" \
  --token-label "$TOKEN_LABEL" --login --pin "$TOKEN_USER_PIN" \
  --sign --mechanism RSA-PKCS --id "$OBJ_ID" \
  --input-file "$TEST_FILE" --output-file "$SIG_FILE" >/dev/null
log_ok "Signature written to $SIG_FILE ($(wc -c < "$SIG_FILE" | tr -d ' ') bytes)"

log_step "3. Verify with the public key"
if "$OPENSSL_BIN" pkeyutl -verifyrecover -pubin -inkey "$CERTS_DIR/public.pem" \
      -in "$SIG_FILE" -out "$REC_FILE" >/dev/null 2>&1 && cmp -s "$TEST_FILE" "$REC_FILE"; then
  printf "\n${C_BOLD}${C_GRN}  ====== PASS ======${C_RESET}\n"
  log_ok "Signature is valid: recovered data matches the original test file."
  exit 0
else
  printf "\n${C_BOLD}${C_RED}  ====== FAIL ======${C_RESET}\n"
  log_error "Signature verification failed (recovered data did not match)."
  exit 1
fi
