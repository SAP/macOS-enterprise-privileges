#!/usr/bin/env bash

set -e

OS_NAME="$(uname -s)"
OS_VERSION="$(uname -r)"

echo "Codespace OS: ${OS_NAME} (${OS_VERSION})"

if [[ "${OS_NAME}" != "Darwin" ]]; then
  echo "WARNING: This repository targets macOS, but Codespaces run Linux."
  echo "Source and scripts can be inspected here, but Xcode/macOS builds must run on a Mac."
fi
