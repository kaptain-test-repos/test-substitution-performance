#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Kaptain contributors (Fred Cooke)
#
# run-benchmark.bash - postVersionsAndNaming hook orchestrator for the
# substitution performance benchmark.
#
# Wired from KaptainPM.yaml `spec.main.hooks.postVersionsAndNaming`.
# Must run BEFORE the github-release step, so the report file exists by
# the time release notes are uploaded. Calls the helpers under
# .github/bin/ in order:
#
#   1. collect-env-details.bash      writes ${OUTPUT_SUB_PATH}/test-runs/details
#   2. run-substitution-iterations.bash runs the timed loop, writes raw timings
#   3. summarise-benchmark.bash      aggregates raw timings into the markdown
#                                    file referenced by spec.platform.githubActions.release.notesFile
#
# Inputs (env vars, all optional):
#   OUTPUT_SUB_PATH                          - build output directory (default: kaptain-out)
#   ITERATIONS                               - timed runs            (default: 100)
#   TOKEN_DELIMITER_STYLE                    - provider to benchmark (default: shell)
#   BUILD_SCRIPTS_REPO_ROOT                  - set automatically when this script runs
#                                              from a kaptain hook in CI
#   KAPTAIN_USER_SCRIPTS_BUILD_SCRIPTS_REPO_ROOT
#                                            - set this when invoking locally via
#                                              `kaptain build` so the harness can find
#                                              substitute-tokens-from-dir
#   BUILD_PLATFORM                           - required by the substitute script's defaults
#                                              (set by CI; defaulted to "local" here)
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUTPUT_SUB_PATH="${OUTPUT_SUB_PATH:-kaptain-out}"
ITERATIONS="${ITERATIONS:-50}"
TOKEN_DELIMITER_STYLE="${TOKEN_DELIMITER_STYLE:-shell}"
TOKEN_NAME_STYLE="${TOKEN_NAME_STYLE:-UPPER_SNAKE}"

# BUILD_PLATFORM is mandatory for the sourced defaults inside the substitute
# script. The CI wrapper sets it; for an off-pipeline run on a developer
# laptop "local" is the right default.
export BUILD_PLATFORM="${BUILD_PLATFORM:-local}"

# Locate substitute-tokens-from-dir. In CI the postBuild hook gets
# BUILD_SCRIPTS_REPO_ROOT set automatically. For a local invocation via
# `kaptain build` the user sets KAPTAIN_USER_SCRIPTS_BUILD_SCRIPTS_REPO_ROOT.
if [[ -z "${BUILD_SCRIPTS_REPO_ROOT:-}" && -n "${KAPTAIN_USER_SCRIPTS_BUILD_SCRIPTS_REPO_ROOT:-}" ]]; then
  BUILD_SCRIPTS_REPO_ROOT="${KAPTAIN_USER_SCRIPTS_BUILD_SCRIPTS_REPO_ROOT}"
fi
if [[ -z "${BUILD_SCRIPTS_REPO_ROOT:-}" ]]; then
  echo "ERROR: cannot locate buildon-github-actions checkout." >&2
  echo "       Set KAPTAIN_USER_SCRIPTS_BUILD_SCRIPTS_REPO_ROOT (local)" >&2
  echo "       or BUILD_SCRIPTS_REPO_ROOT (in CI hook context)." >&2
  exit 2
fi

SUBSTITUTE_SCRIPT="${BUILD_SCRIPTS_REPO_ROOT}/src/scripts/util/substitute-tokens-from-dir"
if [[ ! -x "${SUBSTITUTE_SCRIPT}" ]]; then
  echo "ERROR: substitute-tokens-from-dir not found or not executable:" >&2
  echo "       ${SUBSTITUTE_SCRIPT}" >&2
  exit 2
fi

MANIFESTS_DIR="${REPO_ROOT}/src/test/manifests"
TOKENS_DIR="${REPO_ROOT}/src/test/tokens"
TEST_RUNS_DIR="${OUTPUT_SUB_PATH}/test-runs"
TIMINGS_FILE="${TEST_RUNS_DIR}/timings.txt"
DETAILS_FILE="${TEST_RUNS_DIR}/details"
REPORT_FILE="${OUTPUT_SUB_PATH}/substitution-benchmark-results.md"

if [[ ! -d "${MANIFESTS_DIR}" ]]; then
  echo "ERROR: manifests dataset not found: ${MANIFESTS_DIR}" >&2
  echo "       run .github/bin/regenerate-dataset.bash to create it." >&2
  exit 2
fi
if [[ ! -d "${TOKENS_DIR}" ]]; then
  echo "ERROR: tokens dataset not found: ${TOKENS_DIR}" >&2
  exit 2
fi

mkdir -p "${TEST_RUNS_DIR}"
: > "${TIMINGS_FILE}"

echo "=== substitution performance benchmark ==="
echo "repo:            ${REPO_ROOT}"
echo "substitute:      ${SUBSTITUTE_SCRIPT}"
echo "manifests:       ${MANIFESTS_DIR} ($(find "${MANIFESTS_DIR}" -type f | wc -l | tr -d ' ') files)"
echo "tokens:          ${TOKENS_DIR}     ($(find "${TOKENS_DIR}" -type f | wc -l | tr -d ' ') files)"
echo "iterations:      ${ITERATIONS}"
echo "delimiter style: ${TOKEN_DELIMITER_STYLE}"
echo "name style:      ${TOKEN_NAME_STYLE}"
echo "output:          ${OUTPUT_SUB_PATH}"
echo "==========================================="

"${REPO_ROOT}/.github/bin/collect-env-details.bash" \
  "${DETAILS_FILE}" "${SUBSTITUTE_SCRIPT}" "${TOKEN_DELIMITER_STYLE}"

ITERATIONS="${ITERATIONS}" \
TOKEN_DELIMITER_STYLE="${TOKEN_DELIMITER_STYLE}" \
SUBSTITUTE_SCRIPT="${SUBSTITUTE_SCRIPT}" \
MANIFESTS_DIR="${MANIFESTS_DIR}" \
TOKENS_DIR="${TOKENS_DIR}" \
TEST_RUNS_DIR="${TEST_RUNS_DIR}" \
TIMINGS_FILE="${TIMINGS_FILE}" \
  "${REPO_ROOT}/.github/bin/run-substitution-iterations.bash"

ITERATIONS="${ITERATIONS}" \
TOKEN_DELIMITER_STYLE="${TOKEN_DELIMITER_STYLE}" \
TOKEN_NAME_STYLE="${TOKEN_NAME_STYLE}" \
MANIFESTS_DIR="${MANIFESTS_DIR}" \
TOKENS_DIR="${TOKENS_DIR}" \
TIMINGS_FILE="${TIMINGS_FILE}" \
DETAILS_FILE="${DETAILS_FILE}" \
REPORT_FILE="${REPORT_FILE}" \
  "${REPO_ROOT}/.github/bin/summarise-benchmark.bash"

echo ""
echo "Report:   ${REPORT_FILE}"
echo "Details:  ${DETAILS_FILE}"
echo "Timings:  ${TIMINGS_FILE}"
