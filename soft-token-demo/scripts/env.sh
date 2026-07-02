#!/usr/bin/env bash
#
# env.sh — SOURCE this (don't execute it) before running the other scripts:
#
#     source scripts/env.sh
#
# It sets SOFTHSM2_CONF + the token defaults in your CURRENT shell and puts
# softhsm2-util / pkcs11-tool on your PATH so you can run them by hand too.
# Safe to source repeatedly and from either bash or zsh. It deliberately does
# NOT enable `set -e` or exit — that would terminate your interactive shell.

# Locate this file under bash or zsh (zsh-only syntax hidden behind eval so the
# other shell never parses it).
if [ -n "${ZSH_VERSION:-}" ]; then
  eval '_ENV_SRC="${(%):-%x}"'
else
  _ENV_SRC="${BASH_SOURCE[0]:-$0}"
fi
_ENV_DIR="$(cd "$(dirname "$_ENV_SRC")" >/dev/null 2>&1 && pwd)"

# shellcheck source=/dev/null
. "$_ENV_DIR/common.sh"

# Make sure the SoftHSM config exists and points at the project token store.
ensure_softhsm_conf

# Add the resolved tool directories to PATH (idempotent).
_env_add_path() {
  case ":$PATH:" in
    *":$1:"*) : ;;
    *) [ -d "$1" ] && PATH="$1:$PATH" ;;
  esac
}
[ -n "${SOFTHSM2_UTIL:-}" ] && _env_add_path "$(dirname "$SOFTHSM2_UTIL")"
[ -n "${PKCS11_TOOL:-}" ]   && _env_add_path "$(dirname "$PKCS11_TOOL")"
[ -n "${OPENSSL_BIN:-}" ]   && _env_add_path "$(dirname "$OPENSSL_BIN")"
export PATH

printf "${C_GRN}soft-token-demo environment ready${C_RESET}\n"
printf "  SOFTHSM2_CONF  = %s\n" "$SOFTHSM2_CONF"
printf "  PKCS#11 module = %s\n" "${PKCS11_MODULE:-<not found — run ./scripts/doctor.sh>}"
printf "  Token label    = %s\n" "$TOKEN_LABEL"
printf "  User PIN       = via \$TOKEN_USER_PIN (default %s)\n" "$TOKEN_USER_PIN"
printf "  Next: ${C_CYN}./scripts/doctor.sh${C_RESET}  then  ${C_CYN}./scripts/init-token.sh${C_RESET}\n"
