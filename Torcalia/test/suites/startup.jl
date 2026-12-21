#=
 * ==================================================================================
 * Torcalia.jl — An MPI-based Runtime System for Asynchronous Task Parallelism in Julia
 * ==================================================================================
 * This file is part of Torcalia, an MPI-based runtime system for asynchronous
 * many task (AMT) parallelism in Julia across both shared and distributed memory
 * platforms, developed at the High Performance Computing Laboratory (HPCLAB)
 * at the Computer Engineering & Informatics Department (CEID),
 * University of Patras, Greece.
 *
 * Repository: https://github.com/CEID-HPCLAB/Torcalia.jl
 *
 * Authors: Argiris Sofotasios (CEID-HPCLAB)
 * License: MIT License — see the LICENSE file in the repository root.
 * ==================================================================================
=#

"""
Checks performed when the Torcalia package is loaded, before the runtime is launched.

Executed once, as a single Julia process without `mpiexec`; each check launches its own Julia process.
"""

using Test

const PROJECT = dirname(Base.active_project())

"""
    run_julia(threads::String, code::String)::Tuple{Bool, String}

Runs `code` in a new Julia process launched with `--threads=threads`, and returns 
whether the process exited successfully together with its combined output.
"""
function run_julia(threads::String, code::String)::Tuple{Bool, String}
    cmd = `$(Base.julia_cmd()) --startup-file=no --project=$PROJECT --threads=$threads -e $code`
    out = IOBuffer()
    
    proc = run(pipeline(ignorestatus(cmd); stdout = out, stderr = out))
    
    success(proc), String(take!(out))
end

@testset "startup checks" begin
    @testset "loading never terminates the Julia session" begin
        # Since Julia 1.12, a plain `julia` starts with one interactive thread
        ok, output = run_julia("1,1", "import Torcalia; println(\"still alive\")")
        
        ok || println(output)
        
        @test ok
        @test occursin("still alive", output)
    end

    @testset "interactive threads are rejected by init" begin
        code = """
            import Torcalia
            try
                Torcalia.init(() -> nothing)
                println("init returned")
            catch err
                println("init threw: ", sprint(showerror, err))
            end
        """

        ok, output = run_julia("1,1", code)

        occursin("init threw", output) || println(output)

        @test occursin("init threw", output)
        @test occursin("does not support interactive threads", output)
        @test !occursin("init returned", output)
    end

    @testset "using Torcalia keeps the functions of Base usable" begin
        code = """
            using Torcalia
            @assert map(x -> x + 1, [1, 2]) == [2, 3]
            @assert filter(iseven, 1:4) == [2, 4]
            @assert reduce(+, 1:4) == 10
            @assert get(Dict(:a => 1), :a, 0) == 1
            println("Base functions usable")
        """

        ok, output = run_julia(VERSION >= v"1.12" ? "1,0" : "1", code)

        ok || println(output)

        @test ok
        @test occursin("Base functions usable", output)
    end

    @testset "the API reports that the runtime has not been launched" begin
        code = """
            import Torcalia
            try
                Torcalia.submit(sqrt, 2.0)
                println("submit returned")
            catch err
                println("submit threw: ", sprint(showerror, err))
            end
        """

        ok, output = run_julia(VERSION >= v"1.12" ? "1,0" : "1", code)

        occursin("submit threw", output) || println(output)

        @test occursin("the runtime has not been launched", output)
    end

    @testset "loading Torcalia keeps the logging of the application" begin
        ok, output = run_julia(VERSION >= v"1.12" ? "1,0" : "1", "import Torcalia; @info \"application message\" value = 42")

        ok || println(output)

        @test ok
        @test occursin("application message", output)
        @test occursin("value = 42", output)
    end

    @testset "default threadpool only" begin
        ok, output = run_julia(VERSION >= v"1.12" ? "1,0" : "1", "import Torcalia; Torcalia.init(() -> nothing)")
        
        ok || println(output)
        
        @test ok
    end
end