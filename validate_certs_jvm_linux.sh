#!/usr/bin/env bash
# (c) JFrog Ltd. (2026)
# Validate JVM truststore installation done by install_certs_jvm_linux.sh.
#
# Asserts:
#   1. JKS truststore exists at /etc/ssl/package-route-jvm/truststore.jks
#   2. JKS contains a cert whose subject matches --expected-subject
#   3. /etc/environment contains JAVA_TOOL_OPTIONS pointing at the JKS
#   4. Current user's shell rc files reference the same value (WARN if missing)
#   5. Current process inherited JAVA_TOOL_OPTIONS (HINT if missing)

set -euo pipefail

JKS_DIR="/etc/ssl/package-route-jvm"
JKS_PATH="${JKS_DIR}/truststore.jks"
JKS_PASSWORD="changeit"
ENVIRONMENT_FILE="/etc/environment"

ALL_USERS=0
EXPECTED_SUBJECT=""

# Accept either a bare subject substring or the full "subject=..." / "Subject = ..." line printed
# by openssl: strip any leading "subject =" and normalize whitespace around "=" so both the
# pattern and the cert subjects compare the same way. Matching is a case-insensitive literal
# substring (grep -F), not a regex.
# Also canonicalize LibreSSL's "/C=US/O=X" form to the OpenSSL 3 "C=US, O=X" form (", " -> ",").
collapse_eq() {
    sed -E 's/[[:space:]]*=[[:space:]]*/=/g; s#/([A-Za-z][A-Za-z0-9.]*=)#,\1#g; s/,[[:space:]]+/,/g; s/^(subject=)?,/\1/'
}
normalize_expected_subject() {
    EXPECTED_SUBJECT="$(printf '%s' "$EXPECTED_SUBJECT" \
        | sed -E 's/^[[:space:]]*[Ss][Uu][Bb][Jj][Ee][Cc][Tt][[:space:]]*=[[:space:]]*//; s/[[:space:]]+$//' \
        | collapse_eq)"
}
subject_matches() {
    local hay
    hay="$(collapse_eq <<<"$1")"
    grep -qiF -- "$EXPECTED_SUBJECT" <<<"$hay"
}

usage() {
    cat <<EOF
Usage:
  $0 --expected-subject <substring> [--all-users]

Options:
  --expected-subject <substring>   Required. Case-insensitive substring match against the cert subject.
  --all-users                      Validate /home/* users' rc files (requires root).
  -h, --help                       Show this help.

Exits 0 if all checks pass, 1 if any check fails.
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

    normalize_expected_subject
    if [[ -z "$EXPECTED_SUBJECT" ]]; then
        echo "Error: --expected-subject is required." >&2
        usage >&2
        exit 1
    fi

    if [[ "$ALL_USERS" -eq 1 && "$(id -u)" -ne 0 ]]; then
        echo "Error: --all-users requires root. Use: sudo $0 --all-users --expected-subject ..." >&2
        exit 1
    fi
}

FAIL=0
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
ok()   { echo "  OK:   $1"; }
warn() { echo "  WARN: $1"; }
skip() { echo "  SKIP: $1"; }

validate_keystore_contains_subject() {
    local keystore="$1" storepass="$2" label="$3"
    if [[ ! -f "$keystore" ]]; then
        fail "$label keystore does not exist: $keystore"
        return 1
    fi
    if ! command -v keytool >/dev/null 2>&1; then
        fail "$label keystore present but keytool is not on PATH; cannot verify subject. Install a JDK."
        return 1
    fi

    local keytool_output
    if ! keytool_output="$(keytool -list -v -keystore "$keystore" -storepass "$storepass" 2>&1)"; then
        fail "$label: keytool could not read the keystore. Output (first 3 lines):"
        printf '%s\n' "$keytool_output" | head -n3 | sed 's/^/        /'
        return 1
    fi

    local owners
    owners="$(printf '%s\n' "$keytool_output" | grep -E '^Owner:' || true)"
    if ! subject_matches "$owners"; then
        fail "$label has no cert with subject matching: $EXPECTED_SUBJECT"
        return 1
    fi

    if printf '%s\n' "$keytool_output" | grep -qE '^Entry type: PrivateKeyEntry'; then
        fail "$label contains a PrivateKeyEntry — this truststore must hold only trustedCertEntry records."
        return 1
    fi
    ok "$label contains cert with subject matching: $EXPECTED_SUBJECT"
    return 0
}

jto_points_at_path() {
    local jto_text="$1" jks_path="$2"
    case "$jto_text" in
        *"trustStore=\"${jks_path}\""*|*"trustStore=${jks_path} "*|*"trustStore=${jks_path}"*)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

validate_export_in_file() {
    local file="$1" label="$2"
    if [[ ! -f "$file" ]]; then
        skip "$label not present: $file"
        return 0
    fi
    if [[ ! -r "$file" ]]; then
        warn "$label not readable by current user; re-run as that user or with sudo --all-users."
        return 0
    fi
    local line
    line="$(grep -E '^export JAVA_TOOL_OPTIONS=' "$file" 2>/dev/null | head -1 || true)"
    if [[ -z "$line" ]]; then
        warn "$label has no JAVA_TOOL_OPTIONS export (current session may need re-login or 'source $file')"
        return 0
    fi
    line="${line#export JAVA_TOOL_OPTIONS=}"
    if [[ "$line" == \"*\" ]]; then
        line="${line:1:${#line}-2}"
    fi
    line="${line//\\\"/\"}"
    line="${line//\\\\/\\}"
    if jto_points_at_path "$line" "$JKS_PATH"; then
        ok "$label contains JAVA_TOOL_OPTIONS pointing at $JKS_PATH"
        return 0
    fi
    fail "$label has JAVA_TOOL_OPTIONS but it does not point at $JKS_PATH"
    return 1
}

validate_environment_file() {
    if [[ ! -f "$ENVIRONMENT_FILE" ]]; then
        fail "$ENVIRONMENT_FILE does not exist"
        return 1
    fi
    local line
    line="$(grep -E '^JAVA_TOOL_OPTIONS=' "$ENVIRONMENT_FILE" 2>/dev/null | head -1 || true)"
    if [[ -z "$line" ]]; then
        fail "$ENVIRONMENT_FILE has no JAVA_TOOL_OPTIONS pointing at $JKS_PATH"
        return 1
    fi
    line="${line#JAVA_TOOL_OPTIONS=}"
    if [[ "$line" == \"*\" ]]; then
        line="${line:1:${#line}-2}"
    fi
    line="${line//\\\"/\"}"
    line="${line//\\\\/\\}"
    if jto_points_at_path "$line" "$JKS_PATH"; then
        ok "$ENVIRONMENT_FILE contains JAVA_TOOL_OPTIONS pointing at $JKS_PATH"
        return 0
    fi
    fail "$ENVIRONMENT_FILE has no JAVA_TOOL_OPTIONS pointing at $JKS_PATH"
    return 1
}

validate_shell_rc_files() {
    if [[ "$ALL_USERS" -eq 1 ]]; then
        local homedir user
        for homedir in /home/*; do
            [[ -d "$homedir" ]] || continue
            user="$(basename "$homedir")"
            echo "  Checking user $user ..."
            validate_export_in_file "$homedir/.bashrc" "$user .bashrc" || true
            validate_export_in_file "$homedir/.zshrc" "$user .zshrc" || true
        done
    else
        echo "  Checking current user ..."
        [[ -z "${HOME:-}" ]] && HOME=$(eval echo "~")
        validate_export_in_file "$HOME/.bashrc" "current user .bashrc" || true
        validate_export_in_file "$HOME/.zshrc" "current user .zshrc" || true
    fi
}

main() {
    parse_args "$@"

    echo "Expected subject (case-insensitive substring): $EXPECTED_SUBJECT"
    echo

    validate_keystore_contains_subject "$JKS_PATH" "$JKS_PASSWORD" "Truststore $JKS_PATH" || true
    validate_environment_file || true
    validate_shell_rc_files

    if [[ -z "${JAVA_TOOL_OPTIONS:-}" ]]; then
        echo "  HINT: JAVA_TOOL_OPTIONS is NOT set in this shell. Open a new"
        echo "        login shell, or 'source $ENVIRONMENT_FILE', then re-run"
        echo "        the build. The next 'mvn'/'gradle' won't see the trust"
        echo "        store until then."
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
