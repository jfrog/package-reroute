# Certificate installation scripts

Scripts to install a CA certificate, configure Node/npm, Python (pip, uv, Hugging Face Hub, and related TLS clients), Conda clients (conda, micromamba/mamba 2.x, pixi), Ruby where supported, and clear Docker Hub credentials that can break redirected Docker Hub pulls.

This document describes the certificate installation and validation scripts for **macOS**, **Linux (Debian/Ubuntu and RHEL family)**, and **Windows**.

## Quickstart — which script do I need?

| Your toolchain | Your OS | Go to |
|---|---|---|
| **Maven / Gradle / sbt / Ivy** (JVM) | Linux (RHEL family with Red Hat OpenJDK system trust) | [RHEL (JVM)](#rhel-jvm-install_certs_jvm_rhelsh) |
| **Maven / Gradle / sbt / Ivy** (JVM) | Linux | [Linux (JVM)](#linux-jvm-install_certs_jvm_linuxsh) |
| **Node / npm, Python (pip / uv / Hugging Face) or Conda (conda / micromamba / mamba / pixi)** | macOS | [macOS](#macos-install_certs_macossh) |
| **Node / npm, Python or Conda** | Linux (Debian / Ubuntu) | [Linux (Debian/Ubuntu)](#linux-debianubuntu-install_certs_debian_ubuntush) |
| **Node / npm, Python or Conda** | Linux (RHEL / CentOS / Fedora / Rocky / Alma / Amazon Linux) | [Linux (RHEL family)](#linux-rhel-family-install_certs_rhelsh) |
| **Node / npm, Python or Conda** | Windows | [Windows](#windows-install_certs_windowsps1) |

Reference: research wiki [Maven Support in package-reroute (DFLOW-136 / DFLOW-116)](https://jfrog-int.atlassian.net/wiki/spaces/RTFACT/pages/2440101931/).

## Script index

| Script | Platform | Purpose |
|--------|----------|---------|
| **install_certs_macos.sh** | macOS | Install cert, set env vars (Node/Python), and clear Docker Hub credentials |
| **validate_install_macos.sh** | macOS | Validate PEM and env config |
| **install_certs_jvm_macos.sh** | macOS (JVM) | Wire per-user `~/.zshrc` `JAVA_TOOL_OPTIONS` to the Jamf-installed JKS (Maven/Gradle/sbt/Ivy) |
| **validate_certs_jvm_macos.sh** | macOS (JVM) | Validate JVM truststore install (fixed JKS path subject + `~/.zshrc` export) |
| **build_jvm_truststore_macos.sh** | macOS (JVM) | Build installer-ready JKS from macOS system keychains |
| **install_certs_debian_ubuntu.sh** | Debian/Ubuntu | Export the system CA bundle (or use a PEM), set env vars (Node/Python) in each user's shell rc, and clear Docker Hub credentials |
| **validate_certs_debian_ubuntu.sh** | Debian/Ubuntu | Validate PEM and env config |
| **install_certs_rhel.sh** | RHEL family | Same as the Debian/Ubuntu script, using the RHEL system CA bundle |
| **validate_certs_rhel.sh** | RHEL family | Validate PEM and env config |
| **build_jvm_truststore_linux.sh** | Linux (JVM) | Build installer-ready JKS from Linux system CA bundle |
| **install_certs_jvm_linux.sh** | Linux (JVM) | Copy local JKS into `/etc/ssl/package-route-jvm/`, wire `JAVA_TOOL_OPTIONS` in `/etc/environment` |
| **validate_certs_jvm_linux.sh** | Linux (JVM) | Validate JVM truststore install (fixed JKS path + `/etc/environment` + shell-rc) |
| **install_certs_jvm_rhel.sh** | RHEL (JVM) | Install PEM into RHEL-family system trust via `update-ca-trust extract` |
| **validate_certs_jvm_rhel.sh** | RHEL (JVM) | Validate RHEL JVM system-trust install (anchor PEM + extracted Java cacerts) |
| **install_certs_windows.ps1** | Windows | Install cert, set env vars (Node/Python/Ruby), and clear Docker Hub credentials |
| **validate_install_windows.ps1** | Windows | Validate PEM and env config |
| **install_certs_jvm_windows.ps1** | Windows (JVM) | Copy local JKS into `%LOCALAPPDATA%\JFrog\package-route-jvm\`, wire User-scope `JAVA_TOOL_OPTIONS` |
| **validate_certs_jvm_windows.ps1** | Windows (JVM) | Validate JVM truststore install (fixed JKS path subject + User-scope env var) |
| **build_jvm_truststore_windows.ps1** | Windows (JVM) | Build installer-ready JKS from Windows LocalMachine roots |

Environment variables by platform (see each section for details):

| Variable | Typical use | Notes |
|----------|-------------|--------|
| `NODE_USE_SYSTEM_CA=1` | Node/npm | macOS, Debian/Ubuntu, RHEL, Windows when npm is configured |
| `NODE_EXTRA_CA_CERTS=<path>` | Node/npm | PEM path (bundle allowed) |
| `UV_NATIVE_TLS=true` / `1` | Python **uv** | macOS, Debian/Ubuntu and RHEL use `true`; Windows uses `1` |
| `UV_SYSTEM_CERTS=true` | Python **uv** | Set by every platform script for **`python`**, **`huggingface`**, or **`all`** |
| `REQUESTS_CA_BUNDLE=<path>` | Python **requests** / many HTTPS stacks | PEM or bundle path |
| `SSL_CERT_FILE=<path>` | OpenSSL-backed tools, including Ruby | Set on **Debian/Ubuntu and RHEL** for **`python`**, **`huggingface`**, or **`all`** to the same PEM as the other cert vars (`package-route.pem` or the `--use-cert` path); on **Windows** for **`python`**, **`huggingface`**, **`ruby`**, or **`all`** to the same PEM as other cert vars (`package-route.pem` or `-UseCert` path) |
| `CONDA_SSL_VERIFY=<pem>` | **conda** (all versions) | Set when **`conda` or `all`**, always to a **PEM path**. **Never `truststore`** — see [Conda](#conda-conda-micromambamamba-2x-pixi) |
| `MAMBA_SSL_VERIFY=<pem>` | **micromamba / mamba 2.x** | Set when **`conda` or `all`**. They ignore `REQUESTS_CA_BUNDLE`, `SSL_CERT_FILE` and `CONDA_SSL_VERIFY` |
| `PIXI_TLS_ROOT_CERTS=system` | **pixi** (0.69+) | Set when **`conda` or `all`**: use the OS trust store |
| `MAMBA_SSL_NO_REVOKE=true` | **micromamba / mamba 2.x** | **Windows only**, **`conda` or `all`**: skips the Schannel revocation check that fails behind SSL inspection |
| `HF_HUB_DISABLE_XET=1` | Python **huggingface_hub** | Set when **`huggingface` or `all`**: disables XET (not supported with typical MITM / Artifactory redirect flows) |
| `HF_HUB_ETAG_TIMEOUT=86400` | Python **huggingface_hub** | Set when **`huggingface` or `all`**: ETag check timeout (seconds); reduces spurious failures on slow paths |
| `HF_HUB_DOWNLOAD_TIMEOUT=86400` | Python **huggingface_hub** | Set when **`huggingface` or `all`**: download timeout (seconds) |

---

## Docker Hub credential cleanup

Each install script includes a best-effort cleanup for Docker Hub credentials. This fixes environments where corporate egress redirects `registry-1.docker.io` to JFrog Artifactory: locally stored Docker Hub credentials can otherwise be sent to JFrog's token endpoint and produce `Bad Credentials`.

The cleanup attempts `docker logout` for these Docker Hub key forms:

```text
https://index.docker.io/v1/
index.docker.io
docker.io
https://registry-1.docker.io/
registry-1.docker.io
```

If Docker CLI is unavailable, the scripts skip this step. The cleanup is idempotent, logs warnings on logout failures, and never aborts the certificate install.

The cleanup runs in the user context where possible because Docker credentials and credential stores are user-scoped:

- **macOS:** uses `SUDO_USER` when present; under JAMF/root execution, falls back to the console user from `/dev/console` and runs through `launchctl asuser`.
- **Debian/Ubuntu and RHEL:** uses `SUDO_USER`, then `logname`, then a best-effort active `loginctl` session fallback.
- **Windows:** runs for the current PowerShell user. If the script runs as `SYSTEM`, Docker cleanup is skipped with a warning because the user's Docker credential store is not accessible from that context.

Known limitation: Docker Desktop GUI sign-in can recreate CLI credentials later. If a user signed in through Docker Desktop, sign out in the Docker Desktop UI as well.

---

## Conda (conda, micromamba/mamba 2.x, pixi)

The install scripts configure Conda clients with environment variables only, so machines where the client is installed later are covered too. Select them with `--package conda` (macOS, Debian/Ubuntu, RHEL) or `-Package conda` (Windows); `all` includes them.

| Client | Variable(s) it honors | Set by the scripts |
|--------|----------------------|--------------------|
| **conda** (all versions) | `CONDA_SSL_VERIFY` (PEM path) or `REQUESTS_CA_BUNDLE` | `CONDA_SSL_VERIFY=<pem>` |
| **micromamba / mamba 2.x** | `MAMBA_SSL_VERIFY` (PEM path). They **ignore** `SSL_CERT_FILE`, `REQUESTS_CA_BUNDLE` and `CONDA_SSL_VERIFY` | `MAMBA_SSL_VERIFY=<pem>`; Windows also `MAMBA_SSL_NO_REVOKE=true` |
| **pixi** (0.69+) | `PIXI_TLS_ROOT_CERTS=system` (OS trust store) or `SSL_CERT_FILE` | `PIXI_TLS_ROOT_CERTS=system`; macOS also `SSL_CERT_FILE` if not already set |

Per OS:

- **macOS:** `CONDA_SSL_VERIFY`, `MAMBA_SSL_VERIFY`, `PIXI_TLS_ROOT_CERTS=system`, and `SSL_CERT_FILE` (only if absent), all in `~/.zshrc`.
- **Linux (Debian/Ubuntu and RHEL family):** `CONDA_SSL_VERIFY`, `MAMBA_SSL_VERIFY` (the per-user `package-route.pem`, a copy of the system CA bundle) and `PIXI_TLS_ROOT_CERTS=system`, in the user's shell rc; `SSL_CERT_FILE` is added only if the user does not already have one.
- **Windows:** `CONDA_SSL_VERIFY`, `MAMBA_SSL_VERIFY` (the PEM), `MAMBA_SSL_NO_REVOKE=true` (needed by standalone micromamba, whose Schannel revocation check fails behind SSL inspection) and `PIXI_TLS_ROOT_CERTS=system`, at User scope (`-ExtractPath`) or Machine scope (`-UseCert`).

**The PEM must be the full trust store.** Clients given a PEM *replace* their default roots, and the redirected hop to Artifactory is served with a public CA chain. A PEM containing only the SASE/inspection CA therefore fails on that second hop. `--extract-path` / `-ExtractPath` exports the full store (public roots + enterprise root + intermediates). With `--use-cert` / `-UseCert` you must supply a full-store bundle; for Netskope include the intermediate as well. On Debian/Ubuntu and RHEL the per-user PEM is a copy of the system bundle, which already is the full store.

**Why `CONDA_SSL_VERIFY` is also set.** `REQUESTS_CA_BUNDLE` already covers conda, but it is only written by the `python` / `huggingface` / `all` packages. Setting `CONDA_SSL_VERIFY=<pem>` makes `--package conda` self-sufficient and works on every conda version. micromamba/mamba and pixi ignore it, which is harmless.

> **Do not set `CONDA_SSL_VERIFY=truststore`.** It is not ignored on conda older than 23.11 (4.12–23.10): every command that loads the config (`conda info`, `install`, ...) fails with `CustomValidationError: Parameter ssl_verify = 'truststore' ... is invalid`. It also does nothing on Linux and does not help micromamba/mamba/pixi (`MAMBA_SSL_VERIFY=truststore` is a hard error there). Always use a PEM path. The validate scripts fail on a `truststore` value.

Verify with the platform's validate script, then e.g. `conda info`, `micromamba info`, or `pixi info`.

---

## macOS: install_certs_macos.sh

### Overview

`install_certs_macos.sh` configures **Node/npm** and/or **Python** on macOS to use a custom CA certificate (e.g. for corporate proxy or package routing). It:

- Runs **only as root** (e.g. `sudo`).
- Either exports a full PEM bundle from macOS system Keychains, or **uses an existing** PEM file you provide.
- For **each user** in `/Users/*`, writes or updates the certificate file and sets environment variables in that user’s `~/.zshrc` so Node and Python use the certificate.
- Clears Docker Hub credentials for the target non-root user, when Docker is installed.

With **Keychain export**, each user gets **package-route.pem** under `~/<extract-path>/`. The bundle includes Apple's system roots and enterprise CAs from `/Library/Keychains/System.keychain`. With **`--use-cert`**, the install uses your PEM path as-is for every user.

### Requirements

- **macOS** (script uses `security` for Keychain export when `--extract-path` is used).
- **Root** (script exits with an error and suggests `sudo` if not root).
- **openssl** on `PATH`. Optional: use `--install-dependencies` to install it via Homebrew in the same run if missing.
- When using **--extract-path**: the **security** (Keychain) tool must be available (system tool; `/usr/bin` is prepended to `PATH` by the script).

---

### How to use

#### Basic usage

```bash
sudo ./install_certs_macos.sh [OPTIONS]
```

#### Options

| Option | Required | Description |
|--------|----------|-------------|
| `--package <npm\|python\|huggingface\|conda\|all>` | No (default: **all**) | **npm** (Node only), **python** (Python TLS: uv, requests—no Hugging Face Hub vars), **huggingface** (Python TLS + `HF_HUB_*`), **conda** (conda, micromamba/mamba 2.x, pixi), **all** (npm + python + Hugging Face Hub + conda). |
| `--extract-path <path>` | Yes* | Directory **under each user’s home** where **package-route.pem** is written: `~/<path with leading / stripped>/package-route.pem` (e.g. `opt/certs` → `~/opt/certs/...`, `certs` → `~/certs/...`). |
| `--use-cert <path>` | Yes* | Use this existing PEM file instead of exporting from Keychain. Cannot be used with `--extract-path`. |
| `--install-dependencies` | No | If **openssl** is missing, install it via Homebrew and continue in the same run. |
| `-h`, `--help` | — | Print usage and exit. |

\* You must use **either** `--extract-path` **or** `--use-cert`, not both and not neither.

#### Examples

**1. Export Keychain bundle and configure npm + Python for all users**

PEM is written under each user’s home (e.g. `~/opt/certs/package-route.pem` for `--extract-path /opt/certs`) and each user’s `.zshrc` is updated:

```bash
sudo ./install_certs_macos.sh \
  --package all \
  --extract-path /opt/certs
```

**2. Use an existing PEM file (e.g. from IT)**

No Keychain access; same PEM path is set for every user:

```bash
sudo ./install_certs_macos.sh \
  --package all \
  --use-cert /opt/certs/company-ca.pem
```

**3. Only configure Python TLS** (UV_NATIVE_TLS, REQUESTS_CA_BUNDLE; no `HF_HUB_*`)

```bash
sudo ./install_certs_macos.sh \
  --package python \
  --extract-path certs
```

With a relative `--extract-path`, each user gets their own file, e.g. `/Users/jane/certs/package-route.pem`.

**4. Python TLS + Hugging Face Hub** (`huggingface`; same TLS vars plus `HF_HUB_*`)

```bash
sudo ./install_certs_macos.sh \
  --package huggingface \
  --extract-path certs
```

**5. Install openssl if missing, then run (single run)**

```bash
sudo ./install_certs_macos.sh \
  --install-dependencies \
  --package all \
  --extract-path /opt/certs
```

---

### Install validation

**validate_install_macos.sh** checks that the certificate installation succeeded: PEM file(s) exist and are valid (via `openssl x509`). **`--expected-subject` is required** for every invocation. It does **not** require root unless you use `--all-users`.

| Option | Description |
|--------|--------------|
| `--expected-subject <pattern>` | **Required.** At least one cert in each PEM file (bundle) must have a subject matching `<pattern>` (case-insensitive). |
| *(default scope)* | Read `NODE_EXTRA_CA_CERTS`, `REQUESTS_CA_BUNDLE`, `CONDA_SSL_VERIFY`, `MAMBA_SSL_VERIFY` and `SSL_CERT_FILE` from the current user’s `~/.zshrc` (with `~` expanded), then validate each referenced PEM file. A value of `truststore` fails the check. `UV_NATIVE_TLS` is not validated. |
| `--all-users` | **(Root only.)** For each user in `/Users/*`, read their `~/.zshrc`, resolve cert paths, and validate each PEM. Use: `sudo ./validate_install_macos.sh --expected-subject <pattern> --all-users`. |

**Requirements:** `openssl` on `PATH` (same paths as the install script are prepended).

**Exit code:** 0 if all checks pass, 1 if any check fails.

Use a substring from your CA subject as `<ca-subject-pattern>` (find it with `openssl x509 -in <pem> -noout -subject`).

```bash
# After install: validate current user’s config and cert path(s)
./validate_install_macos.sh --expected-subject "<ca-subject-pattern>"

# Validate every user’s config (run as root)
sudo ./validate_install_macos.sh --expected-subject "<ca-subject-pattern>" --all-users
```

---

### Testing

Tests live in **testing/**. Automated tests cover **macOS**, **Windows**, and **Linux JVM** (not Debian/Ubuntu).

**test_install_certs_macos.sh** runs automated tests for **install_certs_macos.sh** (CLI and argument validation) and **validate_install_macos.sh** (validation with a temp PEM and mock home). No root required for the default test run.

**Requirements:** `openssl` on `PATH` (for generating a temporary cert in tests).

```bash
# From repo root
./testing/test_install_certs_macos.sh

# Or from repo root with testing as current dir
cd testing && ./test_install_certs_macos.sh
```

Exit code 0 if all tests pass, 1 otherwise.

#### Test coverage

| Area | Covered | Not covered |
|------|--------|-------------|
| **install_certs_macos.sh** | **CLI and pre-root:** `--help`; unknown option; invalid `--package`; no cert source; `--use-cert` + `--extract-path` conflict; `--use-cert` with missing file; non-root exit and message. **--use-cert:** valid PEM path and `--package npm`/`python`/`huggingface` (non-root → run as root); invalid PEM content rejected with "Invalid or missing PEM" when run as root (tested when passwordless sudo available). | **Post-root:** PATH/openssl, `--install-dependencies` (Homebrew); Keychain export; per-user loop; Docker credential cleanup; writing PEM and updating `.zshrc`. Requires root and/or Keychain; not run in CI. |
| **validate_install_macos.sh** | **CLI:** unknown option (exit 1); missing `--expected-subject` (exit 1). **Main paths:** default with mock `HOME` and `.zshrc`; missing PEM in `.zshrc` (exit 1); `--all-users` without root (exit 1). Covers `validate_pem`, `get_export_path`, `validate_user_config`. | Multi-cert bundle in `validate_pem`; `--all-users` as root. |

Tests are black-box (exit codes and stderr).

#### Windows tests

**test_install_certs_windows.ps1** runs automated tests for **install_certs_windows.ps1** (CLI and parameter validation; **-ExtractPath** full trust-store export; **-UseCert -Package python** sets TLS Machine vars to the supplied PEM and leaves existing `HF_HUB_*` unchanged; **-Package ruby** sets `SSL_CERT_FILE`; **-Package huggingface** adds `HF_HUB_*`; **-Package all** sets npm + TLS + Ruby + HF; when run as admin) and **validate_install_windows.ps1** (-ExpectedSubject required, env-based validation: valid PEM, missing file, invalid PEM, subject match and no-match, and system-level env when run as admin). **Run the test script as Administrator** so install script tests and system-level validate tests execute; the script uses a temp directory and an embedded PEM.

**Requirements:** Windows with PowerShell. The install and validate scripts must be in the parent of `testing/` (repo root).

```powershell
# From repo root (PowerShell on Windows, as Administrator)
powershell -NoProfile -ExecutionPolicy Bypass -File testing/test_install_certs_windows.ps1
```

From a non-Windows host you can run the tests on a Windows VM via SSH (e.g. copy the scripts and invoke the same command over `ssh jump-windows`).

Exit code 0 if all tests pass, 1 otherwise. Output shows pass/fail per test and a final count.

| Area | Covered |
|------|--------|
| **install_certs_windows.ps1** | When run as admin: script passes admin check (no "must run as Administrator" error). No cert source; invalid `-Package`; `-UseCert` and `-ExtractPath` together; `-ExtractPath` full trust-store export; `-UseCert` with nonexistent file; `-UseCert` with invalid PEM; `-UseCert` with valid PEM (no "not a file" or "Invalid PEM" error). **Packages:** `-UseCert -Package python` sets TLS-only Machine vars to the supplied PEM and does not remove pre-existing `HF_HUB_*`; `-Package ruby` sets `SSL_CERT_FILE` to the supplied PEM; `-Package huggingface` adds `HF_HUB_*`; `-Package all` sets npm + TLS + Ruby + HF, all pointing at the supplied PEM. |
| **validate_install_windows.ps1** | `-ExpectedSubject` required (exit 1 if missing); current user env (no paths → exit 0); env path to valid PEM (exit 0), missing file (exit 1), invalid PEM (exit 1); subject mismatch (exit 1, FAIL message); system-level (Machine) env when run as admin. Reads `NODE_EXTRA_CA_CERTS`, `REQUESTS_CA_BUNDLE`, and `SSL_CERT_FILE`. |

Tests are black-box (exit codes and stdout/stderr). Paths are passed to the validate script via a temp file when invoking as a child process to avoid command-line parsing issues with backslashes.

---

### Logic in detail

#### 1. Argument handling

- **--package** defaults to `all` if omitted; must be `npm`, `python`, `huggingface`, `conda`, or `all` (**all** = npm + Python TLS + Hugging Face Hub + Conda).
- **Cert source** is one of:
  - **Keychain export:** `--extract-path` set; `--use-cert` must not be set.
  - **Use file:** `--use-cert` set; `--extract-path` must not be set.
- Script exits with an error if:
  - Both `--extract-path` and `--use-cert` are used, or
  - Neither cert source is provided.

#### 2. Root and dependencies

- Script must run as root; otherwise it prints an error and suggests `sudo $0 [options]`.
- Prepends `/usr/bin` and common Homebrew paths to `PATH` so `openssl` and `security` are found.
- If `--install-dependencies` is set and `openssl` is not on `PATH`:
  - Tries Homebrew (`/opt/homebrew/bin/brew` or `/usr/local/bin/brew`).
  - Runs `brew install openssl`, then adds the new `openssl` to `PATH` and **continues** in the same run.
- If `openssl` is still missing after that (or without the flag), script exits with an error.
- If cert source is **Keychain export** (`--extract-path`), script checks that `security` is available; if not, it exits (system tool, cannot be installed).

#### 3. Certificate source

- **--use-cert:** Validates the file with `openssl x509 -noout` and uses it as the certificate for all users. No Keychain access.
- **--extract-path:**
  - Exports all trusted root CAs from `SystemRootCertificates.keychain` and `System.keychain`.
  - Writes the full bundle to each user's `package-route.pem`.

#### 4. Per-user loop

For each directory in `/Users/*` (skipping `Shared` and non-directories):

- **Cert file path:**
  - If **--use-cert:** use that path for every user.
  - If **--extract-path:** use `<homedir>/<extract-path with leading / stripped>/package-route.pem` (e.g. `/opt/certs` → `~/opt/certs/package-route.pem`, `certs` → `~/certs/package-route.pem`). Script creates the directory, writes the PEM, and `chown`s to that user.
- For each user, the script creates `~/.zshrc` if needed, then calls `add_exports_to_file` with that file and the user’s cert path. If `~/.zshrc` is a directory, it skips that user with a warning.

#### 5. Docker Hub credential cleanup

After cert and shell config updates, the script runs Docker Hub credential cleanup as the target non-root user (`SUDO_USER`, or the console user under JAMF). It uses `docker logout` when Docker is available; otherwise it skips the cleanup.

#### 6. add_exports_to_file (per user, per shell file)

For **npm** (if `--package` is `npm` or `all`):

- Ensure `NODE_USE_SYSTEM_CA=1`.
- Add or replace `NODE_EXTRA_CA_CERTS` so it points at the selected cert path.

For **Python TLS** (if `--package` is `python`, `huggingface`, or `all`):

- Ensure `UV_NATIVE_TLS=true` and `UV_SYSTEM_CERTS=true`.
- Add or replace `REQUESTS_CA_BUNDLE` so it points at the selected cert path.

For **Conda** (if `--package` is `conda` or `all`):

- Add or replace `CONDA_SSL_VERIFY` and `MAMBA_SSL_VERIFY` so they point at the selected cert path (the full Keychain export with `--extract-path`).
- Ensure `PIXI_TLS_ROOT_CERTS=system`.
- Add `SSL_CERT_FILE` pointing at the selected cert path **only if not already set** (pixi on macOS needs it; an existing value is left alone).

For **Hugging Face Hub** (if `--package` is `huggingface` or `all`):

- Ensure `HF_HUB_DISABLE_XET=1`, `HF_HUB_ETAG_TIMEOUT=86400`, `HF_HUB_DOWNLOAD_TIMEOUT=86400` (same add/replace/leave-as-is behavior via `ensure_export`). With **`python` only**, those lines are **not** added or updated; any existing exports in `.zshrc` are left unchanged (so user or prior-run values are not stripped).

---

#### Flowchart

<img src="images/flowchart.svg" width="700" alt="install_certs_macos.sh flowchart" />

---

#### Summary (macOS)

- **One run as root** (optionally with `--install-dependencies` to install openssl).
- **One cert source:** either Keychain export (`--extract-path`) or existing file (`--use-cert`).
- **Per user:** PEM at `~/<extract-path>/package-route.pem` for each user (leading `/` on `--extract-path` is stripped); env vars in `~/.zshrc` point to that path. With `--use-cert`, the same PEM path is used for every user.
- **If user already had a different env path:** script replaces it with the selected cert path.
- **Docker:** clears Docker Hub credentials for the target user if Docker is installed.

Users must open a **new terminal** (or `source ~/.zshrc`) for the new environment variables to take effect.

---

## macOS (JVM): install_certs_jvm_macos.sh

### Overview

`install_certs_jvm_macos.sh` wires a Jamf-installed JVM truststore into the JVM trust path so Maven, Gradle, sbt, and Apache Ivy traffic redirected through `package-reroute` validates correctly. **JVM trust only** — does not configure Node/npm or Python, and does not touch Docker credentials. Pair with `install_certs_macos.sh` if you need those.

Single path on macOS — there is no OS-trust fallback because macOS-specific `KeychainStore` is broken per [JDK-8321045](https://bugs.openjdk.org/browse/JDK-8321045). The script:

1. Requires `/Library/Application Support/JFrog/package-route-jvm/truststore.jks` already on disk (Jamf Packages payload installs it).
2. Writes or updates `export JAVA_TOOL_OPTIONS=…` in the target user's `~/.zshrc` so JVMs use that fixed path.

Jamf always invokes policy scripts as `script / <computerName> <user> …`. The installer ignores that prefix and any blank script parameters. Pass **no** script parameters in the policy.

Terminal and IntelliJ sessions that inherit a shell environment with that export pick up the truststore. Open a new terminal (or `source ~/.zshrc`) after install; restart the IDE if it was already running.

### Requirements

- **macOS**.
- **Root** (`sudo`) — needed to chown per-user files under `--all-users`.
- The truststore package already installed so the JKS exists at the path above.
- macOS built-ins used by the installer: `dscl` (user / home lookup), `stat` (UID-based filtering under `--all-users`).

### Options

| Option | Required | Description |
|--------|----------|-------------|
| `--all-users` | No | Iterate `/Users/*` and write the `~/.zshrc` export for every account with UID ≥ 501. Default = only `SUDO_USER` (or the GUI console user under JAMF). |
| `-h`, `--help` | — | Usage. |

### Examples

```bash
# Single user (typical: install for the developer running sudo)
sudo ./install_certs_jvm_macos.sh

# Fleet onboarding (shared Mac with multiple accounts)
sudo ./install_certs_jvm_macos.sh --all-users
```

### Validation: validate_certs_jvm_macos.sh

**`--expected-subject` is required.** Asserts:
- JKS file exists at `/Library/Application Support/JFrog/package-route-jvm/truststore.jks`.
- `keytool -list -v` shows an `Owner:` line matching the substring (case-insensitive).
- Per user, `~/.zshrc` exports `JAVA_TOOL_OPTIONS` pointing at that fixed JKS path.

```bash
./validate_certs_jvm_macos.sh --expected-subject "O=Zscaler"
sudo ./validate_certs_jvm_macos.sh --expected-subject "O=Zscaler" --all-users
```

`--all-users` requires root (other users' homes are typically `0700`). Exit code 0 if all checks pass, 1 otherwise.

### Caveats

- **New shell / IDE restart.** Users must open a new terminal (or `source ~/.zshrc`) for `JAVA_TOOL_OPTIONS` to take effect. Restart IntelliJ if it was already running.
- **Gradle Daemon caching.** Run `gradle --stop` after onboarding so the daemon re-reads `JAVA_TOOL_OPTIONS` at next start.
- **`Picked up JAVA_TOOL_OPTIONS:` banner.** Every JVM startup prints this to stderr. CI parsers that strict-match empty-stderr need to tolerate it.
- **`changeit` truststore password.** OpenJDK convention; *not* a secret. The JKS holds only public CA certificates and the password protects file integrity, not contents.
- **The packaged JKS must include public roots.** `-Djavax.net.ssl.trustStore=…` in OpenJDK *replaces* the JVM trust source — a JKS containing only the corporate CA would break every public-CA TLS handshake (Maven Central, Gradle plugin portal, Let's Encrypt-fronted mirrors). The release process that creates the bundled truststore owns including public roots plus the corporate CA before packaging.
- **`JAVA_TOOL_OPTIONS` quoting.** The install path contains spaces (`Application Support`). The JVM tokenises `JAVA_TOOL_OPTIONS` on whitespace and only honours embedded `"…"` grouping — not single quotes. The installer writes `export JAVA_TOOL_OPTIONS='-Djavax.net.ssl.trustStore="<path>" -Djavax.net.ssl.trustStorePassword="changeit"'` (outer single quotes for zsh, inner double quotes for the JVM). Nested unescaped double quotes (`export VAR="… trustStore="/path with space" …"`) make zsh fail with `not valid in this context: Support/JFrog/…`.
- **`KeychainStore` truststoreType is rejected.** Broken per JDK-8321045 — incomplete for `SystemRootCertificates.keychain`. No OS-trust fallback on macOS.
- **IntelliJ per-IDE SSL store** (`~/Library/Application Support/JetBrains/IntelliJIdea<ver>/ssl/cacerts`) is a different layer (plugin marketplace, VCS). Not configured by this script.

### Building the bundled truststore (and wrapping it in a .pkg)

`build_jvm_truststore_macos.sh` creates the JKS. Wrap it in a component package for Jamf:

```bash
./build_jvm_truststore_macos.sh --output ./package-route-truststore.jks

root="$(mktemp -d)"
mkdir -p "$root/Library/Application Support/JFrog/package-route-jvm"
cp ./package-route-truststore.jks \
  "$root/Library/Application Support/JFrog/package-route-jvm/truststore.jks"
pkgbuild --root "$root" \
  --identifier com.jfrog.package-route.jvm-truststore \
  --version 1.0 \
  ./package-route-truststore.pkg
rm -rf "$root"

# Jamf pushes the .pkg (payload lands at the JKS path). Then run the script
# with no parameters:
sudo ./install_certs_jvm_macos.sh
```

The `.pkg` payload must place `truststore.jks` at `/Library/Application Support/JFrog/package-route-jvm/truststore.jks`.

### Testing

`./testing/test_install_certs_jvm_macos.sh` runs the smoke matrix locally and on CI. Each run targets `SUDO_USER`'s per-user files, seeds a fixture JKS at the system path (as Jamf's package would), and cleans up between cases via `trap EXIT` (including the system JKS under `/Library/Application Support/JFrog/package-route-jvm`).

```bash
# Local
sudo ./testing/test_install_certs_jvm_macos.sh
```

The same matrix runs on every push and pull request via `.github/workflows/ci.yml` (`test-macos-jvm` job).

### Summary (macOS JVM)

- **One run as root** after Jamf has installed the truststore package at `/Library/Application Support/JFrog/package-route-jvm/truststore.jks`.
- Per-user `export JAVA_TOOL_OPTIONS=…` in `~/.zshrc` pointing at that fixed path.
- **Idempotent**, **re-runnable**, **JDK-version-agnostic**. New JDK installs do not require re-running the script.
- New terminal (or `source ~/.zshrc`); restart IDE if already running; `gradle --stop` for the Gradle Daemon.

---

## Linux (Debian/Ubuntu): install_certs_debian_ubuntu.sh

### Overview

`install_certs_debian_ubuntu.sh` configures **Node/npm** and/or **Python** on Debian/Ubuntu to use a custom CA certificate. It follows the same model as [`install_certs_macos.sh`](#macos-install_certs_macossh):

- Runs **only as root** (e.g. `sudo`).
- Either **copies the system CA bundle** (`/etc/ssl/certs/ca-certificates.crt`: the distribution roots plus any enterprise CAs added with `update-ca-certificates`) or **uses an existing** PEM file you provide.
- For **each user** (UID 1000-65533 with an existing home directory and a login shell), writes the PEM and sets environment variables in that user's shell rc file (`~/.zshrc` for zsh users, otherwise `~/.bashrc`).
- Clears Docker Hub credentials for the target non-root user, when Docker is installed.
- **Never modifies the system trust store.** It does not run `update-ca-certificates` and does not write `/etc/profile.d`. A `/etc/profile.d/package-route-certs.sh` left by an older version of the script is removed.

With **`--extract-path`**, each user gets **package-route.pem** under `~/<extract-path>/`, owned by that user and written as that user. With **`--use-cert`**, the install uses your PEM path as-is for every user (make it world-readable; the script warns if a user cannot read it).

> **Behaviour change:** earlier versions required `--use-cert` and installed that certificate into the system trust store. To keep a certificate in the system store, install it with `update-ca-certificates` first and run this script with `--extract-path`, which copies the resulting bundle.

Environment variables written (to the per-user PEM, or the `--use-cert` file):

- **npm:** `NODE_USE_SYSTEM_CA=1`, `NODE_EXTRA_CA_CERTS`.
- **Python TLS** (`python`, `huggingface`, `all`): `UV_NATIVE_TLS=true`, `UV_SYSTEM_CERTS=true`, `REQUESTS_CA_BUNDLE`, `SSL_CERT_FILE`.
- **Hugging Face Hub** (`huggingface`, `all`): `HF_HUB_DISABLE_XET`, `HF_HUB_ETAG_TIMEOUT`, `HF_HUB_DOWNLOAD_TIMEOUT`.

With `--package python`, existing `HF_HUB_*` or Node lines in a user's rc file are not removed.

### Requirements

- **Debian or Ubuntu** (script checks `/etc/os-release`).
- **Root** (`sudo`).
- **`openssl`**, **`getent`** and **`runuser`** (util-linux) or **`sudo`** on `PATH`.
- With `--extract-path`: a populated `/etc/ssl/certs/ca-certificates.crt` (the `ca-certificates` package).
- Optional: **Docker CLI** for Docker Hub credential-store cleanup. If Docker CLI is missing, the cleanup step is skipped.

### Options

| Option | Required | Description |
|--------|----------|-------------|
| `--extract-path <path>` | Yes* | Directory **under each user's home** where **package-route.pem** is written: `~/<path with leading / stripped>/package-route.pem` (e.g. `opt/certs` → `~/opt/certs/...`). Must not contain `..`. |
| `--use-cert <path>` | Yes* | Use this existing PEM file instead of copying the system bundle. Relative paths are made absolute. Cannot be used with `--extract-path`. |
| `--package npm\|python\|huggingface\|conda\|all` | No (default: **all**) | **npm** (Node only), **python** (Python TLS, no Hugging Face vars), **huggingface** (Python TLS + `HF_HUB_*`), **conda** (conda, micromamba/mamba 2.x, pixi), **all**. |
| `-h`, `--help` | — | Usage. |

\* Use **either** `--extract-path` **or** `--use-cert`, not both and not neither. Paths must not contain `"`, `$`, backticks, backslashes or newlines, because they are written inside double quotes in the rc files.

### Examples

```bash
sudo ./install_certs_debian_ubuntu.sh --extract-path certs
sudo ./install_certs_debian_ubuntu.sh --package npm --extract-path /opt/certs
sudo ./install_certs_debian_ubuntu.sh --package huggingface --extract-path certs
sudo ./install_certs_debian_ubuntu.sh --package conda --extract-path certs
sudo ./install_certs_debian_ubuntu.sh --use-cert /opt/certs/company-ca.pem
```

### Validation: validate_certs_debian_ubuntu.sh

**`--expected-subject` is required.** For the current user (or every configured user with **`--all-users`**, root only), across `~/.bashrc` and `~/.zshrc`, it checks that:

- at least one certificate env var is exported;
- `NODE_EXTRA_CA_CERTS` comes with `NODE_USE_SYSTEM_CA=1`;
- `REQUESTS_CA_BUNDLE` / `SSL_CERT_FILE` come together with `UV_NATIVE_TLS=true` and `UV_SYSTEM_CERTS=true`;
- `HF_HUB_DISABLE_XET` comes with `HF_HUB_ETAG_TIMEOUT` and `HF_HUB_DOWNLOAD_TIMEOUT`;
- every `NODE_EXTRA_CA_CERTS`, `REQUESTS_CA_BUNDLE`, `SSL_CERT_FILE`, `CONDA_SSL_VERIFY` and `MAMBA_SSL_VERIFY` path is a valid PEM containing a cert whose subject matches `--expected-subject` (case-insensitive substring; spaces around `=` are ignored, so `O=Example` matches OpenSSL 3's `O = Example`).

```bash
./validate_certs_debian_ubuntu.sh --expected-subject "O=Example"
sudo ./validate_certs_debian_ubuntu.sh --all-users --expected-subject "O=Example"
```

Exit code: 0 if all checks pass, 1 if any check fails.

### Testing

`./testing/test_install_certs_debian_ubuntu.sh` runs the install and validate scripts in Docker containers (Ubuntu 22.04 and Debian 12). `./testing/test_install_certs_rhel.sh` does the same for the RHEL script on UBI 9 and Amazon Linux 2023. Both are wrappers around `./testing/test_install_certs_linux.sh [debian|rhel|all]`, which runs everything (default `all`). It needs Docker and no root on the host. It creates a lab CA and several users, then covers argument handling, per-user export, `--package` selection, idempotent re-install, stale-value replacement, symlinked rc files, `--use-cert`, the legacy `profile.d` cleanup, and the validators (success, subject mismatch and each broken-config case). Behind a TLS-intercepting proxy, set `LINUX_TEST_APT_OPTS='-o Acquire::https::Verify-Peer=false'` for local runs.

---

## Linux (RHEL family): install_certs_rhel.sh

### Overview

`install_certs_rhel.sh` is the RHEL-family twin of `install_certs_debian_ubuntu.sh` for **Node/npm** and **Python**: RHEL, CentOS, Fedora, Rocky, AlmaLinux, Oracle Linux and Amazon Linux. It has the same options, per-user behaviour, environment variables and Docker Hub cleanup, with two differences:

- The system CA bundle it copies for `--extract-path` is `/etc/pki/tls/certs/ca-bundle.crt` (falling back to `/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem`), which `update-ca-trust` generates from the distribution roots plus anchors in `/etc/pki/ca-trust/source/anchors/`.
- There is no legacy `profile.d` cleanup, because this script never shipped one.

It never modifies the system trust store. For **JVM** clients on RHEL (Maven, Gradle, sbt, Ivy) use [`install_certs_jvm_rhel.sh`](#rhel-jvm-install_certs_jvm_rhelsh) instead.

### Requirements

- **RHEL-family Linux** (script checks `ID` / `ID_LIKE` in `/etc/os-release`).
- **Root** (`sudo`).
- **`openssl`**, **`getent`** and **`runuser`** (util-linux) or **`sudo`** on `PATH`. Minimal container images such as Amazon Linux 2023 may need `dnf install util-linux`.
- With `--extract-path`: a populated system CA bundle (the `ca-certificates` package).
- Optional: **Docker CLI** for Docker Hub credential-store cleanup.

### Options and examples

Options are identical to those of `install_certs_debian_ubuntu.sh` (see the Debian/Ubuntu section above): `--extract-path` or `--use-cert` (exactly one), `--package npm|python|huggingface|all`, and `--help`.

```bash
sudo ./install_certs_rhel.sh --extract-path certs
sudo ./install_certs_rhel.sh --package python --extract-path /opt/certs
sudo ./install_certs_rhel.sh --use-cert /opt/certs/company-ca.pem
```

### Validation: validate_certs_rhel.sh

Same checks and options as `validate_certs_debian_ubuntu.sh`; only the OS hint differs.

```bash
./validate_certs_rhel.sh --expected-subject "O=Example"
sudo ./validate_certs_rhel.sh --all-users --expected-subject "O=Example"
```

### Testing

```bash
./testing/test_install_certs_rhel.sh
```

Runs `install_certs_rhel.sh` and `validate_certs_rhel.sh` in Docker on UBI 9 and Amazon Linux 2023 (the host needs Docker, not root). It runs the same scenarios as the Debian/Ubuntu test, plus checks specific to this script:

- The other family's installer (`install_certs_debian_ubuntu.sh`) refuses to run on RHEL.
- The PEM falls back to `/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem` when `/etc/pki/tls/certs/ca-bundle.crt` is missing.
- With no system bundle at all, `--extract-path` fails with a clear message and writes nothing, while `--use-cert` still works.
- A CA added with `update-ca-trust` ends up in the exported PEM (checked with `openssl verify`).
- The install completes when `loginctl` fails and `SUDO_USER` is unset, because Docker cleanup is best effort.

---

## Linux (JVM): install_certs_jvm_linux.sh

### Overview

`install_certs_jvm_linux.sh` copies a local JVM truststore into the JVM trust path so Maven, Gradle, sbt, and Apache Ivy traffic redirected through `package-reroute` validates correctly. **JVM trust only** — does not configure Node/npm or Python, and does not touch Docker credentials. Pair with `install_certs_debian_ubuntu.sh` if you need the Node/Python flows or Docker Hub credential cleanup.

This generic Linux script always uses the JKS + `JAVA_TOOL_OPTIONS` recipe:

1. Copies `--use-truststore` into `/etc/ssl/package-route-jvm/truststore.jks`.
2. Writes `JAVA_TOOL_OPTIONS` to `/etc/environment` pointing at that fixed path.
3. Updates the invoking developer user's `.bashrc` or `.zshrc` when a non-root user can be determined.

RHEL-family hosts that intentionally use Red Hat OpenJDK system trust should use `install_certs_jvm_rhel.sh` instead.

### Building the bundled truststore

`build_jvm_truststore_linux.sh` creates the JKS that IT places on the host. It imports certificates from the host Linux system CA bundle into a JKS. Enterprise CAs already present there (e.g. Zscaler after OS trust install) are included automatically.

```bash
./build_jvm_truststore_linux.sh --output ./package-route-truststore.jks
sudo ./install_certs_jvm_linux.sh --use-truststore ./package-route-truststore.jks
```

If the host uses a non-standard CA bundle path, pass `--system-bundle <path>`.

### Requirements

- **Linux**.
- **Root** (`sudo`).
- A JVM truststore readable with password `changeit`.

### Options

| Option | Required | Description |
|--------|----------|-------------|
| `--use-truststore <path>` | **Yes** | Path to an existing JVM truststore (JKS/PKCS12-compatible). Copied into `/etc/ssl/package-route-jvm/truststore.jks`, then referenced by `JAVA_TOOL_OPTIONS`. Must be readable by JVMs with password `changeit`. |
| `-h`, `--help` | — | Usage. |

### Examples

```bash
sudo ./install_certs_jvm_linux.sh --use-truststore /tmp/package-route-truststore.jks
```

### Validation: validate_certs_jvm_linux.sh

**`--expected-subject` is required.** The validator asserts the fixed-path JKS contains a cert with the expected subject, `/etc/environment` points at `/etc/ssl/package-route-jvm/truststore.jks`, and the relevant shell rc files are wired. `--all-users` iterates `/home/*` and requires root.

```bash
./validate_certs_jvm_linux.sh --expected-subject "O=Zscaler"
sudo ./validate_certs_jvm_linux.sh --expected-subject "O=Zscaler" --all-users
```

Exit code 0 if all checks pass, 1 otherwise. Missing `JAVA_TOOL_OPTIONS` in a user rc file is a **warning** (not a failure) — `/etc/environment` is the authoritative source for system-wide config. Missing `keytool` while a keystore exists is a **failure** because the validator cannot verify the core invariant.

### Caveats

- **`/etc/environment` activation.** GUI-launched apps (IntelliJ from the GNOME/KDE launcher) inherit `/etc/environment` via the session manager at login. Existing sessions need a logoff/login to pick up the new env var. The script updates the SUDO_USER's `.bashrc`/`.zshrc` so the current shell session has it without re-login.
- **Gradle Daemon caching.** A Gradle Daemon started before the env var was set still uses its captured environment. Run `gradle --stop` after onboarding.
- **`Picked up JAVA_TOOL_OPTIONS:` banner.** Every JVM prints this to stderr at startup. CI log parsers that strict-match empty-stderr need to tolerate it.
- **The supplied JKS must include public roots.** `-Djavax.net.ssl.trustStore=…` in OpenJDK *replaces* the JVM trust source — a JKS containing only the corporate CA would break every public-CA TLS handshake (Maven Central, Gradle plugin portal, Let's Encrypt-fronted mirrors). The release process that creates the bundled truststore owns including public roots plus the corporate CA before install.
- **Container-internal JDKs.** Maven/Gradle running inside Docker on a developer machine need the CA wired into the container image — host-side install does not propagate. Use a `RUN` step in the Dockerfile or pass `JAVA_TOOL_OPTIONS` via `docker run -e`.
- **`MAVEN_OPTS` clobbering.** If your shell or `~/.mavenrc` sets `MAVEN_OPTS`, those args land AFTER `JAVA_TOOL_OPTIONS` and can override the trust store flags. If `mvn` fails TLS after install, check `env | grep -E '^(JAVA_TOOL_OPTIONS|MAVEN_OPTS)='`.
- **IntelliJ per-IDE SSL store.** `~/.config/JetBrains/<IDE>/ssl/cacerts` is a separate trust store used by the IDE for the plugin marketplace and VCS integration — NOT by Maven/Gradle runs spawned from IntelliJ.

---

## RHEL (JVM): install_certs_jvm_rhel.sh

### Overview

`install_certs_jvm_rhel.sh` is for RHEL/Fedora/CentOS/Rocky/Alma/Amazon-Linux hosts where Java trust follows the system trust generated by `update-ca-trust`.

It installs a PEM anchor into `/etc/pki/ca-trust/source/anchors/<cert-name>.crt` and runs `update-ca-trust extract`. It does **not** write `JAVA_TOOL_OPTIONS`.

### Requirements

- **RHEL-family Linux**.
- **Root** (`sudo`).
- **`openssl`** and **`update-ca-trust`** on `PATH`.
- **`keytool`** is optional for install-time verification; the validator requires it to inspect Java cacerts.

### Options

| Option | Required | Description |
|--------|----------|-------------|
| `--use-cert <path>` | **Yes** | Path to an existing PEM/CRT certificate file. Validated: parseable X.509, not expired, and `CA:TRUE` in basicConstraints. |
| `--cert-name <name>` | No (default: `package-route-custom-ca`) | Base name for `/etc/pki/ca-trust/source/anchors/<name>.crt`. Must match `[A-Za-z0-9._-]+`. |
| `-h`, `--help` | — | Usage. |

### Examples

```bash
sudo ./install_certs_jvm_rhel.sh --use-cert /tmp/ZscalerRoot0.pem
sudo ./install_certs_jvm_rhel.sh --use-cert /tmp/ZscalerRoot0.pem --cert-name zscaler-root
```

### Validation: validate_certs_jvm_rhel.sh

```bash
./validate_certs_jvm_rhel.sh --expected-subject "O=Zscaler"
./validate_certs_jvm_rhel.sh --expected-subject "O=Zscaler" --cert-name zscaler-root
```

The validator checks the installed anchor PEM and `/etc/pki/ca-trust/extracted/java/cacerts`.

### Testing

`./testing/test_install_certs_jvm_linux.sh` runs the Docker smoke matrix across generic Linux and RHEL flows. Each container builds a lab CA; generic Linux tests build a bundled truststore fixture, while the RHEL test exercises the PEM/update-ca-trust path.

```bash
# From repo root (any host with Docker)
./testing/test_install_certs_jvm_linux.sh
```

Exit code 0 if all containers pass, 1 if any test fails.

The same matrix runs on every push and pull request via `.github/workflows/ci.yml` (`test-linux-jvm` job).

### Summary (Linux JVM)

- Use `install_certs_jvm_linux.sh` to copy a bundled JKS from `--use-truststore` into `/etc/ssl/package-route-jvm/` and wire `JAVA_TOOL_OPTIONS`.
- Use `install_certs_jvm_rhel.sh` for RHEL-family `update-ca-trust`.
- Use `build_jvm_truststore_linux.sh` only for the generic bundled-JKS flow; RHEL uses the PEM directly.
- Linux JVM scripts are self-contained; there is no shared `_jvm_linux_paths.sh`.
- Users of the generic flow must open a new login shell (or `source /etc/environment`) for env changes to take effect. `gradle --stop` refreshes the Gradle Daemon.

---

## Windows: install_certs_windows.ps1

### Overview

`install_certs_windows.ps1` configures **Node/npm**, **Python**, and/or **Ruby** on Windows to use trusted CAs for redirect-proxy / corporate TLS flows. **It must be run as Administrator (or SYSTEM);** the script exits with an error otherwise.

Behavior matches **install_certs_macos.sh** (full trust-store PEM export, or use an existing PEM):

- With **-ExtractPath:** exports **all certificates** from Windows trust stores into **package-route.pem** per user under each profile (`~/<ExtractPath>/package-route.pem`). Stores exported: **Trusted Root** (`LocalMachine\Root`, `CurrentUser\Root`), **Third-Party Root** (`LocalMachine\AuthRoot`), and **Intermediate** (`LocalMachine\CA`, `CurrentUser\CA`). Includes enterprise roots/intermediates (e.g. NetSkope) plus public CAs. Sets **User**-level env vars in the registry for each user. Does **not** modify System (Machine) cert env vars.
- With **-UseCert:** points all cert env vars at your existing PEM file (no store export, no separate bundle). Sets **Machine**-level env vars when run as admin and **removes** overlapping **User**-level cert vars so Machine settings apply (User wins over Machine on Windows).

**Env vars set (same PEM path for all packages in each mode):**

| Package | Variables |
|---------|-----------|
| **npm** | `NODE_USE_SYSTEM_CA`, `NODE_EXTRA_CA_CERTS` |
| **python** / **huggingface** / **all** | `UV_NATIVE_TLS`, `UV_SYSTEM_CERTS`, `REQUESTS_CA_BUNDLE`, `SSL_CERT_FILE` |
| **ruby** / **all** | `SSL_CERT_FILE` |
| **conda** / **all** | `CONDA_SSL_VERIFY`, `MAMBA_SSL_VERIFY`, `MAMBA_SSL_NO_REVOKE`, `PIXI_TLS_ROOT_CERTS` |
| **huggingface** / **all** | `HF_HUB_DISABLE_XET`, `HF_HUB_ETAG_TIMEOUT`, `HF_HUB_DOWNLOAD_TIMEOUT` |

Clears Docker Hub credentials for the current PowerShell user. When running as `SYSTEM`, this cleanup is skipped with a warning because it must run in the user's Windows session.

### Requirements

- **Windows** with PowerShell.
- **Run as Administrator** (or SYSTEM). The script checks and exits with an error if not elevated.
- When using **-ExtractPath:** at least one certificate must exist in the exported trust stores.
- Optional: **Docker Desktop / Docker CLI** for Docker Hub credential-store cleanup. If Docker CLI is missing, the cleanup step is skipped.

### How to use

Run from a directory that contains the script (or use full path):

```powershell
powershell -ExecutionPolicy Bypass -File install_certs_windows.ps1 -Package all -ExtractPath certs\jfrog
# Or use an existing PEM:
powershell -ExecutionPolicy Bypass -File install_certs_windows.ps1 -Package all -UseCert C:\path\to\ca.pem
```

| Parameter | Required | Description |
|-----------|----------|-------------|
| `-Package` | No (default: **all**) | `npm`, `python`, `huggingface`, `ruby`, `conda`, or `all` (all = npm + Python TLS + Ruby + Hugging Face Hub + Conda). |
| `-ExtractPath` | Yes* | Directory under each user's profile for **package-route.pem** (rooted paths are normalized to a folder under the profile, same idea as macOS). Full trust-store export. Cannot be used with `-UseCert`. |
| `-UseCert` | Yes* | Path to an existing PEM file. Cannot be used with `-ExtractPath`. |

\* Use **either** `-ExtractPath` **or** `-UseCert` (exactly one).

### Examples

**Extract trust store and configure all users (run as admin):**

```powershell
.\install_certs_windows.ps1 -Package all -ExtractPath certs\jfrog
```

**Use an existing PEM (Machine-level env; User-level cert vars are removed):**

```powershell
.\install_certs_windows.ps1 -Package all -UseCert C:\Users\Administrator\other-ca\company-ca.pem
```

**Only npm:**

```powershell
.\install_certs_windows.ps1 -Package npm -ExtractPath certs\jfrog
```

### Summary (Windows)

- **Admin required.** The script must be run as Administrator (or SYSTEM).
- **Cert source:** either full store export (`-ExtractPath`) or file (`-UseCert`).
- **Extract path:** per-user **package-route.pem** (multi-cert bundle) and **User**-level env per `-Package`. System (Machine) cert env vars are **not** set or cleared.
- **UseCert:** all cert env vars point at the supplied PEM; **Machine**-level env when run as admin; **`python`** does not set `HF_HUB_*` and does **not** clear pre-existing `HF_HUB_*` on the target scope. User-level cert vars are **removed** so Machine applies.
- **Docker:** clears Docker Hub credentials for the current PowerShell user. Run the script in the user's session for this step; `SYSTEM` cannot clean up the user's Docker credential store.

Users must start a **new terminal** for env changes to take effect.

After install, verify with **validate_install_windows.ps1 -ExpectedSubject** (see below) to confirm your enterprise CA subject appears in the bundle.

---

### Windows: validate_install_windows.ps1

**validate_install_windows.ps1** checks that the certificate installation is valid: PEM file(s) exist and are valid (same validation as the install script). **`-ExpectedSubject` is required** for every invocation. It does **not** require admin unless you use `-AllUsers`.

| Parameter | Description |
|-----------|-------------|
| `-ExpectedSubject <pattern>` | **Required.** At least one cert in each PEM file (bundle) must have a subject matching `<pattern>` (case-insensitive). |
| *(default scope)* | Read `NODE_EXTRA_CA_CERTS`, `REQUESTS_CA_BUNDLE`, `SSL_CERT_FILE`, `CONDA_SSL_VERIFY` and `MAMBA_SSL_VERIFY` from the current user's environment (User then Machine), then validate each referenced PEM file. |
| `-AllUsers` | **(Admin only.)** For each user in `C:\Users\*`, read their User registry env, resolve cert paths, and validate each PEM. |

**Exit code:** 0 if all checks passed, 1 if any check failed.

Use a substring from your CA subject as `<ca-subject-pattern>` (find it with `openssl x509 -in <pem> -noout -subject`).

```powershell
# After install: validate current user's env and cert path(s)
.\validate_install_windows.ps1 -ExpectedSubject "<ca-subject-pattern>"

# Validate every user's config (run as Administrator)
.\validate_install_windows.ps1 -ExpectedSubject "<ca-subject-pattern>" -AllUsers
```

---

## Windows (JVM): install_certs_jvm_windows.ps1

### Overview

`install_certs_jvm_windows.ps1` copies a local JVM truststore into the JVM trust path on Windows so Maven, Gradle, sbt, and Apache Ivy traffic redirected through `package-reroute` validates correctly. **JVM trust only** — does not configure Node/npm or Python, and does not touch Docker credentials. Pair with `install_certs_windows.ps1` if you need those.

Single path on Windows — there is no OS-trust fallback. `-Djavax.net.ssl.trustStoreType=Windows-ROOT` was historically broken under Gradle ([gradle/gradle#6584](https://github.com/gradle/gradle/issues/6584), fixed in Gradle 8.3) and remains less uniform than the JKS recipe across our supported toolchains. The script:

1. Copies `-UseTruststore` into `%LOCALAPPDATA%\JFrog\package-route-jvm\truststore.jks`.
2. Sets `JAVA_TOOL_OPTIONS` at **User** scope via `[Environment]::SetEnvironmentVariable(…, 'User')`, which writes `HKCU\Environment` and broadcasts `WM_SETTINGCHANGE`. New JVM processes started after the broadcast inherit the env var; daemons and long-running IDEs need a fresh session.

**No Administrator required** — the User scope writes to `HKCU\Environment` without elevation.

### Requirements

- **Windows** with PowerShell 5.1+.

### Parameters

| Parameter | Required | Description |
|-----------|----------|-------------|
| `-UseTruststore <path>` | **Yes** | Path to an existing JVM truststore (JKS/PKCS12-compatible). Copied into `%LOCALAPPDATA%\JFrog\package-route-jvm\truststore.jks`, then referenced by `JAVA_TOOL_OPTIONS`. Must be readable by JVMs with password `changeit`. |

No `-AllUsers` (User-scope env var is per-user by construction; each developer runs the installer in their own session). No `-Mode` — we ship only the JKS + `JAVA_TOOL_OPTIONS` recipe; see Caveats for why Windows-ROOT is not exposed.

### Examples

```powershell
# Single user
powershell -ExecutionPolicy Bypass -File install_certs_jvm_windows.ps1 `
  -UseTruststore C:\tmp\package-route-truststore.jks
```

### Validation: validate_certs_jvm_windows.ps1

**`-ExpectedSubject` is required.** Asserts:
- JKS file exists at `%LOCALAPPDATA%\JFrog\package-route-jvm\truststore.jks`.
- `keytool -list -v` shows an `Owner:` line matching the substring (case-insensitive).
- `[Environment]::GetEnvironmentVariable('JAVA_TOOL_OPTIONS', 'User')` returns a value referencing that fixed JKS path.

```powershell
powershell -ExecutionPolicy Bypass -File validate_certs_jvm_windows.ps1 `
  -ExpectedSubject "O=Zscaler"
```

Exit code 0 if all checks pass, 1 otherwise. Result line is qualified with a count of any non-fatal warnings.

### Building the bundled truststore

`build_jvm_truststore_windows.ps1` creates the JKS that IT places on the machine. It imports Windows `LocalMachine\Root` certificates into a JKS. Enterprise CAs already present there (e.g. Zscaler via ZCC) are included automatically.

```powershell
powershell -ExecutionPolicy Bypass -File .\build_jvm_truststore_windows.ps1 `
  -Output C:\tmp\package-route-truststore.jks

powershell -ExecutionPolicy Bypass -File .\install_certs_jvm_windows.ps1 `
  -UseTruststore C:\tmp\package-route-truststore.jks
```

### Caveats

- **New sessions only.** `WM_SETTINGCHANGE` reaches Explorer and a few shells but most JVM-launching processes (Gradle Daemon, IntelliJ, Maven via the wrapper) cache their environment at startup. Open a new PowerShell/cmd or log off/on after install.
- **Gradle Daemon caching.** Run `gradle --stop` after onboarding so the daemon re-reads `JAVA_TOOL_OPTIONS` at next start.
- **`Picked up JAVA_TOOL_OPTIONS:` banner.** Every JVM startup prints this to stderr. CI parsers that strict-match empty-stderr need to tolerate it.
- **`changeit` truststore password.** OpenJDK convention; *not* a secret. The JKS holds only public CA certificates and the password protects file integrity, not contents.
- **The supplied JKS must include public roots.** `-Djavax.net.ssl.trustStore=…` in OpenJDK *replaces* the JVM trust source — a JKS containing only the corporate CA would break every public-CA TLS handshake (Maven Central, Gradle plugin portal, Let's Encrypt-fronted mirrors). The release process that creates the bundled truststore owns including public roots plus the corporate CA before install.
- **Windows-ROOT trustStoreType is excluded by design.** `-Djavax.net.ssl.trustStoreType=Windows-ROOT` would point JVMs at the system Trusted Root store directly. The Gradle Daemon stale-snapshot bug that historically made this unsafe (gradle/gradle#6584) was fixed in Gradle 8.3 via [gradle/gradle#25106](https://github.com/gradle/gradle/pull/25106), but we still ship only the JKS+`JAVA_TOOL_OPTIONS` recipe so that (a) the trust source is uniform across Linux/macOS/Windows, and (b) developers on Gradle < 8.3 are not silently affected. A future ticket could add a `-TrustStoreType Windows-ROOT` flag for organisations standardised on Gradle ≥ 8.3.
- **Machine scope is excluded.** v1 is User-scope only. Fleet/Intune rollouts that need `HKLM\Environment` should re-run the script per user via a logon script or use a future `-Scope Machine` flag (separate ticket).
- **`%USERPROFILE%\.gradle\jdks\`** is Gradle's auto-provisioned JDK location. It's covered for free because `JAVA_TOOL_OPTIONS` is read by *every* JVM the user launches, regardless of where the JDK came from — subject to the Gradle Daemon caveat above (the daemon caches its environment at startup, so a newly-provisioned toolchain JDK only picks up `JAVA_TOOL_OPTIONS` after `gradle --stop`).

### Testing

`./testing/test_install_certs_jvm_windows.ps1` runs the smoke matrix on `windows-latest` in CI and locally. Each run targets the current user's `HKCU` and `%LOCALAPPDATA%\JFrog\package-route-jvm` and cleans up via try/finally.

```powershell
powershell -ExecutionPolicy Bypass -File testing\test_install_certs_jvm_windows.ps1
```

The same matrix runs on every push and pull request via `.github/workflows/ci.yml` (`test-windows-jvm` job).

### Summary (Windows JVM)

- **No Administrator required.** Copy `-UseTruststore` into `%LOCALAPPDATA%\JFrog\package-route-jvm\truststore.jks`.
- User-scope `JAVA_TOOL_OPTIONS` in `HKCU\Environment`, broadcast via `WM_SETTINGCHANGE`.
- **Idempotent**, **re-runnable**, **JDK-version-agnostic** across currently-supported JDKs (JKS format is still read by JDK 8–25; a future JDK that drops JKS support would require an installer-side format bump). New JDK installs do not require re-running the script.
- New sessions for activation; `gradle --stop` for the Gradle Daemon.

---

## Continuous integration

On **push** and **pull request** to `main` or `master`, GitHub Actions runs:

| Job | Runner | Command |
|-----|--------|---------|
| Test (macOS) | `macos-latest` | `sudo ./testing/test_install_certs_macos.sh` |
| Test (macOS JVM) | `macos-latest` | `sudo ./testing/test_install_certs_jvm_macos.sh` |
| Test (Windows) | `windows-latest` | `./testing/test_install_certs_windows.ps1` (PowerShell) |
| Test (Windows JVM) | `windows-latest` | `./testing/test_install_certs_jvm_windows.ps1` (PowerShell) |
| Test (Linux Debian/Ubuntu) | `ubuntu-latest` | `./testing/test_install_certs_debian_ubuntu.sh` (Docker: Ubuntu 22.04, Debian 12; install + validate) |
| Test (Linux RHEL) | `ubuntu-latest` | `./testing/test_install_certs_rhel.sh` (Docker: UBI 9, Amazon Linux 2023; install + validate) |
| Test (Linux JVM) | `ubuntu-latest` | `./testing/test_install_certs_jvm_linux.sh` |

Every job installs with the script under test and then runs the matching validator, so a validator that stops matching an installer fails CI.
