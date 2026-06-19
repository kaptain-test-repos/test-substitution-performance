#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Kaptain contributors (Fred Cooke)
#
# regenerate-dataset.bash - Recreate the benchmark dataset from scratch
#
# Deterministically generates the synthetic manifests and tokens used by
# the substitution benchmark. Run this when you want to change the dataset
# size or shape, then commit the regenerated files alongside the script.
#
# Usage:
#   .github/bin/regenerate-dataset.bash
#
# Knobs (env vars):
#   TOKEN_COUNT       - number of token files (default 40)
#   MANIFEST_COUNT    - number of manifest files (default 30)
#   TOKEN_PREFIX      - prefix for token names (default OMG_WTF_)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
MANIFESTS_DIR="${REPO_ROOT}/src/test/manifests"
TOKENS_DIR="${REPO_ROOT}/src/test/tokens"

TOKEN_COUNT="${TOKEN_COUNT:-40}"
MANIFEST_COUNT="${MANIFEST_COUNT:-30}"
TOKEN_PREFIX="${TOKEN_PREFIX:-TEST_SUBSTITUTION_}"

rm -rf "${MANIFESTS_DIR}" "${TOKENS_DIR}"
mkdir -p "${MANIFESTS_DIR}" "${TOKENS_DIR}"

# Build the list of token names: OMG_WTF_T01 .. OMG_WTF_T40
token_names=()
i=1
while [[ ${i} -le ${TOKEN_COUNT} ]]; do
  printf -v name '%sT%02d' "${TOKEN_PREFIX}" "${i}"
  token_names+=("${name}")
  i=$((i + 1))
done

# Write token files. Mix short single-line values with a few longer
# multi-line ones so the trailing-newline handling code paths get touched.
i=0
for name in "${token_names[@]}"; do
  case $((i % 7)) in
    0) value="value-${i}" ;;
    1) value="ns-${i}" ;;
    2) value="my-registry.example.com/namespace/image:${i}.0.0" ;;
    3) value="${i}" ;;
    4) value="true" ;;
    5) value=$'line1\nline2\nline3' ;;
    6) value="prefix.${i}.suffix" ;;
  esac
  printf '%s\n' "${value}" > "${TOKENS_DIR}/${name}"
  i=$((i + 1))
done

# Write manifest files. Each manifest references several tokens drawn
# from the pool, in a yaml-ish layout. Some files are deliberately small
# (one or two tokens) and some are larger.
i=1
while [[ ${i} -le ${MANIFEST_COUNT} ]]; do
  printf -v fname '%02d-resource.yaml' "${i}"
  out="${MANIFESTS_DIR}/${fname}"

  # Choose how many tokens this manifest references (3..12)
  refs=$(( (i % 10) + 3 ))

  {
    echo "---"
    echo "apiVersion: apps/v1"
    echo "kind: Deployment"
    echo "metadata:"
    printf '  name: app-${%sT%02d}-%02d\n' "${TOKEN_PREFIX}" $(( (i % TOKEN_COUNT) + 1 )) "${i}"
    printf '  namespace: ${%sT%02d}\n' "${TOKEN_PREFIX}" $(( ((i + 1) % TOKEN_COUNT) + 1 ))
    echo "  labels:"
    j=0
    while [[ ${j} -lt ${refs} ]]; do
      printf '    label-%02d: "${%sT%02d}"\n' "${j}" "${TOKEN_PREFIX}" $(( ((i + j * 3) % TOKEN_COUNT) + 1 ))
      j=$((j + 1))
    done
    echo "spec:"
    printf '  replicas: ${%sT%02d}\n' "${TOKEN_PREFIX}" $(( ((i + 5) % TOKEN_COUNT) + 1 ))
    echo "  template:"
    echo "    spec:"
    echo "      containers:"
    echo "        - name: main"
    printf '          image: ${%sT%02d}\n' "${TOKEN_PREFIX}" $(( ((i + 2) % TOKEN_COUNT) + 1 ))
    echo "          env:"
    j=0
    while [[ ${j} -lt ${refs} ]]; do
      printf '            - name: VAR_%02d\n' "${j}"
      printf '              value: "${%sT%02d}"\n' "${TOKEN_PREFIX}" $(( ((i * 7 + j) % TOKEN_COUNT) + 1 ))
      j=$((j + 1))
    done
  } > "${out}"

  i=$((i + 1))
done

# Drop a couple of plain text files with no token references at all to
# represent real-world manifests that are pure literals.
cat > "${MANIFESTS_DIR}/00-no-tokens.yaml" <<'EOF'
---
apiVersion: v1
kind: Namespace
metadata:
  name: static-namespace
EOF

cat > "${MANIFESTS_DIR}/99-large-no-tokens.yaml" <<'EOF'
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: static-config
data:
  large.txt: |
    Lorem ipsum dolor sit amet, consectetur adipiscing elit. Sed do
    eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim
    ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut
    aliquip ex ea commodo consequat. Duis aute irure dolor in
    reprehenderit in voluptate velit esse cillum dolore eu fugiat nulla
    pariatur. Excepteur sint occaecat cupidatat non proident, sunt in
    culpa qui officia deserunt mollit anim id est laborum.
EOF

echo "Wrote ${TOKEN_COUNT} tokens to ${TOKENS_DIR}"
echo "Wrote ${MANIFEST_COUNT} (+2 no-token) manifests to ${MANIFESTS_DIR}"
