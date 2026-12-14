#!/usr/bin/env bash
# (c) JFrog Ltd. (2026)
# Tests for install_certs_debian_ubuntu.sh and validate_certs_debian_ubuntu.sh on Ubuntu 22.04 and Debian 12.
# Needs Docker. Same scenarios and fixtures as test_install_certs_linux.sh, restricted to Debian/Ubuntu.
exec "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test_install_certs_linux.sh" debian
