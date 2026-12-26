include("interop.jl")

module Maze

import ..Interop

export move, turn_left, turn_right, can_move

function move()
    Interop.exec("move")
    nothing
end

function turn_left()
    Interop.exec("turn_left")
    nothing
end

function turn_right()
    Interop.exec("turn_right")
    nothing
end

function can_move()
    Interop.exec("can_move") == "true"
end

end

using .Maze
