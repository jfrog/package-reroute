#!/usr/bin/env bash
# (c) JFrog Ltd. (2026)
# Docker-driven test matrix for the Linux Node/npm/Python installers and their validators:
#   - install_certs_debian_ubuntu.sh / validate_certs_debian_ubuntu.sh on Ubuntu and Debian
#   - install_certs_rhel.sh / validate_certs_rhel.sh on RHEL (UBI) and Amazon Linux
#
# Each container creates a lab CA, adds it to the system trust store, creates a few users and runs the
# installer against them, then runs the validator. Needs Docker; no root on the host.
#
# Run from the repo root:
#   ./testing/test_install_certs_linux.sh          # every distro
#   ./testing/test_install_certs_linux.sh rhel     # RHEL family only (also: testing/test_install_certs_rhel.sh)
#   ./testing/test_install_certs_linux.sh debian   # Debian/Ubuntu only (also: testing/test_install_certs_debian_ubuntu.sh)
#
# Behind a TLS-intercepting proxy the Debian/Ubuntu containers cannot verify apt mirrors before ca-certificates is
# installed. For local runs only, pass extra apt options, e.g.:
#   LINUX_TEST_APT_OPTS='-o Acquire::https::Verify-Peer=false' ./testing/test_install_certs_linux.sh

set -euo pipefail

if ! command -v docker >/dev/null 2>&1; then
    echo "Error: docker is required to run this test matrix." >&2
    exit 1
fi

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

FILTER="${1:-all}"
case "$FILTER" in
    all|debian|rhel) ;;
    *) echo "Usage: $0 [debian|rhel|all]" >&2; exit 1 ;;
esac

PROBE="$(mktemp)"
LOG_DIR="$(mktemp -d)"
trap 'rm -f "$PROBE"; rm -rf "$LOG_DIR"' EXIT

cat > "$PROBE" <<'PROBE_EOF'
#!/usr/bin/env bash
set -euo pipefail

MODE="${1:?mode required: debian|rhel}"
fail() { echo "BUG: $1" >&2; exit 1; }

case "$MODE" in
    debian)
        INSTALL=/lab/install_certs_debian_ubuntu.sh
        VALIDATE=/lab/validate_certs_debian_ubuntu.sh
        OTHER_INSTALL=/lab/install_certs_rhel.sh
        OTHER_PATTERN="RHEL-family distributions only"
        SYSTEM_BUNDLE=/etc/ssl/certs/ca-certificates.crt
        add_system_ca() {
            cp "$1" /usr/local/share/ca-certificates/lab-ca.crt
            update-ca-certificates >/dev/null
        }
        ;;
    rhel)
        INSTALL=/lab/install_certs_rhel.sh
        VALIDATE=/lab/validate_certs_rhel.sh
        OTHER_INSTALL=/lab/install_certs_debian_ubuntu.sh
        OTHER_PATTERN="Debian/Ubuntu only"
        SYSTEM_BUNDLE=/etc/pki/tls/certs/ca-bundle.crt
        add_system_ca() {
            cp "$1" /etc/pki/ca-trust/source/anchors/lab-ca.crt
            update-ca-trust extract
        }
        ;;
    *) fail "unknown mode: $MODE" ;;
esac

# --- fixtures ---------------------------------------------------------------------------------------------------
openssl req -x509 -newkey rsa:2048 -nodes -keyout /tmp/k.pem -out /tmp/ca.pem -days 7 \
    -subj "/CN=Lab CA Linux/O=JFrog" -addext "basicConstraints=critical,CA:TRUE" 2>/dev/null
chmod 644 /tmp/ca.pem
echo "not a certificate" > /tmp/bad.pem
add_system_ca /tmp/ca.pem

useradd -m -s /bin/bash devx
useradd -m -s /usr/bin/zsh devz        # zsh need not be installed: the installer only reads the shell path
useradd -m -s /usr/sbin/nologin svc    # must be skipped

SYSTEM_SHA="$(sha256sum "$SYSTEM_BUNDLE" | awk '{print $1}')"
SYSTEM_COUNT="$(grep -c 'BEGIN CERTIFICATE' "$SYSTEM_BUNDLE")"
[[ "$SYSTEM_COUNT" -ge 100 ]] || fail "system bundle has $SYSTEM_COUNT certs; expected >= 100"

VARS_NODE=(NODE_USE_SYSTEM_CA NODE_EXTRA_CA_CERTS)
VARS_PYTHON=(UV_NATIVE_TLS UV_SYSTEM_CERTS REQUESTS_CA_BUNDLE SSL_CERT_FILE)
VARS_CONDA=(CONDA_SSL_VERIFY MAMBA_SSL_VERIFY PIXI_TLS_ROOT_CERTS SSL_CERT_FILE)
VARS_HF=(HF_HUB_DISABLE_XET HF_HUB_ETAG_TIMEOUT HF_HUB_DOWNLOAD_TIMEOUT)

reset_users() {
    rm -rf /home/devx/certs /home/devz/certs /home/svc/certs /home/devx/dotfiles
    rm -f /home/devx/.bashrc /home/devx/.zshrc /home/devz/.bashrc /home/devz/.zshrc /home/svc/.bashrc /home/svc/.zshrc
    chown -R devx:devx /home/devx; chown -R devz:devz /home/devz
}

expect_fail() {  # expect_fail <stderr-pattern> <cmd...>
    local pattern="$1" out
    shift
    if out="$("$@" 2>&1)"; then
        fail "expected failure from: $* (output: $out)"
    fi
    grep -qE "$pattern" <<< "$out" || fail "expected /$pattern/ from: $* (output: $out)"
}

count_exports() { grep -c "^export $2=" "$1" || true; }

assert_vars_present() {  # assert_vars_present <rc> <vars...>
    local rc="$1" var
    shift
    for var in "$@"; do
        [[ "$(count_exports "$rc" "$var")" -eq 1 ]] || fail "$rc must export $var exactly once"
    done
}

assert_vars_absent() {
    local rc="$1" var
    shift
    for var in "$@"; do
        [[ "$(count_exports "$rc" "$var")" -eq 0 ]] || fail "$rc must not export $var"
    done
}

# --- installer CLI ----------------------------------------------------------------------------------------------
echo "=== $MODE: CLI argument handling ==="
"$INSTALL" --help | grep -q "Usage:" || fail "--help must print usage"
expect_fail "Unknown option" "$INSTALL" --unknown
expect_fail "must be npm, python, huggingface, conda, or all" "$INSTALL" --package foo --extract-path certs
expect_fail "either --extract-path or --use-cert" "$INSTALL" --package all
expect_fail "cannot be used together" "$INSTALL" --use-cert /tmp/ca.pem --extract-path certs
expect_fail "path is not a file" "$INSTALL" --use-cert /nonexistent
expect_fail "Invalid or missing PEM" "$INSTALL" --use-cert /tmp/bad.pem
expect_fail "must not contain '..'" "$INSTALL" --extract-path ../escape
expect_fail "must not contain '..'" "$INSTALL" --extract-path a/../../escape
expect_fail "must name a directory" "$INSTALL" --extract-path /
expect_fail "must not contain" "$INSTALL" --extract-path 'certs$HOME'
expect_fail "must be run as root" runuser -u devx -- "$INSTALL" --extract-path certs
echo "  ok"

echo "=== $MODE: install survives a failing loginctl and no SUDO_USER (docker cleanup is best effort) ==="
mkdir -p /tmp/fakebin
printf '#!/bin/sh\nexit 1\n' > /tmp/fakebin/loginctl
chmod +x /tmp/fakebin/loginctl
reset_users
PATH="/tmp/fakebin:$PATH" "$INSTALL" --extract-path certs >/dev/null
[[ -f /home/devx/certs/package-route.pem ]] || fail "install must complete when loginctl fails"
rm -rf /tmp/fakebin
echo "  ok"

echo "=== $MODE: the other family's installer refuses to run here ==="
expect_fail "$OTHER_PATTERN" "$OTHER_INSTALL" --extract-path certs
echo "  ok"

# --- extract mode -----------------------------------------------------------------------------------------------
echo "=== $MODE: --extract-path exports the system bundle per user ==="
SUDO_USER=devx "$INSTALL" --extract-path certs >/dev/null
for u in devx devz; do
    pem="/home/$u/certs/package-route.pem"
    [[ -f "$pem" ]] || fail "$pem was not created"
    [[ "$(stat -c %U "$pem")" == "$u" ]] || fail "$pem is not owned by $u"
    [[ "$(grep -c 'BEGIN CERTIFICATE' "$pem")" -eq "$SYSTEM_COUNT" ]] \
        || fail "$pem must hold all $SYSTEM_COUNT system certs"
    [[ "$(sha256sum "$pem" | awk '{print $1}')" == "$SYSTEM_SHA" ]] || fail "$pem must be a copy of the system bundle"
done
[[ ! -e /home/svc/certs ]] || fail "nologin user svc must be skipped"
rc_devx=/home/devx/.bashrc
rc_devz=/home/devz/.zshrc
assert_vars_present "$rc_devx" "${VARS_NODE[@]}" "${VARS_PYTHON[@]}" "${VARS_HF[@]}"
assert_vars_present "$rc_devz" "${VARS_NODE[@]}" "${VARS_PYTHON[@]}" "${VARS_HF[@]}"
# useradd copies /etc/skel/.bashrc, so it may exist; a zsh user must not get cert vars there.
[[ ! -e /home/devz/.bashrc ]] || assert_vars_absent /home/devz/.bashrc "${VARS_NODE[@]}" "${VARS_PYTHON[@]}"
grep -q 'export NODE_EXTRA_CA_CERTS="/home/devx/certs/package-route.pem"' "$rc_devx" \
    || fail "devx NODE_EXTRA_CA_CERTS must point at the per-user PEM"
grep -q 'export REQUESTS_CA_BUNDLE="/home/devz/certs/package-route.pem"' "$rc_devz" \
    || fail "devz REQUESTS_CA_BUNDLE must point at the per-user PEM"
[[ "$(stat -c %U "$rc_devx")" == "devx" ]] || fail "$rc_devx must be owned by devx"
[[ "$(sha256sum "$SYSTEM_BUNDLE" | awk '{print $1}')" == "$SYSTEM_SHA" ]] \
    || fail "installer must not modify the system trust store"
echo "  ok"

echo "=== $MODE: validators pass after install ==="
"$VALIDATE" --all-users --expected-subject "Lab CA Linux" >/dev/null
"$VALIDATE" --all-users --expected-subject "O=JFrog" >/dev/null   # OpenSSL 3 prints "O = JFrog"
runuser -u devx -- env HOME=/home/devx "$VALIDATE" --expected-subject "Lab CA Linux" >/dev/null
echo "  ok"

echo "=== $MODE: validator rejects a mismatch and bad input ==="
expect_fail "no cert in .* has subject matching" "$VALIDATE" --all-users --expected-subject "NoSuch Root CA"
expect_fail "expected-subject is required" "$VALIDATE"
expect_fail "Unknown option" "$VALIDATE" --expected-subject x --unknown
expect_fail "requires root" runuser -u devx -- env HOME=/home/devx "$VALIDATE" --all-users --expected-subject x
"$VALIDATE" --help | grep -q "Usage:" || fail "validator --help must print usage"
echo "  ok"

echo "=== $MODE: validator catches broken configuration ==="
cp "$rc_devx" /tmp/rc.devx.good
sed -i 's|^export NODE_EXTRA_CA_CERTS=.*|export NODE_EXTRA_CA_CERTS="/home/devx/certs/missing.pem"|' "$rc_devx"
expect_fail "file does not exist" runuser -u devx -- env HOME=/home/devx "$VALIDATE" --expected-subject "Lab CA Linux"
cp /tmp/rc.devx.good "$rc_devx"
sed -i '/^export NODE_USE_SYSTEM_CA=/d' "$rc_devx"
expect_fail "NODE_USE_SYSTEM_CA is missing" runuser -u devx -- env HOME=/home/devx "$VALIDATE" --expected-subject "Lab CA Linux"
cp /tmp/rc.devx.good "$rc_devx"
sed -i '/^export UV_SYSTEM_CERTS=/d' "$rc_devx"
expect_fail "UV_SYSTEM_CERTS is missing" runuser -u devx -- env HOME=/home/devx "$VALIDATE" --expected-subject "Lab CA Linux"
cp /tmp/rc.devx.good "$rc_devx"
sed -i '/^export HF_HUB_ETAG_TIMEOUT=/d' "$rc_devx"
expect_fail "HF_HUB_ETAG_TIMEOUT is missing" runuser -u devx -- env HOME=/home/devx "$VALIDATE" --expected-subject "Lab CA Linux"
cp /tmp/rc.devx.good "$rc_devx"
printf 'this is not a certificate\n' > /home/devx/certs/package-route.pem
expect_fail "not a valid PEM" runuser -u devx -- env HOME=/home/devx "$VALIDATE" --expected-subject "Lab CA Linux"
: > "$rc_devx"
expect_fail "no certificate env vars exported" runuser -u devx -- env HOME=/home/devx "$VALIDATE" --expected-subject "Lab CA Linux"
echo "  ok"

echo "=== $MODE: re-install is idempotent, replaces stale values and keeps rc content ==="
reset_users
SUDO_USER=devx "$INSTALL" --extract-path certs >/dev/null
printf 'alias keepme="echo kept"\n' >> "$rc_devx"
sed -i 's|^export NODE_EXTRA_CA_CERTS=.*|export NODE_EXTRA_CA_CERTS="/old/stale.pem"|' "$rc_devx"
SUDO_USER=devx "$INSTALL" --extract-path certs >/dev/null
assert_vars_present "$rc_devx" "${VARS_NODE[@]}" "${VARS_PYTHON[@]}" "${VARS_HF[@]}"
grep -q 'export NODE_EXTRA_CA_CERTS="/home/devx/certs/package-route.pem"' "$rc_devx" \
    || fail "stale NODE_EXTRA_CA_CERTS must be replaced, not appended"
grep -q 'alias keepme=' "$rc_devx" || fail "unrelated rc content must be preserved"
echo "  ok"

echo "=== $MODE: a symlinked rc file stays a symlink ==="
reset_users
mkdir -p /home/devx/dotfiles
printf '# dotfiles bashrc\n' > /home/devx/dotfiles/bashrc
ln -s /home/devx/dotfiles/bashrc /home/devx/.bashrc
chown -R devx:devx /home/devx/dotfiles
SUDO_USER=devx "$INSTALL" --extract-path certs >/dev/null
[[ -L /home/devx/.bashrc ]] || fail ".bashrc symlink was replaced by a regular file"
assert_vars_present /home/devx/dotfiles/bashrc "${VARS_NODE[@]}"
echo "  ok"

echo "=== $MODE: --package selects the env vars ==="
reset_users
SUDO_USER=devx "$INSTALL" --package npm --extract-path certs >/dev/null
assert_vars_present "$rc_devx" "${VARS_NODE[@]}"
assert_vars_absent "$rc_devx" "${VARS_PYTHON[@]}" "${VARS_HF[@]}"
"$VALIDATE" --all-users --expected-subject "Lab CA Linux" >/dev/null
reset_users
SUDO_USER=devx "$INSTALL" --package python --extract-path certs >/dev/null
assert_vars_present "$rc_devx" "${VARS_PYTHON[@]}"
assert_vars_absent "$rc_devx" "${VARS_NODE[@]}" "${VARS_HF[@]}"
"$VALIDATE" --all-users --expected-subject "Lab CA Linux" >/dev/null
reset_users
SUDO_USER=devx "$INSTALL" --package huggingface --extract-path certs >/dev/null
assert_vars_present "$rc_devx" "${VARS_PYTHON[@]}" "${VARS_HF[@]}"
assert_vars_absent "$rc_devx" "${VARS_NODE[@]}"
"$VALIDATE" --all-users --expected-subject "Lab CA Linux" >/dev/null
reset_users
SUDO_USER=devx "$INSTALL" --package conda --extract-path certs >/dev/null
assert_vars_present "$rc_devx" "${VARS_CONDA[@]}"
assert_vars_absent "$rc_devx" "${VARS_NODE[@]}" "${VARS_HF[@]}" UV_NATIVE_TLS UV_SYSTEM_CERTS REQUESTS_CA_BUNDLE
"$VALIDATE" --all-users --expected-subject "Lab CA Linux" >/dev/null
sed -i 's|^export CONDA_SSL_VERIFY=.*|export CONDA_SSL_VERIFY=truststore|' "$rc_devx"
if "$VALIDATE" --all-users --expected-subject "Lab CA Linux" >/dev/null 2>&1; then fail "validate must reject CONDA_SSL_VERIFY=truststore"; fi
echo "  ok"

echo "=== $MODE: --extract-path accepts an absolute-looking path under the home ==="
reset_users
SUDO_USER=devx "$INSTALL" --extract-path /opt/certs/ >/dev/null
[[ -f /home/devx/opt/certs/package-route.pem ]] || fail "--extract-path /opt/certs/ must write ~/opt/certs/package-route.pem"
echo "  ok"

echo "=== $MODE: --use-cert points env vars at the file and extracts nothing ==="
reset_users
(cd /tmp && SUDO_USER=devx "$INSTALL" --use-cert ca.pem >/dev/null)
[[ ! -e /home/devx/certs && ! -e /home/devz/certs ]] || fail "--use-cert must not export a bundle"
grep -q 'export NODE_EXTRA_CA_CERTS="/tmp/ca.pem"' "$rc_devx" || fail "relative --use-cert must become an absolute path"
grep -q 'export REQUESTS_CA_BUNDLE="/tmp/ca.pem"' "$rc_devz" || fail "devz must point at --use-cert"
"$VALIDATE" --all-users --expected-subject "Lab CA Linux" >/dev/null
[[ "$(sha256sum "$SYSTEM_BUNDLE" | awk '{print $1}')" == "$SYSTEM_SHA" ]] \
    || fail "--use-cert must not modify the system trust store"
echo "  ok"

if [[ "$MODE" == "debian" ]]; then
    echo "=== $MODE: legacy /etc/profile.d file from the old installer is removed ==="
    reset_users
    printf '# Managed by install_certs_debian_ubuntu.sh\nexport NODE_EXTRA_CA_CERTS="/old"\n' \
        > /etc/profile.d/package-route-certs.sh
    SUDO_USER=devx "$INSTALL" --extract-path certs >/dev/null
    [[ ! -e /etc/profile.d/package-route-certs.sh ]] || fail "managed legacy profile.d file must be removed"
    printf '# hand written\n' > /etc/profile.d/package-route-certs.sh
    SUDO_USER=devx "$INSTALL" --extract-path certs >/dev/null
    [[ -e /etc/profile.d/package-route-certs.sh ]] || fail "unmanaged profile.d file must be left alone"
    echo "  ok"
fi

if [[ "$MODE" == "rhel" ]]; then
    TLS_BUNDLE=/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem
    COMPAT_BUNDLE=/etc/pki/tls/certs/ca-bundle.crt

    echo "=== $MODE: falls back to the extracted bundle when ca-bundle.crt is missing ==="
    reset_users
    mv "$COMPAT_BUNDLE" /tmp/ca-bundle.crt.saved
    SUDO_USER=devx "$INSTALL" --extract-path certs >/dev/null
    [[ "$(sha256sum /home/devx/certs/package-route.pem | awk '{print $1}')" == "$(sha256sum "$TLS_BUNDLE" | awk '{print $1}')" ]] \
        || fail "fallback must copy $TLS_BUNDLE"
    "$VALIDATE" --all-users --expected-subject "Lab CA Linux" >/dev/null
    echo "  ok"

    echo "=== $MODE: fails clearly when no system bundle exists ==="
    reset_users
    mv "$TLS_BUNDLE" /tmp/tls-ca-bundle.pem.saved
    expect_fail "system CA bundle not found or empty" "$INSTALL" --extract-path certs
    [[ ! -e /home/devx/certs ]] || fail "nothing may be written when the bundle is missing"
    # --use-cert does not need the system bundle
    "$INSTALL" --use-cert /tmp/ca.pem >/dev/null
    mv /tmp/tls-ca-bundle.pem.saved "$TLS_BUNDLE"
    mv /tmp/ca-bundle.crt.saved "$COMPAT_BUNDLE"
    echo "  ok"

    echo "=== $MODE: the bundle holds the anchor added with update-ca-trust ==="
    grep -q 'BEGIN TRUSTED CERTIFICATE\|BEGIN CERTIFICATE' "$TLS_BUNDLE" || fail "unexpected bundle format"
    reset_users
    SUDO_USER=devx "$INSTALL" --extract-path certs >/dev/null
    openssl verify -CAfile /home/devx/certs/package-route.pem /tmp/ca.pem >/dev/null \
        || fail "lab CA must verify against the exported bundle"
    echo "  ok"
fi

echo "=== ALL LINUX TESTS PASSED ($MODE) ==="
PROBE_EOF
chmod +x "$PROBE"

APT_OPTS="${LINUX_TEST_APT_OPTS:-}"
APT_SETUP="export DEBIAN_FRONTEND=noninteractive; apt-get ${APT_OPTS} update -qq >/dev/null && apt-get ${APT_OPTS} install -y -qq --no-install-recommends openssl ca-certificates >/dev/null"

# distro_id|mode|image|setup_command
MATRIX=(
    "ubuntu|debian|ubuntu:22.04|${APT_SETUP}"
    "debian|debian|debian:12|${APT_SETUP}"
    "rhel|rhel|redhat/ubi9:latest|dnf install -y -q openssl shadow-utils >/dev/null"
    "amazonlinux|rhel|amazonlinux:2023|dnf install -y -q openssl shadow-utils util-linux ca-certificates >/dev/null"
)

pids=()
labels=()
log_names=()

for entry in "${MATRIX[@]}"; do
    distro="${entry%%|*}"
    rest="${entry#*|}"
    mode="${rest%%|*}"
    rest="${rest#*|}"
    image="${rest%%|*}"
    setup="${rest#*|}"

    if [[ "$FILTER" != "all" && "$FILTER" != "$mode" ]]; then
        continue
    fi

    log="${LOG_DIR}/${distro}.log"
    (
        docker run --rm \
            -v "${REPO_ROOT}":/lab:ro \
            -v "${PROBE}":/probe.sh:ro \
            -w /lab "$image" bash -c "set -e; ${setup}; bash /probe.sh ${mode}"
    ) >"$log" 2>&1 &
    pids+=("$!")
    labels+=("$distro/$mode ($image)")
    log_names+=("$log")
    echo "[launched] $distro/$mode ($image) -> $log"
done

overall_rc=0
for i in "${!pids[@]}"; do
    if wait "${pids[$i]}"; then
        echo "[PASS] ${labels[$i]}"
    else
        echo "[FAIL] ${labels[$i]} - last 40 lines:"
        tail -40 "${log_names[$i]}" | sed 's/^/    /'
        overall_rc=1
    fi
done

if [[ "$overall_rc" -eq 0 ]]; then
    echo "All distros passed."
else
    echo "One or more distros failed."
fi

exit "$overall_rc"
