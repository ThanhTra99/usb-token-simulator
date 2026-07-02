#!/usr/bin/env bash
#
# doctor.sh — diagnose the soft-token-demo environment. Read-only: it never
# changes the token, it only reports what is and isn't ready, with a fix hint
# for every problem it finds.

set -euo pipefail

# Capture whether the USER had already exported SOFTHSM2_CONF (i.e. sourced
# env.sh) BEFORE common.sh forces it to our project config.
_INHERITED_SOFTHSM2_CONF="${SOFTHSM2_CONF:-}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
# shellcheck source=/dev/null
. "$SCRIPT_DIR/common.sh"

trap 'rc=$?; [ "$rc" -ne 0 ] && log_error "doctor.sh aborted (exit $rc)"; exit $rc' EXIT

FAILS=0
WARNS=0
check_fail() { log_error "$1"; [ -n "${2:-}" ] && printf "         ${C_YEL}fix:${C_RESET} %s\n" "$2"; FAILS=$((FAILS+1)); }
check_warn() { log_warn  "$1"; [ -n "${2:-}" ] && printf "         ${C_YEL}fix:${C_RESET} %s\n" "$2"; WARNS=$((WARNS+1)); }

log_step "1. Toolchain (Homebrew · OpenSSL · SoftHSM · OpenSC)"
printf "  Architecture : %s  (%s)\n" "$ARCH" "$([ "$ARCH" = arm64 ] && echo 'Apple Silicon' || echo 'Intel')"

if command -v brew >/dev/null 2>&1; then
  log_ok "Homebrew     : $(command -v brew)  ($(brew --prefix))"
else
  check_fail "Homebrew not found." "Install from https://brew.sh"
fi

if [ -x "${OPENSSL_BIN:-}" ]; then
  log_ok "OpenSSL      : $OPENSSL_BIN  ($("$OPENSSL_BIN" version 2>/dev/null))"
else
  check_fail "OpenSSL not found." "brew install openssl@3"
fi

if [ -x "${SOFTHSM2_UTIL:-}" ]; then
  log_ok "SoftHSM      : $SOFTHSM2_UTIL  ($("$SOFTHSM2_UTIL" --version 2>/dev/null))"
else
  check_fail "softhsm2-util not found." "brew install softhsm"
fi

if [ -x "${PKCS11_TOOL:-}" ]; then
  # pkcs11-tool has no --version flag (it returns 2 + usage); read the version
  # from its default module path. The `|| true` keeps `set -e`/pipefail happy.
  opensc_ver="$("$PKCS11_TOOL" --help 2>&1 | grep -oE 'opensc/[0-9][0-9.]*' | head -n1 || true)"
  log_ok "OpenSC       : $PKCS11_TOOL  (${opensc_ver:-opensc})"
else
  check_fail "pkcs11-tool not found." "brew install opensc"
fi

log_step "2. PKCS#11 module (libsofthsm2.so / .dylib)"
if [ -f "${PKCS11_MODULE:-}" ]; then
  log_ok "Full path    : $PKCS11_MODULE"
  printf "  SHA-256      : %s\n" "$(shasum -a 256 "$PKCS11_MODULE" 2>/dev/null | awk '{print $1}')"
  printf "  Version      : %s\n" "$("$SOFTHSM2_UTIL" --version 2>/dev/null || echo 'unknown')"
  printf "  ${C_BOLD}This is the module path to configure in the app / CMC SDK.${C_RESET}\n"
else
  check_fail "SoftHSM PKCS#11 module not found." "brew install softhsm  (then re-run doctor.sh)"
fi

log_step "3. Environment variables"
if [ -n "$_INHERITED_SOFTHSM2_CONF" ]; then
  log_ok "SOFTHSM2_CONF inherited from your shell: $_INHERITED_SOFTHSM2_CONF"
  if [ "$_INHERITED_SOFTHSM2_CONF" != "$SOFTHSM_CONF_FILE" ]; then
    check_warn "It does not point at this project's config." \
               "Run: source scripts/env.sh   (expected: $SOFTHSM_CONF_FILE)"
  fi
else
  check_warn "SOFTHSM2_CONF is not set in your shell (scripts still self-set it)." \
             "For manual softhsm2-util/pkcs11-tool commands, run: source scripts/env.sh"
fi

log_step "4. Project files (config · token store · token · certificate)"
if [ -d "$TOKENS_DIR" ]; then log_ok "Token dir    : $TOKENS_DIR"; else
  check_warn "Token directory missing." "It is created automatically by init-token.sh / env.sh"; fi

if [ -f "$SOFTHSM_CONF_FILE" ]; then
  log_ok "Config file  : $SOFTHSM_CONF_FILE"
  tokendir_in_conf="$(awk -F= '/tokendir/{gsub(/ /,"",$2);print $2}' "$SOFTHSM_CONF_FILE" 2>/dev/null)"
  if [ "$tokendir_in_conf" = "$TOKENS_DIR" ]; then
    log_ok "  tokendir -> $tokendir_in_conf"
  else
    check_warn "Config tokendir ($tokendir_in_conf) != project tokens dir." "Re-run: source scripts/env.sh"
  fi
else
  check_warn "softhsm2.conf not generated yet." "Run: source scripts/env.sh  (or ./scripts/init-token.sh)"
fi

if [ -x "${SOFTHSM2_UTIL:-}" ] && [ -f "$SOFTHSM_CONF_FILE" ]; then
  if token_exists; then
    log_ok "Token        : '$TOKEN_LABEL' is initialized"
    if [ -f "${PKCS11_MODULE:-}" ]; then
      if "$PKCS11_TOOL" --module "$PKCS11_MODULE" --token-label "$TOKEN_LABEL" \
            --login --pin "$TOKEN_USER_PIN" --list-objects 2>/dev/null | grep -q "Certificate Object"; then
        log_ok "Certificate  : present inside the token"
      else
        check_warn "Token has no certificate object yet." "Run: ./scripts/init-token.sh  (or reset-token.sh)"
      fi
    fi
  else
    check_warn "Token '$TOKEN_LABEL' not initialized yet." "Run: ./scripts/init-token.sh"
  fi
fi

if [ -f "$CERTS_DIR/certificate.pem" ]; then
  log_ok "Cert file    : $CERTS_DIR/certificate.pem"
else
  check_warn "No certificate.pem on disk yet." "Run: ./scripts/init-token.sh"
fi

log_step "Summary"
if [ "$FAILS" -eq 0 ] && [ "$WARNS" -eq 0 ]; then
  log_ok "All checks passed — environment is fully ready."
elif [ "$FAILS" -eq 0 ]; then
  log_warn "$WARNS warning(s); no hard failures. Follow the fix hints above to finish setup."
else
  log_error "$FAILS failure(s), $WARNS warning(s). Resolve the failures above, then re-run doctor.sh."
  exit 1
fi
