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
launched=$'@launched\ttests.results_per_test\ttests.task_ids\tprograms.stdout\tprograms.structured_errors\n'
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
  "${launched}"$'program_started\t1\nmove\t3\ncan_move\t4\nturn_left\t5\n' "finished" 3 \
  'ok' 'ok' 'ok\ttrue' 'ok'

check "a false reply takes the other branch" \
  "${launched}"$'program_started\t1\nmove\t3\ncan_move\t4\nturn_right\t7\n' "finished" 3 \
  'ok' 'ok' 'ok\tfalse' 'ok'

check "an error reply stops the program with exit code 1" \
  "${launched}"$'program_started\t1\nmove\t3\n' "" 1 \
  'ok' 'error\tYou walked into a wall'

check "a done reply stops the program with exit code 0" \
  "${launched}"$'program_started\t1\nmove\t3\n' "" 0 \
  'ok' 'done'

main=$'include("maze.jl")\n\nmove()\nif can_move(\n  move()\nend\n' check "a syntax error is sent as data before any line runs" \
  "${launched}"$'@error_raised\tsyntax\t5\tParseError\tExpected `)` or `,`\tfile\tmain.jl\tstart_column\t9\traw\tERROR: ParseError:\\n# Error @ main.jl:5:9\\nif can_move(\\n  move()\\n#       └ ── Expected `)` or `,`\n' \
  "-" 1

main=$'include("maze.jl")\n\nfunction steps_left(walls)\n    walls == 0 && error("no steps left when walls is 0")\n    10 - walls\nend\n\nfunction walk()\n    move()\n    steps = steps_left(0)\n    steps\nend\n\nwalk()\n' check "an error is sent with the places in main.jl that led to it" \
  "${launched}"$'program_started\t1\nmove\t9\n@error_raised\truntime\t4\tErrorException\tno steps left when walls is 0\tfile\tmain.jl\traw\tERROR: no steps left when walls is 0\n@error_frame_added\t4\tmain.jl\tsteps_left\n@error_frame_added\t10\tmain.jl\twalk\n@error_frame_added\t14\tmain.jl\t\n' \
  "-" 1

main=$'include("maze.jl")\n\ntry error("caught") catch end\nmap(n -> error("a\\tb\\nc\\\\d"), [1])\n' check "an error that is caught is left out, and a field with a tab or a new line is escaped" \
  "${launched}"$'program_started\t1\n@error_raised\truntime\t4\tErrorException\ta\\tb\\nc\\\\d\tfile\tmain.jl\traw\tERROR: a\\tb\\nc\\\\d\n@error_frame_added\t4\tmain.jl\tanonymous function\n@error_frame_added\t4\tmain.jl\t\n' \
  "-" 1

exit ${exit_code}
