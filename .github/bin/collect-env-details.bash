#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Kaptain contributors (Fred Cooke)
#
# collect-env-details.bash - Capture host details to a `details` file
# that goes alongside the raw timings, so a result is reproducible /
# attributable to the machine it ran on.
#
# Usage:
#   collect-env-details.bash <details-file> <substitute-script> <token-delimiter-style>
set -euo pipefail

DETAILS_FILE="${1:?details-file required}"
SUBSTITUTE_SCRIPT="${2:?substitute-script required}"
TOKEN_DELIMITER_STYLE="${3:?token-delimiter-style required}"

mkdir -p "$(dirname "${DETAILS_FILE}")"

tool_info() {
  local cmd="${1}" path version
  if ! command -v "${cmd}" > /dev/null 2>&1; then
    echo "  ${cmd}: NOT FOUND"
    return
  fi
  path="$(command -v "${cmd}")"

  # printf, [, etc are bash builtins - "path" is just the name.
  # Skip the version probe for them.
  if [[ "${path}" != /* ]]; then
    echo "  ${cmd}: <bash builtin>"
    return
  fi

  # Try --version (GNU). Discard stderr so BSD's "illegal option"
  # messages do not leak. The first non-empty line is the signature.
  version="$("${path}" --version 2>/dev/null | head -n 1 || true)"
  if [[ -z "${version}" ]]; then
    # macOS / BSD: no --version. The path itself tells us the flavour.
    if [[ "${path}" == /usr/bin/* || "${path}" == /bin/* ]]; then
      version="(BSD, no --version)"
    else
      version="(no --version output)"
    fi
  fi
  echo "  ${cmd}: ${path}"
  echo "    ${version}"
}

cpu_info() {
  if [[ "$(uname -s)" == "Darwin" ]]; then
    local brand p l
    brand=$(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo "(unknown)")
    p=$(sysctl -n hw.physicalcpu 2>/dev/null || echo "?")
    l=$(sysctl -n hw.logicalcpu 2>/dev/null || echo "?")
    echo "  model: ${brand}"
    echo "  cores: ${p} physical / ${l} logical"
  elif [[ -r /proc/cpuinfo ]]; then
    local model logical
    model=$(awk -F: '/^model name/ { sub(/^ /, "", $2); print $2; exit }' /proc/cpuinfo)
    logical=$(grep -c '^processor' /proc/cpuinfo)
    echo "  model: ${model}"
    echo "  cores: ${logical} logical"
  else
    echo "  (unknown platform)"
  fi
}

{
  echo "# Substitution benchmark host details"
  echo ""
  echo "captured-at:        $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "bash:               ${BASH_VERSION}"
  echo "uname:              $(uname -srm)"
  echo "os:                 $(uname -s)"
  echo "arch:               $(uname -m)"
  echo "host:               $(uname -n)"
  echo "token-style:        ${TOKEN_DELIMITER_STYLE}"
  echo "substitute-script:  ${SUBSTITUTE_SCRIPT}"
  echo ""
  echo "## CPU"
  cpu_info
  echo ""
  echo "## Tools used by substitute-tokens-from-dir"
  for cmd in find sort tr cmp cat printf; do
    tool_info "${cmd}"
  done
} > "${DETAILS_FILE}"

echo "wrote ${DETAILS_FILE}"
