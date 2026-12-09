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
Shared helpers for the Torcalia test suites.

Every suite is a standalone program launched with `mpiexec` by `runtests.jl`.
The tests are executed inside the primary application task (on MPI rank 0),
and the process exit code reports the outcome to the test driver.
"""

using Test
using Logging

import Torcalia as Torc

Torc.set_logger_level(Logging.Warn)

const TEST_FAILED = Ref{Bool}(false)

"""
    run_torcalia_tests(body::Function, name::AbstractString)

Initializes the Torcalia runtime, runs `body` inside a `@testset` as the primary application
task on MPI rank 0, shuts the runtime down, and exits with status 1 if any test failed.
"""
function run_torcalia_tests(body::Function, name::AbstractString)
    function main()
        label = "$name [np = $(Torc.num_nodes()), workers/node = $(Torc.num_local_workers())]"
        
        try
            @testset "$label" begin
                body()
            end
        catch err
            TEST_FAILED[] = true
            
            err isa Test.TestSetException || showerror(stderr, err, catch_backtrace())
        end
    end

    Torc.init(main)

    flush(stdout); flush(stderr)
    
    exit(TEST_FAILED[] ? 1 : 0)
end

whereami()::Int = Torc.node_id()
square(x::Int)::Int = x^2
sleepy_whereami(t::Float64)::Int = (sleep(t); Torc.node_id())