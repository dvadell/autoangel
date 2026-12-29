#!/usr/bin/env bash
set -euo pipefail

# The single command surface for the quality checks, used by the CI workflow and
# by hand. With no arguments it runs every gate in order. With arguments it runs
# only those gates, so CI can run them as parallel jobs:
#
#   scripts/quality_gate.sh [engine] [console] [schema] [replay] [faults] [rust]

root=$(cd "$(dirname "$0")/.." && pwd)

run() {
  if [[ "${QUALITY_GATE_DRY_RUN:-0}" == "1" ]]; then
    printf '%s\n' "$*"
  else
    "$@"
  fi
}

run_labeled() {
  local label=$1
  shift
  if [[ "${QUALITY_GATE_DRY_RUN:-0}" == "1" ]]; then
    printf '%s: %s\n' "$label" "$*"
  else
    run "$@"
  fi
}

run_elixir_checks() {
  local project=$1
  (
    cd "$root/$project"
    run_labeled "$project" mix deps.get
    run_labeled "$project" mix format --check-formatted
    run_labeled "$project" mix credo --strict
    run_labeled "$project" mix dialyzer
    run_labeled "$project" mix test
  )
}

run_rust_checks() {
  (
    cd "$root"
    run cargo fmt --all -- --check
    run cargo clippy --workspace --all-targets --all-features -- -D warnings
    run cargo test --workspace --all-features
    run cargo audit
    run "$root/scripts/rust_safety_checks.sh"
  )
}

gate_engine() {
  run_elixir_checks engine
  run_labeled engine bash -c "cd '$root/engine' && mix autoangel.schema_version_check"
  run "$root/scripts/dependency_checks.sh"
}

gate_console() {
  run_elixir_checks console
  run "$root/scripts/console_no_rust_check.sh"
}

gate_schema() { run_elixir_checks shared/autoangel_schema; }
gate_replay() { run_elixir_checks replay; }
gate_faults() { run_elixir_checks faults; }
gate_rust() { run_rust_checks; }

all_gates=(engine console schema replay faults rust)
gates=("$@")
if [[ ${#gates[@]} -eq 0 ]]; then
  gates=("${all_gates[@]}")
fi

for gate in "${gates[@]}"; do
  case "$gate" in
    engine | console | schema | replay | faults | rust) "gate_$gate" ;;
    *)
      printf 'unknown gate: %s (known: %s)\n' "$gate" "${all_gates[*]}" >&2
      exit 2
      ;;
  esac
done
