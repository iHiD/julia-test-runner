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

cd "$1" || exit 1

exec julia --startup-file=no --sysimage /opt/test-runner/test-runner-sysimage.so main.jl
