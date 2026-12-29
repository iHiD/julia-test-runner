#!/usr/bin/env bash

# Synopsis:
# Test bin/run-program.sh by running the program in test/program/maze with a
# stand-in for the caller on the other end of the two named pipes.

# Output:
# One line per test, and the differences for each test that fails.

# Example:
# ./bin/run-program-tests.sh

set -uo pipefail

program_dir="$(realpath test/program/maze)"
# bin/run-program.sh sends this line before the program starts.
launched=$'@launched\ttests.results_per_test\ttests.task_ids\tprograms.stdout\tprograms.stdout_per_line\n'
exit_code=0

# Runs the program, answers each call with the next argument (or "ok" once
# they run out), and compares the calls, the output and the exit code.
# If main is set, it replaces the program's main.jl.
# If the expected output is "-", the output isn't compared.
function check {
  local name="${1}" expected_calls="${2}" expected_output="${3}" expected_exit_code="${4}"
  shift 4
  local work_dir line calls="" output actual_exit_code
  work_dir="$(mktemp -d)"
  mkfifo "${work_dir}/calls" "${work_dir}/replies"
  cp -R "${program_dir}" "${work_dir}/program"
  if [[ -n "${main:-}" ]]; then
    printf '%s' "${main}" > "${work_dir}/program/main.jl"
  fi

  INTEROP_CALLS="${work_dir}/calls" INTEROP_REPLIES="${work_dir}/replies" \
    bin/run-program.sh "${work_dir}/program" > "${work_dir}/output" 2>&1 &
  local pid=$!

  exec 4<> "${work_dir}/replies" 3< "${work_dir}/calls"
  while IFS= read -r line <&3; do
    calls+="${line}"$'\n'
    [[ "${line}" == @* ]] && continue
    printf '%b\n' "${1:-ok}" >&4
    shift || true
  done
  exec 3<&- 4>&-

  wait "${pid}"
  actual_exit_code=$?
  output="$(cat "${work_dir}/output")"

  [[ "${expected_output}" == "-" ]] && output="-"

  if [[ "${calls}" == "${expected_calls}" && "${output}" == "${expected_output}" && "${actual_exit_code}" == "${expected_exit_code}" ]]; then
    echo "${name}: passed"
  else
    echo "${name}: failed"
    echo "calls: expected $(printf '%q' "${expected_calls}"), got $(printf '%q' "${calls}")"
    echo "output: expected $(printf '%q' "${expected_output}"), got $(printf '%q' "${output}")"
    echo "exit code: expected ${expected_exit_code}, got ${actual_exit_code}"
    exit_code=1
  fi
}

check "calls carry their lines and replies reach the program" \
  "${launched}"$'program_started\t1\nmove\t3\ncan_move\t4\nturn_left\t5\n@stdout_written\t9\tfinished\\n\n' "" 3 \
  'ok' 'ok' 'ok\ttrue' 'ok'

check "a false reply takes the other branch" \
  "${launched}"$'program_started\t1\nmove\t3\ncan_move\t4\nturn_right\t7\n@stdout_written\t9\tfinished\\n\n' "" 3 \
  'ok' 'ok' 'ok\tfalse' 'ok'

check "an error reply stops the program with exit code 1" \
  "${launched}"$'program_started\t1\nmove\t3\n' "" 1 \
  'ok' 'error\tYou walked into a wall'

check "a done reply stops the program with exit code 0" \
  "${launched}"$'program_started\t1\nmove\t3\n' "" 0 \
  'ok' 'done'

main=$'include("maze.jl")\n\ngreet(name) = "hello\\t" * name\nprintln(greet("bob"))\nprint("moving ")\nmove()\ndisplay([1, 2])\nprintln(stderr, "to stderr")\nprint("no new line")\n' check "each print is sent with the line that printed it, in order with the calls" \
  "${launched}"$'program_started\t1\n@stdout_written\t4\thello\\tbob\\n\n@stdout_written\t5\tmoving \nmove\t6\n@stdout_written\t7\t2-element Vector{Int64}:\\n 1\\n 2\\n\n@stdout_written\t9\tno new line\n' \
  "to stderr" 0

exit ${exit_code}
