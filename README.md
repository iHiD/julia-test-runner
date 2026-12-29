# Julia Test Runner

## Run a program

`bin/run-program.sh <program-dir>` runs `main.jl` in that directory once.
The caller sets `INTEROP_CALLS` and `INTEROP_REPLIES` to the paths of two named pipes before it starts the script, and the program's library uses them.
The program's output, error output and exit code are Julia's own.
`bin/run-program-tests.sh` tests the script with the program in `test/program/maze`, and CI runs it in the built image.

`bin/run-program.sh` starts by sending one line on the calls pipe, which names the runner's features: `@launched`, then `tests.results_per_test`, `tests.task_ids`, `programs.stdout` and `programs.structured_errors`, separated by tabs.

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
