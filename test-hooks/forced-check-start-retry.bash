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
# Both run the start and complete code of the buildon check run action as it
# sits on the runner, unchanged. Does nothing outside GitHub Actions.

if [[ "${GITHUB_ACTIONS:-}" != "true" ]]; then
  echo "Not on a GitHub runner: forced check start retry skipped"
  exit 0
fi

GAP_SECONDS=4
FORCED_CHECK_NAME="Versions & Naming → Forced Start Retry"

action_file="${GITHUB_ACTION_PATH:-}/../github-check-run/action.yaml"
if [[ ! -f "${action_file}" ]]; then
  action_file=$(find /home/runner/work/_actions/kube-kaptain/buildon-github-actions \
    -path '*/src/actions/github-check-run/action.yaml' | head -1)
fi
echo "Check run action: ${action_file}"

work=$(mktemp -d)
check_run_script="${work}/check-run.bash"
yq -r '.runs.steps[] | select(.id == "run") | .run' "${action_file}" > "${check_run_script}"

head_sha=$(jq -r '.pull_request.head.sha // empty' "${GITHUB_EVENT_PATH}")
if [[ -z "${head_sha}" ]]; then
  head_sha="${GITHUB_SHA}"
fi

# Runs the action's own code. Prints the check run id it reports; what the
# code says goes to the file named.
run_check() {
  local action="$1"
  local name="$2"
  local id="$3"
  local said_file="$4"
  local outputs="${work}/outputs"
  local status=0
  : > "${outputs}"
  ACTION="${action}" CHECK_NAME="${name}" CHECK_RUN_ID="${id}" CHECK_SUMMARY="" \
    CHECK_HEAD_SHA="${head_sha}" GITHUB_OUTPUT="${outputs}" \
    bash "${check_run_script}" > /dev/null 2> "${said_file}" || status=$?
  sed 's/^/    | /' "${said_file}" >&2
  sed -n 's/^check-run-id=//p' "${outputs}" | tail -1
  return "${status}"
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
gh api --method GET "/repos/${GITHUB_REPOSITORY}/commits/${head_sha}/check-runs" \
  -f "filter=all" -f "per_page=100" > "${work}/check-runs.json"
stage_name=$(jq -r --arg prefix "${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}-" '
  [.check_runs[] | select(.status == "in_progress" and ((.external_id // "") | startswith($prefix)))]
  | .[].name' "${work}/check-runs.json")
if [[ -z "${stage_name}" || "$(wc -l <<< "${stage_name}")" -ne 1 ]]; then
  echo "FAIL: expected one check of this run in progress, found: '${stage_name}'" >&2
  exit 1
fi
echo "Stage in progress: ${stage_name}"
echo "Before:"
list_by_name "${stage_name}"

second_id=$(run_check start "${stage_name}" "" "${work}/second-start")
echo "Second check started: ${second_id}"
echo "Two in progress:"
list_by_name "${stage_name}"

run_check pass "${stage_name}" "${second_id}" "${work}/second-pass" > /dev/null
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
forced_status=0
forced_id=$(run_check start "${FORCED_CHECK_NAME}" "" "${work}/forced-start") || forced_status=$?
wait "${gap}"
echo "Start took $(( $(date +%s) - started ))s, exit ${forced_status}, check run: ${forced_id:-none}"

if [[ -n "${forced_id}" ]]; then
  run_check pass "${FORCED_CHECK_NAME}" "${forced_id}" "${work}/forced-pass" > /dev/null
fi
echo "Checks under the forced name (one expected):"
list_by_name "${FORCED_CHECK_NAME}"

retries=$(grep -c "retrying in" "${work}/forced-start" || true)
forced_count=$(gh api --method GET "/repos/${GITHUB_REPOSITORY}/commits/${head_sha}/check-runs" \
  -f "check_name=${FORCED_CHECK_NAME}" -f "filter=all" --jq '.check_runs | length')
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
