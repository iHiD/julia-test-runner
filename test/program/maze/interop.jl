module Interop

const calls = open(ENV["INTEROP_CALLS"], "w")
const replies = open(ENV["INTEROP_REPLIES"], "r")

function caller_line()
    for pointer in backtrace()
        for frame in StackTraces.lookup(pointer)
            if frame.line > 0 && basename(String(frame.file)) == "main.jl"
                return frame.line
            end
        end
    end
    0
end

function exec(name, args...)
    println(calls, join((name, caller_line(), args...), '\t'))
    flush(calls)

    reply = split(readline(replies), '\t'; limit = 2)
    reply[1] == "done" && exit(0)
    reply[1] == "ok" || exit(1)
    length(reply) > 1 ? String(reply[2]) : ""
end

exec("program_started")

end
