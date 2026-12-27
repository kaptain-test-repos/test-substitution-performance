#!/usr/bin/env bash
set -euo pipefail
# Hook: preBuild. Forces what never happens by itself: a check run start that
# fails and has to be retried, on a real runner, against the real API.
#
# 1. Starts a second check under the name of the stage this hook runs in,
#    completes it, and prints how GitHub then lists the two: an older one
#    still in progress behind a newer one that is done.
# 2. Cuts the runner off from api.github.com for a few seconds and starts a
#    check inside the gap. The start has to fail, wait, find it cannot look,
#    wait again, and get through once the gap closes.
#
# Both run the buildon check run script as it sits on the runner, unchanged:
# a start that returns at once and is sent from the background, and an end
# step that waits for its answer. Does nothing outside GitHub Actions.

if [[ "${GITHUB_ACTIONS:-}" != "true" ]]; then
  echo "Not on a GitHub runner: forced check start retry skipped"
  exit 0
fi

GAP_SECONDS=4
FORCED_CHECK_NAME="Versions & Naming → Forced Start Retry"

check_run_script="${GITHUB_ACTION_PATH:-}/../../scripts/vendor/github/check-run"
if [[ ! -x "${check_run_script}" ]]; then
  check_run_script=$(find /home/runner/work/_actions/kube-kaptain/buildon-github-actions \
    -path '*/src/scripts/vendor/github/check-run' | head -1)
fi
echo "Check run script: ${check_run_script}"

work=$(mktemp -d)

head_sha=$(jq -r '.pull_request.head.sha // empty' "${GITHUB_EVENT_PATH}")
if [[ -z "${head_sha}" ]]; then
  head_sha="${GITHUB_SHA}"
fi

# Runs the check run script. Prints what it put out as check-run-id; what it
# said goes to the file named.
run_check() {
  local action="$1"
  local name="$2"
  local id="$3"
  local said_file="$4"
  local outputs="${work}/outputs"
  local status=0
  : > "${outputs}"
  ACTION="${action}" CHECK_NAME="${name}" CHECK_RUN_ID="${id}" \
    CHECK_HEAD_SHA="${head_sha}" GITHUB_OUTPUT="${outputs}" \
    "${check_run_script}" > /dev/null 2> "${said_file}" || status=$?
  sed 's/^/    | /' "${said_file}" >&2
  sed -n 's/^check-run-id=//p' "${outputs}" | tail -1
  return "${status}"
}

# Up to twenty seconds for a path to appear
wait_for() {
  local path="$1"
  local tries=0
  while [[ ! -e "${path}" && "${tries}" -lt 200 ]]; do
    sleep 0.1
    tries=$((tries + 1))
  done
  [[ -e "${path}" ]]
}

# The name of the one check of this run that is in progress, or nothing
stage_in_progress() {
  gh api --method GET "/repos/${GITHUB_REPOSITORY}/commits/${head_sha}/check-runs" \
    -f "filter=all" -f "per_page=100" > "${work}/check-runs.json"
  jq -r --arg prefix "${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}-" '
    [.check_runs[] | select(.status == "in_progress" and ((.external_id // "") | startswith($prefix)))]
    | .[].name' "${work}/check-runs.json"
}

list_by_name() {
  local name="$1"
  local filter
  for filter in all latest; do
    echo "  filter=${filter}:"
    gh api --method GET "/repos/${GITHUB_REPOSITORY}/commits/${head_sha}/check-runs" \
      -f "check_name=${name}" -f "filter=${filter}" -f "per_page=100" \
      --jq '.check_runs[] | "    \(.id) \(.status) \(.conclusion // "-") external_id=\(.external_id)"' \
      || echo "    could not list"
  done
  echo "  status rollup of the commit:"
  # shellcheck disable=SC2016 # GraphQL variables, not shell ones
  gh api graphql \
    -f query='query($owner: String!, $repo: String!, $oid: GitObjectID!) {
      repository(owner: $owner, name: $repo) { object(oid: $oid) { ... on Commit {
        statusCheckRollup { state contexts(first: 100) { nodes {
          ... on CheckRun { name status conclusion databaseId } } } } } } } }' \
    -f "owner=${GITHUB_REPOSITORY%/*}" -f "repo=${GITHUB_REPOSITORY#*/}" -f "oid=${head_sha}" \
    > "${work}/rollup.json" 2> /dev/null || true
  jq -r --arg name "${name}" '
    .data.repository.object.statusCheckRollup as $rollup
    | "    state=\($rollup.state)",
      ($rollup.contexts.nodes[] | select(.name == $name)
        | "    \(.databaseId) \(.status) \(.conclusion // "-")")' \
    "${work}/rollup.json" 2> /dev/null || echo "    could not read the rollup"
}

echo
echo "=== 1. A second check under the name of the stage in progress ==="
# The stage's own start is held back for a moment, so it may not be there yet
stage_name=""
tries=0
while [[ -z "${stage_name}" && "${tries}" -lt 20 ]]; do
  stage_name=$(stage_in_progress)
  if [[ -z "${stage_name}" ]]; then
    sleep 0.5
  fi
  tries=$((tries + 1))
done
if [[ -z "${stage_name}" || "$(wc -l <<< "${stage_name}")" -ne 1 ]]; then
  echo "FAIL: expected one check of this run in progress, found: '${stage_name}'" >&2
  exit 1
fi
echo "Stage in progress: ${stage_name}"
echo "Before:"
list_by_name "${stage_name}"

second_dir=$(run_check start "${stage_name}" "" "${work}/second-start")
if ! wait_for "${second_dir}/status"; then
  echo "FAIL: the second check's start was never answered" >&2
  exit 1
fi
echo "Second check started: $(cat "${second_dir}/id")"
echo "Two in progress:"
list_by_name "${stage_name}"

run_check pass "${stage_name}" "${second_dir}" "${work}/second-pass" > /dev/null
echo "Older in progress, newer completed:"
list_by_name "${stage_name}"

echo
echo "=== 2. A start inside a ${GAP_SECONDS}s gap in reaching api.github.com ==="
hosts_backup="${work}/hosts"
cp /etc/hosts "${hosts_backup}"
restore_hosts() {
  sudo cp "${hosts_backup}" /etc/hosts
}
trap restore_hosts EXIT
printf '127.0.0.1 api.github.com\n::1 api.github.com\n' | sudo tee -a /etc/hosts > /dev/null
(sleep "${GAP_SECONDS}"; sudo cp "${hosts_backup}" /etc/hosts) &
gap=$!

started=$(date +%s)
forced_dir=$(run_check start "${FORCED_CHECK_NAME}" "" "${work}/forced-start")
# Once the start has claimed the check run, the end step can only wait for it
if ! wait_for "${forced_dir}/claimed"; then
  echo "FAIL: the held-back start was never sent" >&2
  exit 1
fi
forced_status=0
forced_id=$(run_check pass "${FORCED_CHECK_NAME}" "${forced_dir}" "${work}/forced-pass") || forced_status=$?
wait "${gap}"
echo "Start and completion took $(( $(date +%s) - started ))s, exit ${forced_status}, check run: ${forced_id:-none}"

echo "Checks under the forced name (one expected):"
list_by_name "${FORCED_CHECK_NAME}"

retries=$(grep -c "retrying in" "${work}/forced-pass" || true)
# GitHub's listing can trail a check run it has just created by some seconds
forced_count=0
tries=0
while [[ "${forced_count}" -eq 0 && "${tries}" -lt 20 ]]; do
  if [[ "${tries}" -gt 0 ]]; then
    sleep 1
  fi
  forced_count=$(gh api --method GET "/repos/${GITHUB_REPOSITORY}/commits/${head_sha}/check-runs" \
    -f "check_name=${FORCED_CHECK_NAME}" -f "filter=all" --jq '.check_runs | length')
  tries=$((tries + 1))
done
echo "Listed after ${tries} look(s): ${forced_count}"
errors=0
if [[ "${forced_count}" -ne 1 ]]; then
  echo "FAIL: ${forced_count} checks under the forced name, one expected" >&2
  errors=$((errors + 1))
fi
if [[ "${forced_status}" -ne 0 || -z "${forced_id}" ]]; then
  echo "FAIL: the start did not get through after the gap" >&2
  errors=$((errors + 1))
fi
if [[ "${retries}" -lt 1 ]]; then
  echo "FAIL: the start was not retried: the gap did not make it fail" >&2
  errors=$((errors + 1))
fi
if [[ "${errors}" -gt 0 ]]; then
  exit 1
fi
echo "PASSED: check start retried ${retries} time(s) and got through"
