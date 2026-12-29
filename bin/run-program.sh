#!/bin/sh

# Synopsis:
# Run a program once, connected to a caller over two named pipes.

# Arguments:
# $1: path to the folder that holds the program (main.jl and the files it includes)

# Environment:
# INTEROP_CALLS: path to the named pipe the program writes its calls to
# INTEROP_REPLIES: path to the named pipe the program reads the replies from

# Output:
# The program's own output and exit code.

# Example:
# INTEROP_CALLS=/tmp/calls INTEROP_REPLIES=/tmp/replies ./bin/run-program.sh /path/to/program/

if [ -z "$1" ]; then
    echo "usage: ./bin/run-program.sh /path/to/program/"
    exit 1
fi

# The program inherits this open end of the calls pipe, so a caller that reads
# the pipe until it closes also reads the program's calls.
if [ -n "${INTEROP_CALLS:-}" ]; then
    exec 9> "${INTEROP_CALLS}"
    printf '@launched\ttests.results_per_test\ttests.task_ids\tprograms.stdout\tprograms.structured_errors\tprograms.executed_lines\tprograms.stdout_per_line\n' >&9
fi

cd "$1" || exit 1

# The sysimage holds bin/stdout-per-line.jl and bin/run-program.jl, built in by bin/sysimage.jl.
exec julia --startup-file=no --sysimage /opt/test-runner/test-runner-sysimage.so -e 'StdoutPerLine.install(); RunProgram.main()'
