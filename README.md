# Julia Test Runner

## Run a program

`bin/run-program.sh <program-dir>` runs `main.jl` in that directory once.
The caller sets `INTEROP_CALLS` and `INTEROP_REPLIES` to the paths of two named pipes before it starts the script, and the program's library uses them.
The program's output, error output and exit code are Julia's own.
`bin/run-program-tests.sh` tests the script with the program in `test/program/maze`, and CI runs it in the built image.

`bin/run-program.sh` starts by sending one line on the calls pipe, which names the runner's features: `@launched`, then `tests.results_per_test`, `tests.task_ids`, `programs.stdout` and `programs.executed_lines`, separated by tabs.

### Lines and variables (`programs.executed_lines`)

Julia has no hook that runs on every line, so `bin/run-program.sh` starts `bin/trace-lines.jl`, which runs `main.jl` in its place.
The image builds the script into the runner's sysimage with `bin/sysimage.jl`, so a run doesn't load or compile it again.
The script parses `main.jl` and runs it one top-level statement at a time, as `include` does.
Before it runs a statement, it expands the statement's macros and adds calls that send events on the calls pipe.
The added calls keep the lines of `main.jl`, so errors and the library's calls report the same lines as they would without them.

The script sends these events:

- `@line_started` before each line of `main.jl` runs.
  A line that runs again straight after itself, such as a one-line loop, is sent once.
- `@variable_changed` for each variable that a line sets, straight after it is set.
  A function's parameters are sent on the line of its signature, each time it is called.
  When a line calls a function and then sets a variable from the result, the change arrives after the called function's lines, and it names the calling line.
- `@lines_stopped` in place of the 10,001st `@line_started`.
  After that, the program carries on with no more line or variable events.

A `for` line is sent each time the loop goes round, with the new value of its variable, and so is each check of a `while` condition.
An assignment to an element or a field, such as `list[1] = 2` or `point.x = 2`, sends the whole variable, and so does a call to a function whose name ends in `!` on its first argument, such as `push!(list, 2)`.
Other changes made through a call aren't sent.

A value is written as `repr` writes it, such as `"two"`, `[1, 4, 9]` or `(p = 1, q = 2)`, and is cut at 100 characters.
A function is written as its name, or as `anonymous function`.
Lines inside the world's library and inside macros from other files aren't sent.
