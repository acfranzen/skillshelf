#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  bash Scripts/benchmark_performance.sh [--label NAME] [--skills COUNT] [--samples COUNT]
                                       [--output FILE] [--native-fixture NEW_DIRECTORY]
  bash Scripts/benchmark_performance.sh --compare BEFORE.json AFTER.json

Run from each release's source checkout with the same fixture size and sample count.
Defaults: 500 skills, 5 samples, a timestamped report in .build/performance.
Relative paths are resolved from the current working directory.
EOF
}

if [[ ${1:-} == --compare ]]; then
  [[ $# == 3 ]] || { usage >&2; exit 2; }
  python3 - "$2" "$3" <<'PY'
import json
import sys

with open(sys.argv[1]) as before_file, open(sys.argv[2]) as after_file:
    before = json.load(before_file)
    after = json.load(after_file)
keys = ("schemaVersion", "skillCount", "harnessLinksPerSkill", "driftCopies", "requestedSamples")
if any(before[key] != after[key] for key in keys):
    sys.exit("Reports use different suite versions, fixtures, or sample counts.")
if before["metrics"].keys() != after["metrics"].keys():
    sys.exit("Reports contain different metrics.")
if before["os"] != after["os"]:
    print("The reports were recorded on different macOS versions.", file=sys.stderr)
print(f'{before["label"]} → {after["label"]} · median milliseconds')
print(f'{"Metric":<36} {"Before":>10} {"After":>10} {"Change":>10}')
for name in sorted(before["metrics"]):
    previous = before["metrics"][name]["medianMs"]
    current = after["metrics"][name]["medianMs"]
    print(f"{name:<36} {previous:10.3f} {current:10.3f} {current - previous:+10.3f}")
PY
  exit
fi

project_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
skills=500
samples=5
label=""
report=""
fixture=""
unset SKILLSHELF_BENCHMARK_NATIVE_FIXTURE
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit ;;
    --label|--skills|--samples|--output|--native-fixture)
      [[ $# -ge 2 && -n "$2" ]] || { usage >&2; exit 2; }
      case "$1" in
        --label) label="$2" ;;
        --skills) skills="$2" ;;
        --samples) samples="$2" ;;
        --output) report="$2" ;;
        --native-fixture) fixture="$2" ;;
      esac
      shift 2 ;;
    *) usage >&2; exit 2 ;;
  esac
done

[[ "$skills" =~ ^[1-9][0-9]*$ && "$skills" != 1 && "$samples" =~ ^[1-9][0-9]*$ ]] || {
  printf '%s\n' 'Use at least 2 skills and 1 sample.' >&2
  exit 2
}

if [[ -z "$report" ]]; then
  report="$project_dir/.build/performance/$(date -u +%Y%m%dT%H%M%SZ)-$$.json"
elif [[ "$report" != /* ]]; then
  report="$PWD/$report"
fi
if [[ -n "$fixture" ]]; then
  [[ "$fixture" == /* ]] || fixture="$PWD/$fixture"
  [[ ! -e "$fixture" && ! -L "$fixture" ]] || {
    printf '%s\n' 'Choose a new directory for the native fixture.' >&2
    exit 2
  }
  export SKILLSHELF_BENCHMARK_NATIVE_FIXTURE="$fixture"
fi

revision="$(git -C "$project_dir" rev-parse --short HEAD 2>/dev/null || printf unknown)"
export SKILLSHELF_RUN_BENCHMARKS=1
export SKILLSHELF_BENCHMARK_LABEL="${label:-$(git -C "$project_dir" describe --always --dirty 2>/dev/null || printf '%s' "$revision")}"
export SKILLSHELF_BENCHMARK_REVISION="$revision"
export SKILLSHELF_BENCHMARK_SKILLS="$skills"
export SKILLSHELF_BENCHMARK_SAMPLES="$samples"
export SKILLSHELF_BENCHMARK_OUTPUT="$report"

cd "$project_dir"
exec swift test --configuration release --build-system native --scratch-path .build/performance-build \
  -Xswiftc -gnone --filter SkillShelfPerformanceTests
