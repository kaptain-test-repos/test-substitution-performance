# Test Substitution Performance

Benchmark harness for `substitute-tokens-from-dir` in
[`kube-kaptain/buildon-github-actions`](https://github.com/kube-kaptain/buildon-github-actions).

Pinned to a specific version of `buildon-github-actions` in
`.github/workflows/build.yaml` for gh actions builds and whatever is on disk
locally for local builds. Each build runs the harness, produces a markdown
report, and if a release uploads it as the release notes for that build's gh
release page for the tag.


## What it does

For each push, the `postBuild` hook calls `.github/bin/run-benchmark.bash`,
which:

1. Captures host details (bash version, OS, arch, tool versions) to
   `${OUTPUT_SUB_PATH}/test-runs/details`.
2. Runs `substitute-tokens-from-dir shell src/test/tokens <fresh-copy>`
   `${ITERATIONS}` times (default 1000). Each iteration gets a fresh copy of
   `src/test/manifests/` under `${OUTPUT_SUB_PATH}/test-runs/<n>/manifests`.
   Per-iteration wall time is captured with bash's `time` builtin
   (`TIMEFORMAT='%3R'`, millisecond precision).
3. Aggregates the timings into
   `${OUTPUT_SUB_PATH}/substitution-benchmark-results.md` (min, max, mean,
   median, p90, p99, total).
4. The `notesFile` field in `KaptainPM.yaml` points the GitHub release at
   that markdown file.


## Running locally

The harness needs the `substitute-tokens-from-dir` script. Provide a
`buildon-github-actions` checkout via `KAPTAIN_USER_SCRIPTS_BUILD_SCRIPTS_REPO_ROOT`
and run `kaptain build`, then inspect the results.

```bash
ITERATIONS=10 kaptain build
```

Override `ITERATIONS` for a quick smoke run. Defaults to 100.


## Dataset

Static dataset lives in `src/test/manifests/` (manifests, copied to the working
dir before each iteration. The values for the run are stored in `src/test/tokens/`
and don't need to be copied since they're not modified by the process. Tokens are
`UPPER_SNAKE`-named with `TEST_SUBSTITUTION_` prefix so they are visually
distinctive and unlikely to collide with anything else.
