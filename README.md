# Julia Test Runner

## Run a program

`bin/run-program.sh <program-dir>` runs `main.jl` in that directory once.
The caller sets `INTEROP_CALLS` and `INTEROP_REPLIES` to the paths of two named pipes before it starts the script, and the program's library uses them.
The program's output, error output and exit code are Julia's own.
`bin/run-program-tests.sh` tests the script with the program in `test/program/maze`, and CI runs it in the built image.

`bin/run-program.sh` starts by sending one line on the calls pipe, which names the runner's features: `@launched`, then `tests.results_per_test`, `tests.task_ids` and `programs.stdout`, separated by tabs.
