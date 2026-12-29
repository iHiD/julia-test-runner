# RunProgram.main() runs a student's main.jl, and sends its error to the caller as data if it fails.
# The caller's calls pipe is in INTEROP_CALLS. Julia still prints the error to the
# error output and the program exits with code 1, as it does without this file.
# The module is compiled into the sysimage (see bin/sysimage.jl), and bin/run-program.sh calls main.

module RunProgram

const MAIN = "main.jl"

escape(field) = replace(string(something(field, "")), "\\" => "\\\\", "\t" => "\\t", "\n" => "\\n", "\r" => "\\r")

function send(name, fields...)
    calls = get(ENV, "INTEROP_CALLS", "")
    isempty(calls) && return
    open(calls, "w") do pipe
        println(pipe, join(["@" * name; [escape(field) for field in fields]], '\t'))
    end
end

# Julia prints an error as "TypeName: message". The message is what follows the type.
function message(error)
    text = sprint(showerror, error)
    prefix = string(nameof(typeof(error))) * ": "
    startswith(text, prefix) ? text[(length(prefix)+1):end] : text
end

# Julia names the top level "top-level scope" and an anonymous function "#2" or similar.
function function_name(frame)
    frame.func == Symbol("top-level scope") && return ""
    name = string(frame.func)
    startswith(name, "#") ? "anonymous function" : name
end

# The places in main.jl that were running, innermost first.
function stack(backtrace)
    frames = []
    for frame in stacktrace(backtrace)
        basename(string(frame.file)) == MAIN && frame.line > 0 || continue
        place = (line = frame.line, name = function_name(frame))
        isempty(frames) || last(frames) != place ? push!(frames, place) : nothing
    end
    frames
end

# Julia's include runs each top-level statement as soon as it has parsed it, so the lines
# before a syntax error would run. Parsing the whole file first stops the program before
# anything runs, with the same LoadError that include throws.
function check_syntax(path)
    parsed = Meta.parseall(read(path, String); filename = MAIN)
    line = 1
    for statement in parsed.args
        statement isa LineNumberNode && (line = statement.line)
        if statement isa Expr && statement.head in (:error, :incomplete) && first(statement.args) isa Meta.ParseError
            throw(LoadError(path, line, first(statement.args)))
        end
    end
end

# The line and column where the parser found the first problem, or the statement's line if it gives none.
function syntax_location(error, line)
    detail = error.detail
    try
        diagnostic = first(detail.diagnostics)
        return (diagnostic.message, Base.JuliaSyntax.source_location(detail.source, diagnostic.first_byte)...)
    catch
        return (first(split(sprint(showerror, error), '\n')), line, "")
    end
end

function report_syntax_error(error, line)
    summary, line, column = syntax_location(error, line)
    column_pair = column == "" ? () : ("start_column", column)
    send("error_raised", "syntax", line, string(nameof(typeof(error))), summary,
        "file", MAIN, column_pair..., "raw", "ERROR: " * sprint(showerror, error))
end

function report_runtime_error(error, backtrace)
    frames = stack(backtrace)
    line = isempty(frames) ? "" : first(frames).line
    type = string(nameof(typeof(error)))
    send("error_raised", "runtime", line, type, message(error), "file", MAIN, "raw", "ERROR: " * sprint(showerror, error))
    for frame in frames
        send("error_frame_added", frame.line, MAIN, frame.name)
    end
end

function report(error, backtrace)
    error isa InterruptException && return
    if error isa LoadError && basename(error.file) == MAIN
        if error.error isa Meta.ParseError
            report_syntax_error(error.error, error.line)
        else
            report_runtime_error(error.error, backtrace)
        end
    else
        report_runtime_error(error, backtrace)
    end
end

function main(into::Module = Main)
    try
        check_syntax(abspath(MAIN))
        Main.TraceLines.run(abspath(MAIN), into)
    catch error
        report(error, catch_backtrace())
        rethrow()
    end
end

end

include(joinpath(@__DIR__, "trace-lines.jl"))
