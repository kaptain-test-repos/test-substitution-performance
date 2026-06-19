#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Kaptain contributors (Fred Cooke)
#
# summarise-benchmark.bash - Reduce the raw timings file into a markdown
# report that gets uploaded as the GitHub release notes.
#
# Stats are computed with awk to keep the floating point handling out of
# bash. The release notes file path is read from REPORT_FILE.
#
# Inputs (env vars):
#   TIMINGS_FILE             - input: "<n> <seconds>" lines
#   DETAILS_FILE             - input: host details to embed in the report
#   REPORT_FILE              - output: markdown
#   ITERATIONS               - iteration count (for the heading)
#   TOKEN_DELIMITER_STYLE    - reported in the heading
#   MANIFESTS_DIR            - to count dataset size for the heading
#   TOKENS_DIR               - to count dataset size for the heading
set -euo pipefail

: "${TIMINGS_FILE:?required}"
: "${DETAILS_FILE:?required}"
: "${REPORT_FILE:?required}"
: "${ITERATIONS:?required}"
: "${TOKEN_DELIMITER_STYLE:?required}"
: "${TOKEN_NAME_STYLE:?required}"
: "${MANIFESTS_DIR:?required}"
: "${TOKENS_DIR:?required}"

mkdir -p "$(dirname "${REPORT_FILE}")"

manifest_count=$(find "${MANIFESTS_DIR}" -type f | wc -l | tr -d ' ')
token_count=$(find "${TOKENS_DIR}" -type f | wc -l | tr -d ' ')

# Stats: min / max / mean / median / p90 / p99 / total / stddev.
# Sort once and write to a temp file - then we can grab percentile rows by
# line number (sed) and compute the aggregates (sum, mean, stddev) with a
# single awk pass. Keeping it deliberately portable: macOS BSD awk does
# not support user-defined functions, so no function definitions here.
sorted_file="$(dirname "${TIMINGS_FILE}")/timings.sorted"
awk '{print $2}' "${TIMINGS_FILE}" | LC_ALL=C sort -n > "${sorted_file}"

samples=$(wc -l < "${sorted_file}" | tr -d ' ')
if [[ "${samples}" -eq 0 ]]; then
  echo "ERROR: no timing samples in ${TIMINGS_FILE}" >&2
  exit 1
fi

# Nearest-rank percentile: index = round(p/100 * n), clamped to [1, n].
pct_line() {
  local p="${1}" idx
  idx=$(awk -v p="${p}" -v n="${samples}" 'BEGIN { i = int((p/100.0)*n + 0.5); if (i < 1) i = 1; if (i > n) i = n; print i }')
  sed -n "${idx}p" "${sorted_file}"
}

STAT_min=$(sed -n '1p' "${sorted_file}")
STAT_max=$(sed -n "${samples}p" "${sorted_file}")
STAT_median=$(pct_line 50)
STAT_p10=$(pct_line 10)
STAT_p90=$(pct_line 90)
STAT_samples="${samples}"

read -r STAT_mean STAT_stddev STAT_total <<EOF
$(awk '
  { sum += $1; sumsq += $1*$1; n++ }
  END {
    mean = sum/n
    var = (n>1) ? (sumsq - n*mean*mean)/(n-1) : 0
    if (var < 0) var = 0
    printf "%.3f %.3f %.3f\n", mean, sqrt(var), sum
  }
' "${sorted_file}")
EOF

{
  echo "# Substitution benchmark"
  echo ""
  echo "| field           | value |"
  echo "|-----------------|-------|"
  echo "| iterations      | ${STAT_samples} |"
  echo "| delimiter-style | ${TOKEN_DELIMITER_STYLE} |"
  echo "| name-style      | ${TOKEN_NAME_STYLE} |"
  echo "| manifest files  | ${manifest_count} |"
  echo "| token files     | ${token_count} |"
  echo ""
  echo "## Per-iteration timings (seconds)"
  echo ""
  echo "| metric  | seconds |"
  echo "|---------|---------|"
  echo "| min     | ${STAT_min} |"
  echo "| p10     | ${STAT_p10} |"
  echo "| median  | ${STAT_median} |"
  echo "| mean    | ${STAT_mean} |"
  echo "| p90     | ${STAT_p90} |"
  echo "| max     | ${STAT_max} |"
  echo "| stddev  | ${STAT_stddev} |"
  echo "| total   | ${STAT_total} |"
  echo ""
  echo "## Host"
  echo ""
  echo '```'
  cat "${DETAILS_FILE}"
  echo '```'
} > "${REPORT_FILE}"

echo "wrote ${REPORT_FILE}"

# Plain-text summary on stdout - same numbers as the markdown report.
echo ""
echo "=== Substitution benchmark ==="
printf '  %-16s %s\n' "iterations"      "${STAT_samples}"
printf '  %-16s %s\n' "delimiter-style" "${TOKEN_DELIMITER_STYLE}"
printf '  %-16s %s\n' "name-style"      "${TOKEN_NAME_STYLE}"
printf '  %-16s %s\n' "manifest files"  "${manifest_count}"
printf '  %-16s %s\n' "token files"     "${token_count}"
echo ""
echo "  per-iteration timings (seconds)"
printf '    %-7s %s\n' "min"    "${STAT_min}"
printf '    %-7s %s\n' "p10"    "${STAT_p10}"
printf '    %-7s %s\n' "median" "${STAT_median}"
printf '    %-7s %s\n' "mean"   "${STAT_mean}"
printf '    %-7s %s\n' "p90"    "${STAT_p90}"
printf '    %-7s %s\n' "max"    "${STAT_max}"
printf '    %-7s %s\n' "stddev" "${STAT_stddev}"
printf '    %-7s %s\n' "total"  "${STAT_total}"
echo "=============================="
