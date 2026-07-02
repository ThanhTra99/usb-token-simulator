# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Current state

`REQUIREMENT.md` (Vietnamese spec) has been implemented under `soft-token-demo/`. The scripts, `common.sh` library, and `README.md` all exist. `REQUIREMENT.md` remains the source of truth for intent; the notes below summarize the build.

The scripts share one library, **`scripts/common.sh`** — colored logging, arch/`brew --prefix` tool discovery, the `softhsm2.conf` generator, and all token/cert helper functions (`init_token`, `generate_certificate`, `import_key_and_cert`, `delete_token`, `clean_token_store`, guards). Edit behavior there, not in each script. `common.sh` must stay safe to `source` from zsh (it's pulled in by `env.sh` into the user's shell): no `set -e`, no `exit`, no traps — and the self-location uses an `eval`-hidden zsh branch so bash never parses zsh syntax. The 5 executable scripts (`doctor`/`init-token`/`verify-token`/`test-sign`/`reset-token`) run under bash, each with `set -euo pipefail` + an EXIT trap; `init-token` and `reset-token` roll back partial token state on failure.

Key implementation choices that diverge from a literal reading of the spec (all driven by what the installed toolchain actually accepts — verified end-to-end on SoftHSM 2.7.0 / OpenSC 0.27.1 / Apple Silicon):

- **PKCS#11 module is `libsofthsm2.so`, not `.dylib`** — Homebrew builds it as a `.so` loadable module on macOS. `detect_tools()` accepts either name.
- **The private key is imported as PKCS#8 *PEM*, not DER** — this SoftHSM build rejects PKCS#8 DER (`"Could not read the PKCS#8 file"`) but accepts PKCS#8 PEM. (The spec said DER; that assumption was version-specific.)
- **The certificate is imported with `pkcs11-tool --write-object --type cert` (DER), not `softhsm2-util --import`** — `softhsm2-util --import` only handles key pairs.
- **`test-sign.sh` uses mechanism `RSA-PKCS`** (raw PKCS#1 v1.5) and verifies with `openssl pkeyutl -verifyrecover` (recovered bytes == original). Raw RSA-PKCS is single-shot, so the test data is kept < 245 B for a 2048-bit key — a larger input forces pkcs11-tool into multi-part `C_SignUpdate`, which RSA-PKCS does not support (`CKR_OPERATION_NOT_INITIALIZED`).

Environment gotcha: `brew` on this machine is slow/flaky fetching from `ghcr.io`; a `brew install` that triggers a Homebrew portable-ruby auto-upgrade can fail. Workaround used: `HOMEBREW_RUBY_PATH=/opt/homebrew/Library/Homebrew/vendor/portable-ruby/current/bin/ruby` (pin the already-vendored Ruby). Also avoid `brew list --versions` in scripts — it can hang for minutes.

## What this project is

A local **SoftHSM2** environment on macOS that simulates a **USB Token** via **PKCS#11**, used to test the electronic-contract-signing UI of an app that integrates with CMC's SDK. The app should be able to: detect the token, login with PIN, read the certificate, and sign test data.

**TEST-ONLY.** This is never for production or legally-valid signing. The generated certificate must never be used to sign real contracts or be sent to CMC's production systems. Every user-facing doc (README) must carry this warning, and the README's "Hướng dẫn test từ A-Z" walkthrough section must be written in Vietnamese for a non-PKI reader.

## Hard safety constraints (do not violate)

- **Confine everything to the `soft-token-demo/` project directory.** All token data, config, certs, and logs live inside the project.
- **Never touch the macOS system keychain or Security framework.**
- **Never write to or delete the system SoftHSM directory** (`/usr/local/var/lib/softhsm`, `/opt/homebrew/var/lib/softhsm`, or equivalent) — this includes `reset-token.sh`, which must only delete/recreate tokens under the project's `tokens/`.
- **No hardcoded paths.** Detect Apple Silicon vs Intel via `uname -m` and resolve tool locations with `brew --prefix <package>` (Homebrew lives at `/opt/homebrew` on Apple Silicon, `/usr/local` on Intel).
- Auto-install missing Homebrew packages and self-correct on version-related errors rather than stopping to ask.

## Planned structure

```
soft-token-demo/
    config/    softhsm2.conf (token dir = project tokens/, absolute path)
    certs/     private.pem, public.pem, certificate.pem
    tokens/    SoftHSM token storage (SOFTHSM2_CONF points here)
    scripts/   env.sh, doctor.sh, init-token.sh, verify-token.sh, test-sign.sh, reset-token.sh
    docs/
    logs/
    README.md
```

## Workflow / commands (the deliverable)

```bash
source scripts/env.sh          # sets SOFTHSM2_CONF -> config/softhsm2.conf; source before any other script
./scripts/doctor.sh            # diagnostics: brew/openssl/softhsm/opensc, full path+version of libsofthsm2.dylib, env, token/cert
./scripts/init-token.sh        # init token; if it already exists, prompt "Reset? (Y/N)"
./scripts/verify-token.sh      # show slot/label/object id, cert subject/serial, private-key metadata (never export the key)
./scripts/test-sign.sh         # create test.txt, sign with pkcs11-tool, verify with public key, print PASS/FAIL
./scripts/reset-token.sh       # wipe + recreate token, cert, and re-import — project tokens/ only
```

## Key config values

| Item | Value | Override |
|------|-------|----------|
| Token label | `CMC_TEST` | — |
| User PIN | `12345678` | env `TOKEN_USER_PIN` |
| SO PIN | `123456` | env `TOKEN_SO_PIN` |
| Certificate | RSA 2048, self-signed, 10 years, Subject `CN=CMC TEST, O=QA, OU=Automation` | — |
| PKCS#11 module | full path to `libsofthsm2.dylib` (resolved via `brew --prefix softhsm`) | — |

## Dependencies (Homebrew)

`softhsm`, `opensc` (provides `pkcs11-tool`), `openssl`, and `libp11` (only if an OpenSSL engine is needed).

## Implementation conventions

- Prefer **`pkcs11-tool` directly** over the OpenSSL `engine_pkcs11` path — it avoids fragile engine configuration on modern macOS. Sign with `pkcs11-tool --sign --mechanism RSA-PKCS`.
- **`softhsm2-util --import` does not accept PEM.** Convert the private key to **PKCS#8 DER** first (`openssl pkcs8 -topk8 -outform DER`); import the certificate as DER too.
- Scripts: shebang `#!/usr/bin/env bash` (do not rely on the user's zsh), `set -e`, a `trap` to clean up / roll back on mid-run failure, readable comments, colored logging, and explicit error checks. On any error, state the cause and the fix.
