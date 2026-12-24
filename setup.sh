#!/bin/bash
# Prepare a fresh Ubuntu machine (as root): install packages, download build inputs to /opt/munch.
# The cloud environment's setup script runs this before a session starts.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq || true
apt-get install -y -qq git make curl python3 flex bison bc cpio libssl-dev libelf-dev >/dev/null
mkdir -p /opt/munch
"$(dirname "$0")/build.sh" --fetch
