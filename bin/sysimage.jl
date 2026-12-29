# PackageCompiler runs this file in the process that writes the sysimage, so the code that
# bin/run-program.sh runs around a program is compiled into the sysimage. Without it, every
# run would load and compile that code again.

include(joinpath(@__DIR__, "stdout-per-line.jl"))
include(joinpath(@__DIR__, "run-program.jl"))

# Runs a program as bin/run-program.sh does, with its events thrown away, then
# puts back everything the run changed, so the sysimage starts as Julia's own does. The
# program runs in a module of its own, and the let keeps warm_up out of Main, so nothing
# they define clashes with a program's own names.
let warm_up = function (main, expected)
    saved_displays = copy(Base.Multimedia.displays)
    saved_stdout = stdout
    saved_hooks = copy(Base.atexit_hooks)
    hooks_finished = Base._atexit_hooks_finished
    into = Module(:WarmUp)
    Core.eval(into, :(include(path) = Base.include($into, path)))
    dir = mktempdir()
    write(joinpath(dir, "library.jl"), "say(text) = println(text)\n")
    write(joinpath(dir, "main.jl"), main)
    try
        withenv("INTEROP_CALLS" => "/dev/null") do
            cd(dir) do
                # A running Julia has a display, and the process that writes the sysimage has none.
                isempty(Base.Multimedia.displays) && pushdisplay(TextDisplay(stdout))
                # It also takes no more atexit hooks, and install adds one.
                setglobal!(Base, :_atexit_hooks_finished, false)
                StdoutPerLine.install()
                try
                    RunProgram.main(into)
                catch error
                    # Each warm-up program ends with an error, and any other error means it broke.
                    error isa LoadError && error.error isa expected || rethrow()
                end
            end
        end
    finally
        copy!(Base.Multimedia.displays, saved_displays)
        setglobal!(Base, :stdout, saved_stdout)
        copy!(Base.atexit_hooks, saved_hooks)
        setglobal!(Base, :_atexit_hooks_finished, hooks_finished)
        events = TraceLines.Events
        events.pipe[] === nothing || close(events.pipe[])
        events.pipe[] = nothing
        events.lines_sent[] = 0
        events.stopped[] = false
        events.last_line[] = 0
    end
end

warm_up("""
include("library.jl")

struct Point
    x::Int
    y::Int
end

function walk(steps; turn = false, name = "bob")
    total = 0
    for i in 1:steps
        total += i
    end
    while total > 100
        total -= 1
    end
    turn ? total : -total
end

words = ["one", "two"]
push!(words, "three")
counts = Dict("a" => 1)
counts["b"] = 2
point = Point(1, 2)
pair = (p = 1, q = 2.5)
half = 1 / 2
flag = true && !false
letter = 'c'
name = :name
nothing_here = nothing
squares = [n^2 for n in 1:3]
double = n -> 2n
moved = walk(3; turn = true)
for (index, word) in enumerate(words)
    print(index, " ")
    println("word \$word")
end
say("hello")
display([1, 2])
show(stdout, point)
println(string(moved) * "!")
let x = 1
    x += 1
end
if moved > 1
    x = 1
elseif moved < 0
    x = 2
else
    x = 3
end
error("warm up")
""", ErrorException)
end
