#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Kaptain contributors (Fred Cooke)
#
# run-substitution-iterations.bash - The timed loop.
#
# For each of the ${ITERATIONS} runs:
#   1. cp -R the manifests dataset into ${TEST_RUNS_DIR}/<n>/manifests
#      (the copy is NOT timed - it is setup)
#   2. time the substitute-tokens-from-dir invocation in seconds with
#      millisecond precision using bash's `time` builtin and
#      TIMEFORMAT='%3R' - portable to bash 3.2
#   3. append "<n> <seconds>" to ${TIMINGS_FILE}
#
# Inputs (env vars):
#   ITERATIONS              - iteration count
#   TOKEN_DELIMITER_STYLE   - style to pass to substitute-tokens-from-dir
#   SUBSTITUTE_SCRIPT       - absolute path to the substitute script
#   MANIFESTS_DIR           - source manifests dir (read-only)
#   TOKENS_DIR              - tokens dir
#   TEST_RUNS_DIR           - per-iteration work area
#   TIMINGS_FILE            - where to append "<n> <seconds>" lines
set -euo pipefail

: "${ITERATIONS:?required}"
: "${TOKEN_DELIMITER_STYLE:?required}"
: "${SUBSTITUTE_SCRIPT:?required}"
: "${MANIFESTS_DIR:?required}"
: "${TOKENS_DIR:?required}"
: "${TEST_RUNS_DIR:?required}"
: "${TIMINGS_FILE:?required}"

# Make `time` print just the wall-clock seconds with 3 decimal places.
# This is a bash builtin format - works on bash 3.2 through 5.x.
export TIMEFORMAT='%3R'

# Progress markers: log every Nth iteration so we know it is alive.
# For 1000 iterations that is every 50.
PROGRESS_EVERY=$(( ITERATIONS / 20 ))
if [[ ${PROGRESS_EVERY} -lt 1 ]]; then
  PROGRESS_EVERY=1
fi

# Phase 1: pre-stage all N working copies of the manifests dir upfront.
# This deliberately removes file-copy cost from the timed loop - what
# we are measuring is substitution wall-time only.
echo "pre-staging ${ITERATIONS} working copies..."
prep_start=$(date +%s)
n=1
while [[ ${n} -le ${ITERATIONS} ]]; do
  run_dir="${TEST_RUNS_DIR}/${n}"
  target_dir="${run_dir}/manifests"
  # Clean any leftover from a previous run so the substitute starts fresh.
  rm -rf "${target_dir}"
  mkdir -p "${run_dir}"
  cp -R "${MANIFESTS_DIR}" "${target_dir}"
  n=$((n + 1))
done
echo "pre-stage done in $(( $(date +%s) - prep_start ))s"

# Phase 2: the timed loop. Only the substitute invocation is measured.
echo "running ${ITERATIONS} iterations..."
start_wall=$(date +%s)

n=1
while [[ ${n} -le ${ITERATIONS} ]]; do
  target_dir="${TEST_RUNS_DIR}/${n}/manifests"

  # Capture wall-clock seconds from the bash `time` builtin. The substitute
  # script's own stdout/stderr is discarded so it does not contaminate the
  # captured value.
  elapsed=$( { time "${SUBSTITUTE_SCRIPT}" "${TOKEN_DELIMITER_STYLE}" "${TOKENS_DIR}" "${target_dir}" > /dev/null 2>&1 ; } 2>&1 )

  printf '%d %s\n' "${n}" "${elapsed}" >> "${TIMINGS_FILE}"

  if (( n % PROGRESS_EVERY == 0 )) || [[ ${n} -eq ${ITERATIONS} ]]; then
    now=$(date +%s)
    echo "  ${n}/${ITERATIONS}  last=${elapsed}s  elapsed=$((now - start_wall))s"
  fi

  n=$((n + 1))
done

end_wall=$(date +%s)
echo "done in $((end_wall - start_wall))s wall (timings: ${TIMINGS_FILE})"
