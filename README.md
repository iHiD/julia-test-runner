# Julia Test Runner

## Run a program

`bin/run-program.sh <program-dir>` runs `main.jl` in that directory once.
The caller sets `INTEROP_CALLS` and `INTEROP_REPLIES` to the paths of two named pipes before it starts the script, and the program's library uses them.
The program's output, error output and exit code are Julia's own.
`bin/run-program-tests.sh` tests the script with the program in `test/program/maze`, and CI runs it in the built image.

`bin/run-program.sh` starts by sending one line on the calls pipe, which names the runner's features: `@launched`, then `tests.results_per_test`, `tests.task_ids`, `programs.stdout`, `programs.structured_errors`, `programs.executed_lines` and `programs.stdout_per_line`, separated by tabs.

### Errors (`programs.structured_errors`)

`bin/run-program.sh` starts `bin/run-program.jl`, which parses all of `main.jl` and then includes it.
The image builds the script into the runner's sysimage with `bin/sysimage.jl`, so a run doesn't load or compile it again.
Julia would otherwise run each statement as soon as it has parsed it, so the lines before a syntax error would run.
When the program has a syntax error or stops with an error that nothing catches, the script sends an `error_raised` event on the calls pipe.
Julia still prints the error to the error output and stops the program with exit code 1.
The event's fields are the kind (`syntax` or `runtime`), the line of `main.jl`, the type and the message.
The type is the error's type without its module, such as `ParseError`, `MethodError` or `ErrorException`.
After those come pairs of a name and a value: `file`, which is `main.jl`, `start_column` for a syntax error, and `raw`, which is Julia's message.

After a runtime error, an `error_frame_added` event follows for each place in `main.jl` that was running, innermost first.
Its fields are the line, the file and the function's name.
The name is empty at the top level, and `anonymous function` for a function with no name, such as `n -> n + 1`.
If the error happens in another file, such as the program's library, the line is the place in `main.jl` that led there.

```
@error_raised	syntax	5	ParseError	Expected `)` or `,`	file	main.jl	start_column	9	raw	ERROR: ParseError:\n# Error @ main.jl:5:9\n...
```

```
@error_raised	runtime	4	ErrorException	no steps left when walls is 0	file	main.jl	raw	ERROR: no steps left when walls is 0
@error_frame_added	4	main.jl	steps_left
@error_frame_added	10	main.jl	walk
@error_frame_added	14	main.jl	
```

A program that the library stops with `exit`, after a failed call or a `done` reply, sends no error.
### Lines and variables (`programs.executed_lines`)

Julia has no hook that runs on every line, so `bin/run-program.jl` runs `main.jl` through `bin/trace-lines.jl`.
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
