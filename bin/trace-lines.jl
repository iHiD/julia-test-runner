# Runs a student's main.jl one top-level statement at a time, as include does, with calls
# added that send each line it runs and each variable it sets to the caller on the calls pipe.
# The caller's calls pipe is in INTEROP_CALLS. Without it, the file is included as written.

module TraceLines

# The calls that the rewritten program makes as it runs.
module Events

const MAIN = "main.jl"
const LINE_LIMIT = 10_000
const VALUE_LIMIT = 100

# Writes a field as the pipe needs it, with \t, \n, \r and \\ in place of a tab, a new line,
# a carriage return and a backslash.
function write_escaped(io, text::String)
    for char in text
        char == '\\' ? write(io, "\\\\") : char == '\t' ? write(io, "\\t") :
        char == '\n' ? write(io, "\\n") : char == '\r' ? write(io, "\\r") : write(io, char)
    end
end

# The interop layer opens its own handle on the same pipe, so each event is flushed at once
# to keep it in order with the world calls.
const pipe = Ref{Union{IO,Nothing}}(nothing)
const lines_sent = Ref(0)
const stopped = Ref(false)
# A line that runs again straight after itself, such as a one-line loop, is sent once, and the
# variables it sets in between join that one run.
const last_line = Ref(0)

function send(name, fields...)
    io = pipe[]
    io === nothing && return
    buffer = IOBuffer()
    write(buffer, '@', name)
    for field in fields
        write(buffer, '\t')
        write_escaped(buffer, string(field))
    end
    write(buffer, '\n')
    write(io, take!(buffer))
    flush(io)
end

function line(number)
    stopped[] && return nothing
    last_line[] == number && return nothing
    if lines_sent[] == LINE_LIMIT
        stopped[] = true
        send("lines_stopped", number)
        return nothing
    end
    lines_sent[] += 1
    last_line[] = number
    send("line_started", number)
    nothing
end

# Julia names an anonymous function "#5#6" or similar, and repr shows it as var"#5#6"().
function value_text(@nospecialize(value))
    if value isa Function
        name = string(nameof(value))
        return startswith(name, "#") ? "anonymous function" : name
    end
    text = try
        repr(value; context = :limit => true)
    catch
        "?"
    end
    length(text) > VALUE_LIMIT ? first(text, VALUE_LIMIT) * "…" : text
end

function var(number, name, @nospecialize(value))
    stopped[] && return nothing
    send("variable_changed", number, name, value_text(value))
    nothing
end

end

using .Events: MAIN, pipe, line, var

# The rewriter runs once, on a small tree, so Julia interprets it. Compiling it took longer
# than running it.
Base.Experimental.@compiler_options compile=min optimize=0 infer=false

is_main(node::LineNumberNode) = node.file !== nothing && basename(string(node.file)) == MAIN
# Macros make hygienic names that start with "#", and Julia's own start with "__".
# A name made only of underscores, as in for _ in 1:3, can't be read.
hidden(name) = startswith(string(name), '#') || startswith(string(name), "__") || all(==('_'), string(name))

flatten(lists) = reduce(vcat, lists; init = Symbol[])

# The variables an assignment sets. a[1] = x and a.b = x change a.
function assigned(lhs)
    lhs isa Symbol && return hidden(lhs) ? Symbol[] : [lhs]
    lhs isa Expr || return Symbol[]
    lhs.head in (:tuple, :parameters) && return flatten(assigned.(lhs.args))
    lhs.head in (:(::), :ref, :., :(...)) && return assigned(lhs.args[1])
    Symbol[]
end

function parameters(signature)
    signature isa Symbol && return [signature]
    signature isa Expr || return Symbol[]
    signature.head == :where && return parameters(signature.args[1])
    signature.head == :(::) && length(signature.args) == 2 && return parameters(signature.args[1])
    signature.head == :call && return in_order(signature.args[2:end])
    signature.head == :tuple && return in_order(signature.args)
    Symbol[]
end

# The parser puts the keyword arguments first. They are sent after the others, in the order written.
is_keywords(arg) = arg isa Expr && arg.head == :parameters
in_order(args) = flatten(argument.([filter(!is_keywords, args); filter(is_keywords, args)]))

function argument(arg)
    arg isa Symbol && return hidden(arg) ? Symbol[] : [arg]
    arg isa Expr || return Symbol[]
    arg.head in (:kw, :(::), :(...)) && return argument(arg.args[1])
    arg.head == :parameters && return flatten(argument.(arg.args))
    Symbol[]
end

var_calls(number, names) = [:($var($number, $(QuoteNode(name)), $name)) for name in names]

const ASSIGNMENTS = (:(=), :+=, :-=, :*=, :/=, :\=, :^=, :%=, :÷=, :|=, :&=, :⊻=, :<<=, :>>=, :>>>=, :.=)
# Inside these, = names a field, a keyword or a loop variable, and sets no variable.
const NAMING = (:tuple, :generator, :comprehension, :filter, :flatten)
# These are left as they are.
const UNTOUCHED = (:struct, :quote, :macro, :module, :import, :using, :export, :kw, :parameters, :meta, :inert)

is_function_definition(ex) = ex.head in (:function, :(->)) ||
    (ex.head == :(=) && is_signature(ex.args[1]))
is_signature(lhs) = lhs isa Expr && (lhs.head in (:call, :where) ||
    (lhs.head == :(::) && length(lhs.args) == 2 && is_signature(lhs.args[1])))

# A call such as push!(list, x) changes its first argument.
function changed_by_call(ex)
    ex isa Expr && ex.head == :call && length(ex.args) >= 2 || return Symbol[]
    callee = ex.args[1]
    callee isa Symbol && endswith(string(callee), "!") || return Symbol[]
    target = ex.args[2]
    target isa Symbol && !hidden(target) ? [target] : Symbol[]
end

# Keeps the expression's value, so a rewritten last statement still gives its block's value.
# A begin block adds no scope, which keeps total += i inside a loop working on the right total.
function then_report(ex, number, names)
    isempty(names) && return ex
    result = gensym("value")
    Expr(:block, :($result = $ex), var_calls(number, names)..., result)
end

# A function's stack frame takes its file and line from the first marker in its body, so the
# calls that send the parameters go after it.
function with_parameters(body, number, names)
    if body isa Expr && body.head == :block && !isempty(body.args) && first(body.args) isa LineNumberNode
        return Expr(:block, first(body.args), var_calls(number, names)..., body.args[2:end]...)
    end
    Expr(:block, var_calls(number, names)..., body)
end

# Rewrites ex. number is the line of main.jl that the expression is on, or 0 outside main.jl.
function rewrite(ex, number)
    ex isa Expr || return ex
    head = ex.head
    if head in (:block, :toplevel)
        args = Any[]
        current = number
        for (index, arg) in enumerate(ex.args)
            if arg isa LineNumberNode
                push!(args, arg)
                current = is_main(arg) ? arg.line : 0
                # The parser leaves a marker for a function's signature and a loop's end with
                # no statement after it. Those lines don't run as code.
                next = index < length(ex.args) ? ex.args[index+1] : nothing
                current > 0 && next !== nothing && !(next isa LineNumberNode) && push!(args, :($line($current)))
            else
                rewritten = rewrite(arg, current)
                current > 0 && (rewritten = then_report(rewritten, current, changed_by_call(arg)))
                push!(args, rewritten)
            end
        end
        return Expr(head, args...)
    elseif is_function_definition(ex)
        length(ex.args) == 2 || return ex
        signature, body = ex.args
        body = rewrite(body, number)
        names = parameters(signature)
        number > 0 && !isempty(names) && (body = with_parameters(body, number, names))
        return Expr(head, signature, body)
    elseif head in ASSIGNMENTS && number > 0
        return then_report(Expr(head, ex.args[1], rewrite(ex.args[2], number)), number, assigned(ex.args[1]))
    elseif head in (:local, :global, :const) && number > 0 && length(ex.args) == 1 &&
           ex.args[1] isa Expr && ex.args[1].head in ASSIGNMENTS
        assignment = ex.args[1]
        names = assigned(assignment.args[1])
        declared = Expr(head, Expr(assignment.head, assignment.args[1], rewrite(assignment.args[2], number)))
        return Expr(:block, declared, var_calls(number, names)..., names...)
    elseif head == :for && number > 0
        spec, body = ex.args
        specs = spec.head == :block ? spec.args : [spec]
        names = flatten([assigned(s.args[1]) for s in specs if s isa Expr])
        return Expr(:for, spec, Expr(:block, :($line($number)), var_calls(number, names)..., rewrite(body, number)))
    elseif head == :while && number > 0
        return Expr(:while, Expr(:block, :($line($number)), rewrite(ex.args[1], number)), rewrite(ex.args[2], number))
    elseif head == :let
        bindings, body = ex.args
        binds = bindings isa Expr && bindings.head == :block ? bindings.args : [bindings]
        names = flatten([b isa Expr && b.head == :(=) ? assigned(b.args[1]) : assigned(b) for b in binds])
        body = rewrite(body, number)
        number > 0 && !isempty(names) && (body = Expr(:block, var_calls(number, names)..., body))
        return Expr(:let, bindings, body)
    elseif head in NAMING
        return Expr(head, [arg isa Expr && arg.head == :(=) ? arg : rewrite(arg, number) for arg in ex.args]...)
    elseif head in UNTOUCHED
        return ex
    else
        return Expr(head, [rewrite(arg, number) for arg in ex.args]...)
    end
end

# Runs the file as include would: each top-level statement is expanded and run before the
# next is read, because a statement can use a macro or a function that an earlier one made.
function run(path = abspath(MAIN))
    calls = get(ENV, "INTEROP_CALLS", "")
    isempty(calls) && return Base.include(Main, path)
    pipe[] = open(calls, "w")

    parsed = Meta.parseall(read(path, String); filename = path)
    number = 0
    task_local_storage(:SOURCE_PATH, path) do
        for statement in parsed.args
            if statement isa LineNumberNode
                number = is_main(statement) ? statement.line : 0
                continue
            end
            try
                expanded = macroexpand(Main, statement)
                traced = rewrite(Expr(:block, LineNumberNode(number, Symbol(path)), expanded), number)
                Core.eval(Main, Expr(:toplevel, traced.args...))
            catch error
                # include reports an error in the file it ran as a LoadError, with the
                # error's own stack.
                rethrow(LoadError(path, number, error))
            end
        end
    end
    nothing
end

end

if abspath(PROGRAM_FILE) == @__FILE__
    empty!(ARGS)
    TraceLines.run()
end
