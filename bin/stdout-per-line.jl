# StdoutPerLine.install() replaces Julia's stdout with one that sends each print to the
# caller as an @stdout_written event on the calls pipe, with the line of main.jl that printed it.
# The caller's calls pipe is in INTEROP_CALLS. Without it, stdout is left as it is.
# The module is compiled into the sysimage (see bin/sysimage.jl), and bin/run-program.sh
# calls install before main.jl runs.

module StdoutPerLine

const MAIN = "main.jl"

# Writes a field as the pipe needs it, with \t, \n, \r and \\ in place of a tab, a new line,
# a carriage return and a backslash.
function write_escaped(io, text::String)
    for char in text
        char == '\\' ? write(io, "\\\\") : char == '\t' ? write(io, "\\t") :
        char == '\n' ? write(io, "\\n") : char == '\r' ? write(io, "\\r") : write(io, char)
    end
end

# The innermost place in main.jl that is running. Julia keeps every frame, so a print in
# println(greet("bob")) is found on its own line after greet has returned.
function caller_line()
    for pointer in backtrace(), frame in StackTraces.lookup(pointer)
        frame.line > 0 && basename(string(frame.file)) == MAIN && return frame.line
    end
    ""
end

# print and println lock the stream for the whole call, and write each argument and the new
# line separately. LineIO keeps those writes until the outermost unlock, so one call is one event.
mutable struct LineIO <: IO
    pipe::IO
    held::IOBuffer
    depth::Int
end

function send(io::LineIO)
    io.held.size == 0 && return
    text = String(take!(io.held))
    event = IOBuffer()
    write(event, "@stdout_written\t", string(caller_line()), '\t')
    write_escaped(event, text)
    write(event, '\n')
    write(io.pipe, take!(event))
    flush(io.pipe)
end

function Base.unsafe_write(io::LineIO, pointer::Ptr{UInt8}, count::UInt)
    unsafe_write(io.held, pointer, count)
    io.depth == 0 && send(io)
    count
end
Base.write(io::LineIO, byte::UInt8) = (unsafe_write(io, Ref(byte), UInt(1)); 1)
Base.lock(io::LineIO) = (io.depth += 1; nothing)
function Base.unlock(io::LineIO)
    io.depth = max(io.depth - 1, 0)
    io.depth == 0 && send(io)
    nothing
end
Base.isopen(io::LineIO) = true
Base.flush(io::LineIO) = (io.depth == 0 && send(io); nothing)
Base.displaysize(io::LineIO) = (24, 80)

# display writes in several pieces too, outside any lock.
struct LineDisplay <: AbstractDisplay
    io::LineIO
end
function Base.display(d::LineDisplay, mime::MIME"text/plain", @nospecialize(value))
    lock(d.io)
    try
        show(d.io, mime, value)
        println(d.io)
    finally
        unlock(d.io)
    end
end
Base.display(d::LineDisplay, @nospecialize(value)) = display(d, MIME"text/plain"(), value)

function install()
    calls = get(ENV, "INTEROP_CALLS", "")
    isempty(calls) && return
    io = LineIO(open(calls, "w"), IOBuffer(), 0)
    setglobal!(Base, :stdout, io)
    # Base keeps a display that holds the stdout it started with.
    Base.Multimedia.popdisplay()
    Base.Multimedia.pushdisplay(LineDisplay(io))
    # The program can stop with exit part way through a print.
    atexit(() -> (io.depth = 0; send(io)))
end

end
