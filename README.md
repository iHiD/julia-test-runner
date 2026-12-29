# Julia Test Runner

## Run a program

`bin/run-program.sh <program-dir>` runs `main.jl` in that directory once.
The caller sets `INTEROP_CALLS` and `INTEROP_REPLIES` to the paths of two named pipes before it starts the script, and the program's library uses them.
The program's output, error output and exit code are Julia's own.
`bin/run-program-tests.sh` tests the script with the program in `test/program/maze`, and CI runs it in the built image.

`bin/run-program.sh` starts by sending one line on the calls pipe, which names the runner's features: `@launched`, then `tests.results_per_test`, `tests.task_ids`, `programs.stdout` and `programs.stdout_per_line`, separated by tabs.

### Output per line (`programs.stdout_per_line`)

`bin/run-program.sh` loads `bin/stdout-per-line.jl` before it runs `main.jl`.
The image builds the script into the runner's sysimage with `bin/sysimage.jl`, so a run doesn't load or compile it again.
The script replaces Julia's `stdout` with a stream that sends each print on the calls pipe as `@stdout_written`, with the line of `main.jl` that printed it and the text.
The text goes to the pipe in place of the program's output.

The stream finds the line by reading the stack for the innermost frame in `main.jl`, as the library does for its calls.
A print inside a function gets the function's line, and `println(greet("bob"))` gets its own line.
One call to `print`, `println` or `display` sends one event.
A write outside those, such as `show(stdout, x)`, sends each piece it writes as its own event.

Output that bypasses Julia's `stdout`, such as `Core.println`, C code or a subprocess, still reaches the program's output, with no line.
The error output is Julia's own.
