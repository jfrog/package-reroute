#!/usr/bin/env bash
# (c) JFrog Ltd. (2026)
# Tests for install_certs_rhel.sh and validate_certs_rhel.sh on RHEL (UBI 9) and Amazon Linux 2023.
# Needs Docker. Same scenarios and fixtures as test_install_certs_linux.sh, restricted to the RHEL family.
exec "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test_install_certs_linux.sh" rhel
