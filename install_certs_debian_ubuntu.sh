#!/usr/bin/env bash
# (c) JFrog Ltd. (2026)
# Export the Debian/Ubuntu system CA bundle (or use an existing PEM) and configure Node/npm and/or Python
# for redirect-proxy usage. Mirrors install_certs_macos.sh.
# Run: sudo bash install_certs_debian_ubuntu.sh [OPTIONS]
#
# Options:
#   --package npm|python|huggingface|conda|all
#     npm: Node only. python: Python TLS (uv, requests) only.
#     huggingface: same as python plus Hugging Face Hub env vars.
#     conda: Conda clients (conda, micromamba/mamba 2.x, pixi) TLS only.
#     all: npm + python + huggingface + conda (default).
#   --extract-path <path>      Path under each user's home for the PEM
#                              (writes ~/<path>/package-route.pem). The PEM is a copy of the
#                              system CA bundle (/etc/ssl/certs/ca-certificates.crt): the
#                              distribution's public roots AND any enterprise CAs installed with
#                              update-ca-certificates. Cannot be combined with --use-cert.
#   --use-cert <path>          Path to an already-existing PEM cert file. Sets env vars to point
#                              at this file; does not touch the system trust store. Cannot be
#                              combined with --extract-path.
#   -h, --help                 Show usage.
#
# Either --extract-path OR --use-cert must be provided (exactly one).
#
# What it writes:
#   Per-user PEM bundle at ~/<extract-path>/package-route.pem (copy of the system CA bundle).
#
#   Each user's shell rc file (~/.zshrc for zsh users, otherwise ~/.bashrc) gets these env vars,
#   pointing at the PEM file:
#     NODE_USE_SYSTEM_CA=1, NODE_EXTRA_CA_CERTS, UV_NATIVE_TLS=true, UV_SYSTEM_CERTS=true,
#     REQUESTS_CA_BUNDLE, SSL_CERT_FILE,
#     (for conda / all) CONDA_SSL_VERIFY, MAMBA_SSL_VERIFY, PIXI_TLS_ROOT_CERTS=system, and
#     SSL_CERT_FILE if not already set. NEVER CONDA_SSL_VERIFY=truststore.
#     (for huggingface / all) HF_HUB_DISABLE_XET, HF_HUB_ETAG_TIMEOUT, HF_HUB_DOWNLOAD_TIMEOUT
#
#   Best-effort Docker Hub credential cleanup for the target user.
#
# Notes:
#   - Debian/Ubuntu only. Must run as root.
#   - "Users" are accounts with UID 1000-65533, an existing home directory and a login shell.
#   - A /etc/profile.d/package-route-certs.sh written by an older version of this script is removed.
#   - After the run, users need a new shell (or source their rc file) to pick up the env vars.
#   - To verify: run validate_certs_debian_ubuntu.sh for the current user,
#     or sudo validate_certs_debian_ubuntu.sh --all-users.

set -euo pipefail

SYSTEM_CA_BUNDLE="/etc/ssl/certs/ca-certificates.crt"
BUNDLE_FILENAME="package-route.pem"
LEGACY_PROFILED_FILE="/etc/profile.d/package-route-certs.sh"
MIN_USER_UID=1000
MAX_USER_UID=65533

# Single temp dir for the whole script; removed on EXIT.
SCRIPT_TMP=$(mktemp -d)
trap '[[ -n "${SCRIPT_TMP:-}" ]] && rm -rf "$SCRIPT_TMP"' EXIT

PACKAGE="all"
EXTRACT_PATH=""
EXTRACT_REL=""
USE_CERT=""

DOCKER_HUB_KEYS=(
    "https://index.docker.io/v1/"
    "index.docker.io"
    "docker.io"
    "https://registry-1.docker.io/"
    "registry-1.docker.io"
)

usage() {
    cat <<EOF
Usage:
  sudo $0 [--package npm|python|huggingface|conda|all] (--extract-path <path> | --use-cert <path>)

Options:
  --package npm|python|huggingface|conda|all
                          npm: Node only. python: Python TLS (uv, requests).
                          huggingface: python + Hugging Face Hub.
                          conda: Conda clients (conda, micromamba/mamba 2.x, pixi).
                          all: npm + python + huggingface + conda (default: all)
  --extract-path <path>   Path under each user's home for the PEM (writes ~/<path>/${BUNDLE_FILENAME}
                          as a copy of the system CA bundle, ${SYSTEM_CA_BUNDLE})
  --use-cert <path>       Path to an existing PEM cert file (cannot be used with --extract-path)
  -h, --help              Show this help

Either --extract-path or --use-cert must be provided (exactly one).

Examples:
  sudo $0 --extract-path certs
  sudo $0 --package npm --extract-path /opt/certs
  sudo $0 --package python --use-cert /opt/certs/company-ca.pem
EOF
}

do_npm() { [[ "$PACKAGE" == "npm" || "$PACKAGE" == "all" ]]; }
do_python_tls() { [[ "$PACKAGE" == "python" || "$PACKAGE" == "huggingface" || "$PACKAGE" == "all" ]]; }
do_conda() { [[ "$PACKAGE" == "conda" || "$PACKAGE" == "all" ]]; }
do_huggingface() { [[ "$PACKAGE" == "huggingface" || "$PACKAGE" == "all" ]]; }

require_root() {
    if [[ "$(id -u)" -ne 0 ]]; then
        echo "Error: this script must be run as root. Use: sudo $0 [options]" >&2
        exit 1
    fi
}

# Paths end up inside double quotes in shell rc files, so reject characters that would change their meaning.
reject_unsafe_path() {
    local option="$1" value="$2"
    case "$value" in
        *[\"\$\`\\]*|*$'\n'*)
            echo "Error: $option must not contain \", \$, \`, backslash or newline characters." >&2
            exit 1
            ;;
    esac
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --package)
                PACKAGE="${2:?Error: --package requires a value}"
                shift 2
                ;;
            --extract-path)
                EXTRACT_PATH="${2:?Error: --extract-path requires a value}"
                shift 2
                ;;
            --use-cert)
                USE_CERT="${2:?Error: --use-cert requires a value}"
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

    case "$PACKAGE" in
        npm|python|huggingface|conda|all) ;;
        *)
            echo "Error: --package must be npm, python, huggingface, conda, or all (got: $PACKAGE)." >&2
            exit 1
            ;;
    esac

    if [[ -n "$USE_CERT" && -n "$EXTRACT_PATH" ]]; then
        echo "Error: --use-cert and --extract-path cannot be used together." >&2
        exit 1
    fi
    if [[ -z "$USE_CERT" && -z "$EXTRACT_PATH" ]]; then
        echo "Error: either --extract-path or --use-cert must be provided." >&2
        echo "Run $0 --help for usage." >&2
        exit 1
    fi

    if [[ -n "$USE_CERT" ]]; then
        if [[ ! -f "$USE_CERT" ]]; then
            echo "Error: --use-cert path is not a file: $USE_CERT" >&2
            exit 1
        fi
        # Env vars point at this file for every user, so it must be an absolute path.
        USE_CERT="$(cd "$(dirname "$USE_CERT")" && pwd)/$(basename "$USE_CERT")"
        reject_unsafe_path "--use-cert" "$USE_CERT"
    else
        EXTRACT_REL="$EXTRACT_PATH"
        while [[ "$EXTRACT_REL" == /* ]]; do EXTRACT_REL="${EXTRACT_REL#/}"; done
        EXTRACT_REL="${EXTRACT_REL%/}"
        if [[ -z "$EXTRACT_REL" ]]; then
            echo "Error: --extract-path must name a directory under the user's home." >&2
            exit 1
        fi
        case "/$EXTRACT_REL/" in
            */../*)
                echo "Error: --extract-path must not contain '..' segments." >&2
                exit 1
                ;;
        esac
        reject_unsafe_path "--extract-path" "$EXTRACT_REL"
    fi
}

check_os() {
    if [[ ! -r /etc/os-release ]]; then
        echo "Error: cannot determine OS." >&2
        exit 1
    fi

    # shellcheck disable=SC1091
    . /etc/os-release

    if [[ "${ID:-}" != "ubuntu" && "${ID:-}" != "debian" ]] && [[ "${ID_LIKE:-}" != *debian* ]]; then
        echo "Error: this script supports Debian/Ubuntu only." >&2
        echo "Detected ID=${ID:-unknown}, ID_LIKE=${ID_LIKE:-unknown}" >&2
        exit 1
    fi
}

# True if file is a valid PEM (openssl x509 can parse the first certificate).
validate_pem() {
    local path="$1"
    [[ -f "$path" ]] || return 1
    openssl x509 -in "$path" -noout >/dev/null 2>&1
}

check_dependencies() {
    if ! command -v openssl >/dev/null 2>&1; then
        echo "Error: openssl is required but not found." >&2
        exit 1
    fi
    if ! command -v getent >/dev/null 2>&1; then
        echo "Error: getent is required but not found." >&2
        exit 1
    fi
    if ! command -v runuser >/dev/null 2>&1 && ! command -v sudo >/dev/null 2>&1; then
        echo "Error: runuser (util-linux) or sudo is required but neither was found." >&2
        exit 1
    fi
}

run_as_user() {
    local user="$1" home="$2"
    shift 2
    if command -v runuser >/dev/null 2>&1; then
        runuser -u "$user" -- env HOME="$home" "$@"
    else
        sudo -H -u "$user" env HOME="$home" "$@"
    fi
}

# Prints "name:uid:gid:home:shell" for every account that should get the certificate configuration.
list_target_users() {
    local name uid gid home shell
    while IFS=: read -r name _ uid gid _ home shell; do
        [[ "$uid" =~ ^[0-9]+$ ]] || continue
        (( uid >= MIN_USER_UID && uid <= MAX_USER_UID )) || continue
        [[ -d "$home" ]] || continue
        case "$shell" in
            */nologin|*/false) continue ;;
        esac
        printf '%s:%s:%s:%s:%s\n' "$name" "$uid" "$gid" "$home" "$shell"
    done < <(getent passwd)
}

# Replace every "export VAR=..." line in a file with a new value. Symlink-safe: writes through the
# symlink target by redirecting rather than mv'ing a new file over it.
replace_export_in_file() {
    local f="$1" var="$2" value="$3"
    local tmp
    tmp=$(mktemp "$SCRIPT_TMP/rc.XXXXXX")
    VAL="$value" awk -v var="$var" '
        $0 ~ "^export " var "=" { print "export " var "=\"" ENVIRON["VAL"] "\""; next }
        { print }
    ' "$f" > "$tmp" && cat "$tmp" > "$f" && rm -f "$tmp"
}

# Ensure "export VAR="<value>"" is present in the file: add if missing, replace if different, keep if equal.
ensure_export() {
    local f="$1" var="$2" value="$3"
    local current
    if ! grep -qE "^export ${var}=" "$f" 2>/dev/null; then
        printf 'export %s="%s"\n' "$var" "$value" >> "$f"
        return 0
    fi
    current=$(grep -m1 -E "^export ${var}=" "$f" | sed -E "s/^export ${var}=//" | sed -E 's/^["'\'']//;s/["'\'']$//')
    if [[ "$current" != "$value" ]]; then
        replace_export_in_file "$f" "$var" "$value"
    fi
}

# Writes/updates cert-related env vars in the user's rc file.
add_exports_to_file() {
    local f="$1" cert_path="$2"

    if do_npm; then
        ensure_export "$f" "NODE_USE_SYSTEM_CA" "1"
        ensure_export "$f" "NODE_EXTRA_CA_CERTS" "$cert_path"
    fi

    if do_python_tls; then
        # UV_NATIVE_TLS (< 0.11.0) and UV_SYSTEM_CERTS (>= 0.11.0) both to "true" for compatibility.
        ensure_export "$f" "UV_NATIVE_TLS" "true"
        ensure_export "$f" "UV_SYSTEM_CERTS" "true"
        ensure_export "$f" "REQUESTS_CA_BUNDLE" "$cert_path"
        ensure_export "$f" "SSL_CERT_FILE" "$cert_path"
    fi

    if do_conda; then
        # conda (all versions) and micromamba/mamba 2.x take a PEM path; pixi 0.69+ reads the OS store.
        # The PEM must be the FULL trust store (clients replace their default roots; the redirect hop to
        # Artifactory uses a public chain). Never "truststore" (breaks conda < 23.11).
        ensure_export "$f" "CONDA_SSL_VERIFY" "$cert_path"
        ensure_export "$f" "MAMBA_SSL_VERIFY" "$cert_path"
        ensure_export "$f" "PIXI_TLS_ROOT_CERTS" "system"
        # Keep an SSL_CERT_FILE the user (or the python package) already set.
        grep -qE "^export SSL_CERT_FILE=" "$f" 2>/dev/null || ensure_export "$f" "SSL_CERT_FILE" "$cert_path"
    fi

    if do_huggingface; then
        # Hugging Face Hub: corporate MITM / Artifactory redirect flows (no XET; longer timeouts).
        ensure_export "$f" "HF_HUB_DISABLE_XET" "1"
        ensure_export "$f" "HF_HUB_ETAG_TIMEOUT" "86400"
        ensure_export "$f" "HF_HUB_DOWNLOAD_TIMEOUT" "86400"
    fi
}

# Copies the system CA bundle to <dest> as the user, so root never writes through user-controlled paths.
write_bundle_as_user() {
    local user="$1" home="$2" dest="$3"
    run_as_user "$user" "$home" bash -c '
        set -e
        mkdir -p -- "$(dirname -- "$2")"
        tmp="$2.tmp.$$"
        cat -- "$1" > "$tmp"
        chmod 644 "$tmp"
        mv -f -- "$tmp" "$2"
    ' _ "$SYSTEM_CA_BUNDLE" "$dest"
}

remove_legacy_profiled() {
    if [[ -f "$LEGACY_PROFILED_FILE" ]] && grep -q "Managed by install_certs_debian_ubuntu.sh" "$LEGACY_PROFILED_FILE"; then
        rm -f "$LEGACY_PROFILED_FILE"
        echo "      Removed legacy $LEGACY_PROFILED_FILE (system-wide vars from an older version of this script)."
    fi
}

prepare_cert_source() {
    if [[ -n "$USE_CERT" ]]; then
        echo "[1/4] Using existing certificate at $USE_CERT..."
        validate_pem "$USE_CERT" || { echo "[Error] Invalid or missing PEM at: $USE_CERT" >&2; exit 1; }
        return 0
    fi

    echo "[1/4] Preparing per-user PEM bundle (copy of the system CA bundle)..."
    if [[ ! -s "$SYSTEM_CA_BUNDLE" ]]; then
        echo "Error: system CA bundle not found or empty: $SYSTEM_CA_BUNDLE" >&2
        echo "Install the ca-certificates package and run update-ca-certificates." >&2
        exit 1
    fi
    validate_pem "$SYSTEM_CA_BUNDLE" || { echo "[Error] System CA bundle is not a valid PEM: $SYSTEM_CA_BUNDLE" >&2; exit 1; }
}

deploy_to_users() {
    local entries=() entry name uid gid home shell rc_file user_cert_path created cert_count
    local deployed=0 failed=0

    echo "[2/4] Deploying cert bundle and env vars per user..."

    mapfile -t entries < <(list_target_users)
    if [[ "${#entries[@]}" -eq 0 ]]; then
        echo "Error: no users found (UID ${MIN_USER_UID}-${MAX_USER_UID} with a home directory and a login shell)." >&2
        exit 1
    fi

    for entry in "${entries[@]}"; do
        IFS=: read -r name uid gid home shell <<< "$entry"

        if [[ -n "$USE_CERT" ]]; then
            user_cert_path="$USE_CERT"
            if ! run_as_user "$name" "$home" test -r "$USE_CERT"; then
                echo "   [warn] $name cannot read $USE_CERT; make it world-readable or the env vars will not work." >&2
            fi
        else
            user_cert_path="${home}/${EXTRACT_REL}/${BUNDLE_FILENAME}"
            if ! write_bundle_as_user "$name" "$home" "$user_cert_path"; then
                echo "   [warn] Skipping $name: could not write $user_cert_path" >&2
                failed=$((failed + 1))
                continue
            fi
            validate_pem "$user_cert_path" || { echo "[Error] Exported PEM is invalid: $user_cert_path" >&2; exit 1; }
            cert_count=$(grep -c 'BEGIN CERTIFICATE' "$user_cert_path" 2>/dev/null || echo 0)
            echo "   $name: $cert_count certs -> $user_cert_path"
        fi

        case "$shell" in
            */zsh) rc_file="$home/.zshrc" ;;
            *)     rc_file="$home/.bashrc" ;;
        esac

        # Directory guard: skip if the rc file is accidentally a directory.
        if [[ -d "$rc_file" ]]; then
            echo "   [warn] Skipping $rc_file: it is a directory, not a file." >&2
            failed=$((failed + 1))
            continue
        fi

        created=0
        if [[ ! -e "$rc_file" ]]; then
            touch "$rc_file"
            created=1
        fi

        add_exports_to_file "$rc_file" "$user_cert_path"

        # Only a file this script created needs its ownership fixed; existing files keep theirs.
        if [[ "$created" -eq 1 ]]; then
            chown "$uid:$gid" "$rc_file" 2>/dev/null || true
        fi
        echo "   $name: env vars -> $rc_file"
        deployed=$((deployed + 1))
    done

    if [[ "$deployed" -eq 0 ]]; then
        echo "[Error] Could not configure any user." >&2
        exit 1
    fi
    if [[ "$failed" -gt 0 ]]; then
        echo "   [warn] $failed user(s) were skipped; see warnings above." >&2
    fi
}

get_target_user() {
    if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
        echo "$SUDO_USER"
        return 0
    fi

    local login_user
    login_user="$(logname 2>/dev/null || true)"
    if [[ -n "$login_user" && "$login_user" != "root" ]]; then
        echo "$login_user"
        return 0
    fi

    if command -v loginctl >/dev/null 2>&1; then
        loginctl list-sessions --no-legend 2>/dev/null | awk '
            $2 >= 1000 && $3 != "root" && $4 == "seat0" { print $3; found=1; exit }
            $2 >= 1000 && $3 != "root" && !fallback { fallback=$3 }
            END { if (!found && fallback) print fallback }
        ' || true
    fi
}

locate_docker_binary() {
    local candidate
    for candidate in /usr/bin/docker /usr/local/bin/docker; do
        [[ -x "$candidate" ]] && { echo "$candidate"; return 0; }
    done
    command -v docker 2>/dev/null || true
}

cleanup_docker_credentials() {
    local target_user user_home docker_bin key output

    echo "[3/4] Clearing Docker Hub credentials for the target user..."

    target_user="$(get_target_user)"
    if [[ -z "$target_user" || "$target_user" == "root" ]]; then
        echo "      [warn] Skipping Docker credential cleanup: could not determine non-root target user." >&2
        return 0
    fi

    user_home="$(getent passwd "$target_user" | cut -d: -f6)"
    if [[ -z "$user_home" || ! -d "$user_home" ]]; then
        echo "      [warn] Skipping Docker credential cleanup: could not determine home for user $target_user." >&2
        return 0
    fi

    docker_bin="$(locate_docker_binary)"
    if [[ -n "$docker_bin" ]]; then
        for key in "${DOCKER_HUB_KEYS[@]}"; do
            if ! output="$(run_as_user "$target_user" "$user_home" "$docker_bin" logout "$key" 2>&1 >/dev/null)"; then
                echo "      [warn] docker logout '$key' failed for $target_user; continuing. $output" >&2
            fi
        done
        echo "      Docker Hub credentials cleared (if any were present)."
        return 0
    fi

    echo "      Docker CLI not found, skipping credential cleanup."
}

print_done() {
    echo "[4/4] COMPLETE!"
    echo
    if [[ -n "$USE_CERT" ]]; then
        echo "Using existing cert at $USE_CERT for all users."
    else
        echo "Certificate bundle exported to each user's ~/${EXTRACT_REL}/${BUNDLE_FILENAME} (owned by the user)."
    fi
    echo "Env vars added to each user's shell rc file. Users must start a new terminal to pick them up."
    echo
    echo "Validate with:"
    echo "  ./validate_certs_debian_ubuntu.sh --expected-subject \"<ca-subject-pattern>\""
}

main() {
    parse_args "$@"
    require_root
    check_os
    check_dependencies

    echo "--- Extracting certificate and configuring ($PACKAGE) ---"
    prepare_cert_source
    deploy_to_users
    remove_legacy_profiled
    cleanup_docker_credentials
    print_done
}

main "$@"
