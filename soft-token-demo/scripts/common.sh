#!/usr/bin/env bash
#
# common.sh — shared helpers for the soft-token-demo scripts.
#
# This file is sourced by BOTH:
#   * env.sh           (sourced into the user's interactive shell — may be zsh)
#   * the executable scripts (doctor/init/verify/test-sign/reset — run under bash)
#
# IMPORTANT: do NOT call `set -e`, define an ERR/EXIT trap, or `exit` here.
# env.sh is `source`d into the user's terminal; any of those would kill their
# shell. The executable scripts set `set -euo pipefail` and their own traps.
#
# TEST-ONLY: every path below is confined to this project directory. Nothing
# here touches the macOS keychain, the Security framework, or the system
# SoftHSM token store.

# Guard against double-sourcing (idempotent).
if [ -n "${_STD_COMMON_SOURCED:-}" ]; then
  return 0 2>/dev/null || true
fi
_STD_COMMON_SOURCED=1

# ---------------------------------------------------------------------------
# Locate this file's directory in a way that works under bash AND zsh, whether
# the file is sourced or executed. The zsh-only expansion is hidden inside an
# eval string so bash never has to parse it (and vice-versa).
# ---------------------------------------------------------------------------
if [ -n "${ZSH_VERSION:-}" ]; then
  eval '_COMMON_SRC="${(%):-%x}"'
else
  _COMMON_SRC="${BASH_SOURCE[0]:-$0}"
fi
_COMMON_DIR="$(cd "$(dirname "$_COMMON_SRC")" >/dev/null 2>&1 && pwd)"

# Project layout (all absolute, all inside the project).
PROJECT_ROOT="$(cd "$_COMMON_DIR/.." >/dev/null 2>&1 && pwd)"
CONFIG_DIR="$PROJECT_ROOT/config"
CERTS_DIR="$PROJECT_ROOT/certs"
TOKENS_DIR="$PROJECT_ROOT/tokens"
SCRIPTS_DIR="$PROJECT_ROOT/scripts"
LOGS_DIR="$PROJECT_ROOT/logs"
SOFTHSM_CONF_FILE="$CONFIG_DIR/softhsm2.conf"
export PROJECT_ROOT CONFIG_DIR CERTS_DIR TOKENS_DIR SCRIPTS_DIR LOGS_DIR SOFTHSM_CONF_FILE

# ---------------------------------------------------------------------------
# Colored logging (auto-disabled when stdout is not a TTY or NO_COLOR is set).
# ---------------------------------------------------------------------------
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_RESET='\033[0m'; C_RED='\033[0;31m'; C_GRN='\033[0;32m'
  C_YEL='\033[0;33m'; C_BLU='\033[0;34m'; C_CYN='\033[0;36m'; C_BOLD='\033[1m'
else
  C_RESET=''; C_RED=''; C_GRN=''; C_YEL=''; C_BLU=''; C_CYN=''; C_BOLD=''
fi

log_info()  { printf "${C_BLU}[INFO]${C_RESET} %s\n" "$*"; }
log_ok()    { printf "${C_GRN}[ OK ]${C_RESET} %s\n" "$*"; }
log_warn()  { printf "${C_YEL}[WARN]${C_RESET} %s\n" "$*"; }
log_error() { printf "${C_RED}[FAIL]${C_RESET} %s\n" "$*" >&2; }
log_step()  { printf "\n${C_BOLD}${C_CYN}==> %s${C_RESET}\n" "$*"; }
die()       { log_error "$*"; exit 1; }

# ---------------------------------------------------------------------------
# Tool discovery — NEVER hardcode /usr/local vs /opt/homebrew. Resolve via
# `brew --prefix <pkg>` (works for both Apple Silicon and Intel) and fall back
# to PATH. `brew --prefix` only computes a canonical path, so we still confirm
# each binary actually exists before trusting it.
# ---------------------------------------------------------------------------
ARCH="$(uname -m)"                     # arm64 (Apple Silicon) | x86_64 (Intel)
export ARCH

_brew_prefix() { brew --prefix "$1" 2>/dev/null || true; }

detect_tools() {
  local ossl_pfx softhsm_pfx opensc_pfx

  # OpenSSL — prefer the keg-only openssl@3, then plain openssl, then PATH.
  ossl_pfx="$(_brew_prefix openssl@3)"
  if [ ! -x "$ossl_pfx/bin/openssl" ]; then ossl_pfx="$(_brew_prefix openssl)"; fi
  OPENSSL_BIN="$ossl_pfx/bin/openssl"
  [ -x "$OPENSSL_BIN" ] || OPENSSL_BIN="$(command -v openssl 2>/dev/null || true)"

  softhsm_pfx="$(_brew_prefix softhsm)"
  opensc_pfx="$(_brew_prefix opensc)"

  SOFTHSM2_UTIL="$softhsm_pfx/bin/softhsm2-util"
  [ -x "$SOFTHSM2_UTIL" ] || SOFTHSM2_UTIL="$(command -v softhsm2-util 2>/dev/null || true)"

  PKCS11_TOOL="$opensc_pfx/bin/pkcs11-tool"
  [ -x "$PKCS11_TOOL" ] || PKCS11_TOOL="$(command -v pkcs11-tool 2>/dev/null || true)"

  # The PKCS#11 module — the value the app/CMC SDK must point at. Homebrew on
  # macOS builds it as libsofthsm2.so (a loadable module), not .dylib, so we
  # accept either name and prefer whichever actually exists.
  PKCS11_MODULE=""
  local cand
  for cand in \
    "$softhsm_pfx/lib/softhsm/libsofthsm2.so" \
    "$softhsm_pfx/lib/softhsm/libsofthsm2.dylib"; do
    if [ -f "$cand" ]; then PKCS11_MODULE="$cand"; break; fi
  done
  if [ -z "$PKCS11_MODULE" ] && [ -n "$softhsm_pfx" ]; then
    PKCS11_MODULE="$(find "$softhsm_pfx" \( -name 'libsofthsm2.so' -o -name 'libsofthsm2.dylib' \) 2>/dev/null | head -n1)"
  fi
  if [ -z "$PKCS11_MODULE" ]; then
    # Last resort: search the Homebrew Cellar directly.
    PKCS11_MODULE="$(find "$(brew --prefix 2>/dev/null)/Cellar/softhsm" \( -name 'libsofthsm2.so' -o -name 'libsofthsm2.dylib' \) 2>/dev/null | head -n1)"
  fi

  export OPENSSL_BIN SOFTHSM2_UTIL PKCS11_TOOL PKCS11_MODULE
}
detect_tools

# ---------------------------------------------------------------------------
# Token / certificate parameters. Each is overridable from the environment so
# the same scripts work against a real app's expected PIN/label.
# ---------------------------------------------------------------------------
TOKEN_LABEL="${TOKEN_LABEL:-CMC_TEST}"
TOKEN_USER_PIN="${TOKEN_USER_PIN:-12345678}"
TOKEN_SO_PIN="${TOKEN_SO_PIN:-123456}"
OBJ_ID="${OBJ_ID:-01}"                 # shared CKA_ID for key pair + certificate
CERT_SUBJECT="${CERT_SUBJECT:-/CN=CMC TEST/O=QA/OU=Automation}"
CERT_DAYS="${CERT_DAYS:-3650}"         # 10 years
export TOKEN_LABEL TOKEN_USER_PIN TOKEN_SO_PIN OBJ_ID CERT_SUBJECT CERT_DAYS

# SAFETY: force SOFTHSM2_CONF to OUR config so every softhsm2-util / pkcs11-tool
# invocation reads/writes ONLY the project token store — never the system one.
export SOFTHSM2_CONF="$SOFTHSM_CONF_FILE"

# ---------------------------------------------------------------------------
# SoftHSM config — tokendir is an absolute path inside the project.
# ---------------------------------------------------------------------------
write_softhsm_conf() {
  mkdir -p "$CONFIG_DIR" "$TOKENS_DIR"
  cat > "$SOFTHSM_CONF_FILE" <<EOF
# Auto-generated by soft-token-demo — TEST ONLY. Do not edit by hand.
# The token store is confined to this project directory; the system SoftHSM
# directory is never touched.
directories.tokendir = $TOKENS_DIR
objectstore.backend = file
log.level = INFO
slots.removable = false
slots.mechanisms = ALL
EOF
}

ensure_softhsm_conf() {
  if [ ! -f "$SOFTHSM_CONF_FILE" ]; then
    write_softhsm_conf
  fi
}

# ---------------------------------------------------------------------------
# Guards used by the executable scripts (fail fast with a fix-it message).
# ---------------------------------------------------------------------------
require_tools() {
  local missing=0
  if [ ! -x "${OPENSSL_BIN:-}" ];   then log_error "openssl not found.";        missing=1; fi
  if [ ! -x "${SOFTHSM2_UTIL:-}" ]; then log_error "softhsm2-util not found.";   missing=1; fi
  if [ ! -x "${PKCS11_TOOL:-}" ];   then log_error "pkcs11-tool not found.";     missing=1; fi
  if [ ! -f "${PKCS11_MODULE:-}" ]; then log_error "SoftHSM PKCS#11 module (libsofthsm2.so/.dylib) not found."; missing=1; fi
  if [ "$missing" -ne 0 ]; then
    log_error "Install the toolchain with:  brew install softhsm opensc openssl@3"
    log_error "Then re-run.  (Diagnose with: ./scripts/doctor.sh)"
    exit 1
  fi
}

# SAFETY guard: refuse to operate on any token dir that is not the project's.
assert_project_tokendir() {
  case "$TOKENS_DIR" in
    "$PROJECT_ROOT"/tokens) : ;;
    *) die "Refusing to touch unexpected token directory: $TOKENS_DIR" ;;
  esac
}

# ---------------------------------------------------------------------------
# Token helpers (all addressed by LABEL, never by slot number, so they survive
# SoftHSM reassigning slot ids).
# ---------------------------------------------------------------------------
token_exists() {
  ensure_softhsm_conf
  "$SOFTHSM2_UTIL" --show-slots 2>/dev/null \
    | grep -Eq "Label:[[:space:]]*${TOKEN_LABEL}([[:space:]]|$)"
}

token_slot_id() {
  # Print the numeric slot id that currently holds our token (best-effort).
  "$PKCS11_TOOL" --module "$PKCS11_MODULE" --list-slots 2>/dev/null \
    | awk -v lbl="$TOKEN_LABEL" '
        /^Slot [0-9]/      { slot=$2; sub(/.*\(0x/,"",slot); sub(/\).*/,"",slot) }
        $0 ~ ("token label[ ]*: " lbl) { print prev_id; found=1 }
        /^Slot [0-9]/      { prev_id=$2 }
      ' 2>/dev/null | head -n1
}

init_token() {
  assert_project_tokendir
  ensure_softhsm_conf
  log_info "Initializing token  label='$TOKEN_LABEL'  store='$TOKENS_DIR'"
  "$SOFTHSM2_UTIL" --init-token --free \
    --label "$TOKEN_LABEL" \
    --so-pin "$TOKEN_SO_PIN" \
    --pin "$TOKEN_USER_PIN"
}

# Generate RSA-2048 self-signed cert + the DER artifacts needed for import.
generate_certificate() {
  mkdir -p "$CERTS_DIR"
  log_info "Generating RSA-2048 self-signed certificate (${CERT_DAYS} days)"
  "$OPENSSL_BIN" req -x509 -newkey rsa:2048 -nodes -sha256 \
    -days "$CERT_DAYS" \
    -keyout "$CERTS_DIR/private.pem" \
    -out    "$CERTS_DIR/certificate.pem" \
    -subj   "$CERT_SUBJECT" >/dev/null 2>&1
  "$OPENSSL_BIN" rsa -in "$CERTS_DIR/private.pem" -pubout \
    -out "$CERTS_DIR/public.pem" >/dev/null 2>&1

  # softhsm2-util --import needs the key in PKCS#8 format. This SoftHSM 2.7.0
  # build reads PKCS#8 *PEM* (it rejects PKCS#8 DER with "Could not read the
  # PKCS#8 file"), so we emit unencrypted PKCS#8 PEM for the import step.
  log_info "Converting private key -> PKCS#8 PEM for import"
  "$OPENSSL_BIN" pkcs8 -topk8 -nocrypt -inform PEM -outform PEM \
    -in  "$CERTS_DIR/private.pem" \
    -out "$CERTS_DIR/private.p8.pem"
  # Certificate as DER for pkcs11-tool --write-object.
  "$OPENSSL_BIN" x509 -inform PEM -outform DER \
    -in  "$CERTS_DIR/certificate.pem" \
    -out "$CERTS_DIR/certificate.der"
}

# Import the key pair (via softhsm2-util) and the certificate (via pkcs11-tool,
# because softhsm2-util --import only handles key pairs, not certificates).
import_key_and_cert() {
  log_info "Importing private key (PKCS#8 PEM) into token '$TOKEN_LABEL'"
  "$SOFTHSM2_UTIL" --import "$CERTS_DIR/private.p8.pem" \
    --token "$TOKEN_LABEL" \
    --label "$TOKEN_LABEL" \
    --id    "$OBJ_ID" \
    --pin   "$TOKEN_USER_PIN"

  log_info "Importing certificate (DER) into token '$TOKEN_LABEL'"
  "$PKCS11_TOOL" --module "$PKCS11_MODULE" \
    --token-label "$TOKEN_LABEL" \
    --login --pin "$TOKEN_USER_PIN" \
    --write-object "$CERTS_DIR/certificate.der" \
    --type cert \
    --id "$OBJ_ID" \
    --label "$TOKEN_LABEL" >/dev/null
}

verify_objects_present() {
  local objs
  objs="$("$PKCS11_TOOL" --module "$PKCS11_MODULE" \
            --token-label "$TOKEN_LABEL" \
            --login --pin "$TOKEN_USER_PIN" \
            --list-objects 2>/dev/null)"
  printf '%s\n' "$objs" | grep -q "Private Key Object" \
    || { log_error "Private key not found in token after import."; return 1; }
  printf '%s\n' "$objs" | grep -q "Certificate Object" \
    || { log_error "Certificate not found in token after import."; return 1; }
  log_ok "Token contains the private key and certificate."
}

# Delete our token — confined to the project store. Safe to call when absent.
delete_token() {
  assert_project_tokendir
  ensure_softhsm_conf
  if token_exists; then
    log_info "Deleting token '$TOKEN_LABEL' from project store"
    "$SOFTHSM2_UTIL" --delete-token --token "$TOKEN_LABEL" >/dev/null 2>&1 || true
  fi
}

# Hard-clean the project token store (used by reset). Guarded so it can only
# ever remove subdirectories of THIS project's tokens/ directory.
clean_token_store() {
  assert_project_tokendir
  if [ -d "$TOKENS_DIR" ]; then
    find "$TOKENS_DIR" -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null || true
  fi
  mkdir -p "$TOKENS_DIR"
}
