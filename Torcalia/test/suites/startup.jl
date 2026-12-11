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
    load_torcalia(threads::String)::Tuple{Bool, String}

Loads Torcalia in a new Julia process launched with `--threads=threads`, and returns 
whether the process exited successfully together with its combined output.
"""
function load_torcalia(threads::String)::Tuple{Bool, String}
    cmd = `$(Base.julia_cmd()) --startup-file=no --project=$PROJECT --threads=$threads -e "import Torcalia"`
    out = IOBuffer()
    
    proc = run(pipeline(ignorestatus(cmd); stdout = out, stderr = out))
    
    success(proc), String(take!(out))
end

@testset "startup checks" begin
    @testset "interactive threads are rejected" begin
        ok, output = load_torcalia("1,1")
        
        @test !ok
        @test occursin("does not support interactive threads", output)
    end

    @testset "default threadpool only" begin
        ok, output = load_torcalia(VERSION >= v"1.12" ? "1,0" : "1")
        
        ok || println(output)
        
        @test ok
    end
end