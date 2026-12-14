#!/usr/bin/env bash
# (c) JFrog Ltd. (2026)
# Validate the certificate installation done by install_certs_rhel.sh.
# For each checked user: the shell rc file (~/.bashrc or ~/.zshrc) exports the cert env vars together with
# their companion vars, and every PEM those vars point at exists, is valid and contains a cert whose subject
# matches --expected-subject.
#
# Run:
#   bash validate_certs_rhel.sh --expected-subject "O=Example"
#   sudo bash validate_certs_rhel.sh --all-users --expected-subject "O=Example"
#
# Exit 0 = all checks passed.

set -euo pipefail

ALL_USERS=0
EXPECTED_SUBJECT=""
MIN_USER_UID=1000
MAX_USER_UID=65533

usage() {
    cat <<EOF
Usage:
  $0 --expected-subject <substring> [--all-users]

Options:
  --expected-subject <substring>   Required. Case-insensitive substring of a certificate subject, e.g. "O=Example".
                                   At least one cert in every referenced PEM/bundle must match.
  --all-users                      Validate every user the installer configures (UID ${MIN_USER_UID}-${MAX_USER_UID}
                                   with a home directory and a login shell). Requires root.
  -h, --help                       Show this help

Checks per user, across ~/.bashrc and ~/.zshrc:
  - at least one certificate env var is exported
  - NODE_EXTRA_CA_CERTS comes with NODE_USE_SYSTEM_CA=1
  - REQUESTS_CA_BUNDLE / SSL_CERT_FILE come together with UV_NATIVE_TLS=true and UV_SYSTEM_CERTS=true
  - HF_HUB_DISABLE_XET comes with HF_HUB_ETAG_TIMEOUT and HF_HUB_DOWNLOAD_TIMEOUT
  - every NODE_EXTRA_CA_CERTS / REQUESTS_CA_BUNDLE / SSL_CERT_FILE / CONDA_SSL_VERIFY / MAMBA_SSL_VERIFY path is a valid PEM with a matching subject
    (the value 'truststore' fails: it breaks conda < 23.11)
EOF
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --all-users)
                ALL_USERS=1
                shift
                ;;
            --expected-subject)
                EXPECTED_SUBJECT="${2:?Error: --expected-subject requires a value}"
                shift 2
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                echo "Unknown option: $1" >&2
                usage >&2
                exit 1
                ;;
        esac
    done

    if [[ -z "$EXPECTED_SUBJECT" ]]; then
        echo "Error: --expected-subject is required." >&2
        usage >&2
        exit 1
    fi
}

FAIL=0

fail() {
    echo "  FAIL: $1"
    FAIL=$((FAIL + 1))
}

# OpenSSL 3 prints "O = Example", OpenSSL 1.x and LibreSSL print "/O=Example". Compare with the spaces around "=" removed.
normalize() {
    sed -E 's/[[:space:]]*=[[:space:]]*/=/g'
}

# Check that path exists and openssl accepts it as PEM (single cert or bundle) with a matching subject.
validate_pem() {
    local path="$1"
    if [[ "$path" == "truststore" ]]; then
        fail "value 'truststore' is not supported (breaks conda < 23.11); use the full-store PEM path"
        return 0
    fi
    if [[ ! -f "$path" ]]; then
        fail "file does not exist: $path"
        return 0
    fi
    # crl2pkcs7 + pkcs7 -print_certs dumps every cert subject in one openssl pipeline, which is much faster than
    # walking a full system bundle (~140 certs) with one openssl process per cert.
    local subjects
    subjects=$(openssl crl2pkcs7 -nocrl -certfile "$path" 2>/dev/null | openssl pkcs7 -print_certs -noout 2>/dev/null || true)
    if [[ -z "$subjects" ]]; then
        fail "not a valid PEM certificate (or bundle): $path"
        return 0
    fi
    # Capture first: grep -q closing the pipe early would trip pipefail and report a false mismatch.
    local normalized needle
    normalized=$(printf '%s\n' "$subjects" | grep -i '^subject=' | normalize || true)
    needle=$(printf '%s' "$EXPECTED_SUBJECT" | normalize)
    if ! grep -qiF -- "$needle" <<< "$normalized"; then
        fail "no cert in $path has subject matching: $EXPECTED_SUBJECT"
        return 0
    fi
    echo "  OK: valid PEM at $path"
}

# Read the first "export VAR=..." from a file; strip quotes and expand a leading ~.
get_export_value() {
    local f="$1" var="$2" home="$3"
    local line value
    line=$(grep -m1 -E "^export ${var}=" "$f" 2>/dev/null) || true
    [[ -z "$line" ]] && return 0
    value=$(printf '%s' "$line" | sed -E "s/^export ${var}=//" | sed -E 's/^["'\'']//;s/["'\'']$//')
    if [[ "$value" == "~"* ]]; then
        value="${home}${value#\~}"
    fi
    printf '%s' "$value"
}

require_export() {
    local rc="$1" home="$2" var="$3" expected="$4" because="$5"
    local actual
    actual=$(get_export_value "$rc" "$var" "$home")
    if [[ -z "$actual" ]]; then
        fail "$rc: $var is missing (expected with $because)"
    elif [[ -n "$expected" && "$actual" != "$expected" ]]; then
        fail "$rc: $var is '$actual', expected '$expected'"
    fi
}

# Pipe-delimited list of PEM paths already validated for the current user.
DEDUPE="|"

validate_path_deduped() {
    local path="$1"
    [[ -z "$path" ]] && return 0
    [[ "$DEDUPE" == *"|${path}|"* ]] && return 0
    DEDUPE="${DEDUPE}${path}|"
    validate_pem "$path"
}

# Validates one rc file. Prints nothing and returns 1 when the file exports no certificate env var.
validate_rc_file() {
    local rc="$1" home="$2"
    local node req ssl hf conda mamba
    node=$(get_export_value "$rc" "NODE_EXTRA_CA_CERTS" "$home")
    req=$(get_export_value "$rc" "REQUESTS_CA_BUNDLE" "$home")
    ssl=$(get_export_value "$rc" "SSL_CERT_FILE" "$home")
    hf=$(get_export_value "$rc" "HF_HUB_DISABLE_XET" "$home")
    conda=$(get_export_value "$rc" "CONDA_SSL_VERIFY" "$home")
    mamba=$(get_export_value "$rc" "MAMBA_SSL_VERIFY" "$home")

    if [[ -z "$node" && -z "$req" && -z "$ssl" && -z "$hf" && -z "$conda" && -z "$mamba" ]]; then
        return 1
    fi

    echo "  Checking $rc ..."
    if [[ -n "$node" ]]; then
        require_export "$rc" "$home" "NODE_USE_SYSTEM_CA" "1" "NODE_EXTRA_CA_CERTS"
        validate_path_deduped "$node"
    fi
    # SSL_CERT_FILE alone is a valid conda/pixi setup (--package conda); the Python TLS vars come as a set.
    if [[ -n "$req" || ( -n "$ssl" && -z "$conda" && -z "$mamba" ) ]]; then
        require_export "$rc" "$home" "REQUESTS_CA_BUNDLE" "" "SSL_CERT_FILE"
        require_export "$rc" "$home" "SSL_CERT_FILE" "" "REQUESTS_CA_BUNDLE"
        require_export "$rc" "$home" "UV_NATIVE_TLS" "true" "the Python TLS vars"
        require_export "$rc" "$home" "UV_SYSTEM_CERTS" "true" "the Python TLS vars"
        validate_path_deduped "$req"
        validate_path_deduped "$ssl"
    fi
    if [[ -n "$conda" || -n "$mamba" ]]; then
        validate_path_deduped "$ssl"
        validate_path_deduped "$conda"
        validate_path_deduped "$mamba"
    fi
    if [[ -n "$hf" ]]; then
        require_export "$rc" "$home" "HF_HUB_ETAG_TIMEOUT" "" "HF_HUB_DISABLE_XET"
        require_export "$rc" "$home" "HF_HUB_DOWNLOAD_TIMEOUT" "" "HF_HUB_DISABLE_XET"
    fi
    return 0
}

validate_user() {
    local label="$1" home="$2"
    local rc found=0
    DEDUPE="|"
    echo "  Checking $label ..."
    for rc in "$home/.bashrc" "$home/.zshrc"; do
        [[ -f "$rc" ]] || continue
        if validate_rc_file "$rc" "$home"; then
            found=1
        fi
    done
    if [[ "$found" -eq 0 ]]; then
        fail "$label: no certificate env vars exported in $home/.bashrc or $home/.zshrc (run the install script)"
    fi
}

# Prints "name:home" for every account the installer configures.
list_target_users() {
    local name uid home shell
    while IFS=: read -r name _ uid _ _ home shell; do
        [[ "$uid" =~ ^[0-9]+$ ]] || continue
        (( uid >= MIN_USER_UID && uid <= MAX_USER_UID )) || continue
        [[ -d "$home" ]] || continue
        case "$shell" in
            */nologin|*/false) continue ;;
        esac
        printf '%s:%s\n' "$name" "$home"
    done < <(getent passwd)
}

check_os_hint() {
    if [[ -r /etc/os-release ]]; then
        # shellcheck disable=SC1091
        . /etc/os-release
        case " ${ID:-} ${ID_LIKE:-} " in
            *" rhel "*|*" fedora "*|*" centos "*|*" rocky "*|*" almalinux "*|*" ol "*|*" amzn "*) ;;
            *) echo "Warning: not a RHEL-family distribution (ID=${ID:-unknown}). Paths may differ." >&2 ;;
        esac
    fi
}

main() {
    parse_args "$@"

    if ! command -v openssl >/dev/null 2>&1; then
        echo "Error: openssl is required but not found." >&2
        exit 1
    fi
    check_os_hint

    echo "Expected subject (case-insensitive substring): $EXPECTED_SUBJECT"
    echo

    if [[ "$ALL_USERS" -eq 1 ]]; then
        if [[ "$(id -u)" -ne 0 ]]; then
            echo "Error: --all-users requires root. Use: sudo $0 --all-users --expected-subject ..." >&2
            exit 1
        fi
        echo "Validating all users' config and cert paths..."
        local entry name home users=0
        while IFS= read -r entry; do
            IFS=: read -r name home <<< "$entry"
            validate_user "user $name" "$home"
            users=$((users + 1))
        done < <(list_target_users)
        if [[ "$users" -eq 0 ]]; then
            fail "no users found (UID ${MIN_USER_UID}-${MAX_USER_UID} with a home directory and a login shell)"
        fi
    else
        echo "Validating current user config (~/.bashrc, ~/.zshrc) and cert path(s)..."
        [[ -z "${HOME:-}" ]] && HOME=$(eval echo "~")
        validate_user "current user" "$HOME"
    fi

    echo "---------------------------------------------------"
    if [[ "$FAIL" -eq 0 ]]; then
        echo "Result: All checks passed."
        exit 0
    else
        echo "Result: $FAIL check(s) failed."
        exit 1
    fi
}

main "$@"
