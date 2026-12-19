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
Test driver for the Torcalia test suite.

The Torcalia runtime can be initialized only once per process (`Torcalia.init` also
finalizes MPI), and its behavior depends on the number of MPI processes and on the
number of Julia threads per process. Therefore, every test suite in `suites/` is a
standalone program that is launched with `mpiexec` under several configurations
(MPI processes × threads per process).

Environment variables:
- `TORCALIA_TEST_CONFIGS`: comma-separated list of `<nprocs>x<nthreads>` entries (default: "1x1,1x2,2x2,2x3,3x2")
- `TORCALIA_TEST_TIMEOUT`: per-run timeout in seconds (default: 900)
- `TORCALIA_TEST_SUITES`: comma-separated subset of suites to run (default: all suites)
"""

using Test
using MPI

const SUITES_DIR = joinpath(@__DIR__, "suites")
const PROJECT    = dirname(Base.active_project())
const TIMEOUT    = parse(Int, get(ENV, "TORCALIA_TEST_TIMEOUT", "900"))

"""
    parse_configs(spec::AbstractString)::Vector{Tuple{Int, Int}}

Parses a comma-separated list of `<nprocs>x<nthreads>` entries (e.g., "1x1,2x3") into a vector of `(nprocs, nthreads)` tuples.
"""
function parse_configs(spec::AbstractString)::Vector{Tuple{Int, Int}}
    configs = Tuple{Int, Int}[]
    
    for entry in split(spec, ',', keepempty = false)
        np, nt = parse.(Int, split(strip(entry), 'x'))
        push!(configs, (np, nt))
    end
    
    configs
end

const CONFIGS = parse_configs(get(ENV, "TORCALIA_TEST_CONFIGS", "1x1,1x2,2x2,2x3,3x2"))

const STANDALONE_SUITES = ["aqua.jl", "startup.jl", "failures.jl"]

const SERIAL_SUITES = ["unit.jl"]

const RUNTIME_SUITES = ["tasks.jl", "skeletons.jl", "distributed.jl"]

const MULTIPROCESS_SUITES = ["workers.jl"]

const ARGODSM_SUITES = ["argodsm.jl"]

const LIBARGO = joinpath(@__DIR__, "..", "src", "argodsm", "lib", "libargo.so")

const SELECTED = let s = get(ENV, "TORCALIA_TEST_SUITES", "")
    isempty(strip(s)) ? vcat(STANDALONE_SUITES, SERIAL_SUITES, RUNTIME_SUITES, MULTIPROCESS_SUITES, ARGODSM_SUITES) : [endswith(x, ".jl") ? x : x * ".jl" for x in strip.(split(s, ','))]
end

"""
    threads_flag(nthreads::Int)::String

Returns the value of the `--threads` option for `nthreads` threads per process.

Julia >= 1.12 starts one interactive thread by default, which Torcalia does not support,
so it is explicitly disabled (`N,0`). Earlier versions start no interactive threads by default (`N`).
"""
threads_flag(nthreads::Int)::String = VERSION >= v"1.12" ? "$nthreads,0" : "$nthreads"

"""
    run_suite(file::AbstractString, nprocs::Int, nthreads::Int; mpi::Bool = true)::Bool

Launches `suites/file` with `nprocs` MPI processes and `nthreads` Julia threads per process
(no interactive threads), and returns `true` if every process exited successfully within
`TORCALIA_TEST_TIMEOUT` seconds.

With `mpi = false`, the suite is launched as a single Julia process without `mpiexec`.
"""
function run_suite(file::AbstractString, nprocs::Int, nthreads::Int; mpi::Bool = true)::Bool
    path = joinpath(SUITES_DIR, file)

    julia = `$(Base.julia_cmd()) --startup-file=no --project=$PROJECT --threads=$(threads_flag(nthreads)) $path`
    cmd = mpi ? `$(MPI.mpiexec()) -n $nprocs $julia` : julia

    cmd = addenv(cmd, "JULIA_NUM_THREADS" => string(nthreads),
                      "TORCALIA_STEALING" => "false",
                      "TORCALIA_DISTRIBUTION_POLICY" => "ROUND_ROBIN")

    @info "Running $file with $nprocs MPI process(es) × $nthreads thread(s)"
    
    t0 = time()
    
    proc = run(pipeline(ignorestatus(cmd); stdout = stdout, stderr = stderr); wait = false)

    if timedwait(() -> process_exited(proc), TIMEOUT; pollint = 0.5) === :timed_out
        @error "$file (np = $nprocs, threads = $nthreads) timed out after $TIMEOUT s — killing it"
        
        kill(proc); sleep(2); process_exited(proc) || kill(proc, Base.SIGKILL)
        
        return false
    end

    ok = success(proc)
    
    @info "$file (np = $nprocs, threads = $nthreads) $(ok ? "passed" : "FAILED") in $(round(time() - t0, digits = 1)) s"
    
    ok
end

@testset "Torcalia.jl" begin
    for file in STANDALONE_SUITES
        file in SELECTED || continue
        
        @testset "$file" begin
            @test run_suite(file, 1, 1; mpi = false)
        end
    end
    
    for file in SERIAL_SUITES
        file in SELECTED || continue
        
        @testset "$file" begin
            @test run_suite(file, 1, 2)
        end
    end

    for (np, nt) in CONFIGS, file in RUNTIME_SUITES
        file in SELECTED || continue
        
        @testset "$file [np = $np, threads = $nt]" begin
            @test run_suite(file, np, nt)
        end
    end

    for (np, nt) in CONFIGS, file in MULTIPROCESS_SUITES
        (file in SELECTED && np > 1) || continue
        
        @testset "$file [np = $np, threads = $nt]" begin
            @test run_suite(file, np, nt)
        end
    end

    for (np, nt) in CONFIGS, file in ARGODSM_SUITES
        (file in SELECTED && np > 1) || continue

        @testset "$file [np = $np, threads = $nt]" begin
            if isfile(LIBARGO)
                @test run_suite(file, np, nt)
            else
                @info "Skipping $file: the ArgoDSM library is not built (run ArgoDSM/build.sh)"
                @test_skip run_suite(file, np, nt)
            end
        end
    end
end