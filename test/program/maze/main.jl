include("maze.jl")

move()
if can_move()
    turn_left()
else
    turn_right()
end
println("finished")
exit(3)
