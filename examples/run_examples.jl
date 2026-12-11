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
Runs every example in this directory with the number of MPI processes and Julia threads
stated in its own header (the `Run:` line for Julia >= v1.12) and reports which examples succeeded.

Used by the `Examples` CI workflow; it can also be run locally from the repository root:

    julia --project=Torcalia examples/run_examples.jl [--max-procs N] [--timeout S] [filter ...]

- `--max-procs N`: caps the number of MPI processes of each example (default: no cap)
- `--timeout S`: per-example timeout in seconds (default: 600)
- `filter ...`: substrings of example paths; when given, only matching examples are run
"""

using MPI

const EXAMPLES_DIR = @__DIR__

const SKIP = Dict(
    "flux_measurement/pipeline.jl" => "requires a ~20 GiB FITS dataset and extra packages",
)

const LIBARGO = joinpath(@__DIR__, "..", "Torcalia", "src", "argodsm", "lib", "libargo.so")

if !isfile(LIBARGO)
    for ex in ("distributed-shared-memory/dsm.jl", "distributed-shared-memory/dsm_sum.jl")
        SKIP[ex] = "requires the ArgoDSM library (run ArgoDSM/build.sh)"
    end
end

"""
    parse_args(args::Vector{String})

Parses the command-line arguments and returns `(max_procs, timeout, filters)`.
"""
function parse_args(args::Vector{String})
    max_procs = typemax(Int); timeout = 600; filters = String[]
    
    i = 1
    
    while i <= length(args)
        if args[i] == "--max-procs"
            max_procs = parse(Int, args[i += 1])
        
        elseif args[i] == "--timeout"
            timeout = parse(Int, args[i += 1])
        
        else
            push!(filters, args[i])
        end
        
        i += 1
    end
    
    max_procs, timeout, filters
end

"""
    run_config(path::AbstractString)::Tuple{Int, Int}

Extracts the launch configuration `(nprocs, nthreads)` from the `Run:` line that follows
`Julia >= v1.12` in the header of the example at `path`.
"""
function run_config(path::AbstractString)::Tuple{Int, Int}
    lines = readlines(path)
    
    idx = findfirst(l -> occursin("Julia >= v1.12", l), lines)
    isnothing(idx) && error("no `Julia >= v1.12` run line found in $path")
    
    run_line = lines[findnext(l -> occursin("Run:", l), lines, idx)]
    
    np = parse(Int, match(r"-n\s+(\d+)", run_line)[1])
    nt = parse(Int, match(r"--threads\s+(\d+)", run_line)[1])
    
    np, nt
end

"""
    threads_flag(nthreads::Int)::String

Returns the value of the `--threads` option for `nthreads` threads per process
(`N,0` for Julia >= 1.12, which starts one interactive thread by default, and `N` otherwise).
"""
threads_flag(nthreads::Int)::String = VERSION >= v"1.12" ? "$nthreads,0" : "$nthreads"

"""
    main(args::Vector{String})::Bool

Runs the selected examples and prints a summary. Returns `true` if no example failed or timed out.
"""
function main(args::Vector{String})::Bool
    max_procs, timeout, filters = parse_args(args)
    project = dirname(Base.active_project())

    examples = sort([relpath(joinpath(root, f), EXAMPLES_DIR)
                     for (root, _, files) in walkdir(EXAMPLES_DIR) for f in files
                     if endswith(f, ".jl") && joinpath(root, f) != @__FILE__])
    
    isempty(filters) || filter!(e -> any(f -> occursin(f, e), filters), examples)

    results = Tuple{String, Symbol, Float64}[]

    for ex in examples
        if haskey(SKIP, ex)
            @info "Skipping $ex: $(SKIP[ex])"
            
            push!(results, (ex, :skipped, 0.0)); continue
        end

        np, nt = run_config(joinpath(EXAMPLES_DIR, ex))
        np = min(np, max_procs)

        julia = `$(Base.julia_cmd()) --startup-file=no --project=$project --threads=$(threads_flag(nt)) $(basename(ex))`
        cmd = Cmd(`$(MPI.mpiexec()) -n $np $julia`; dir = dirname(joinpath(EXAMPLES_DIR, ex)))

        println("\n", "="^80, "\n▶ $ex  (MPI processes = $np, threads = $nt)\n", "="^80); flush(stdout)
        
        t0 = time()
        
        proc = run(pipeline(ignorestatus(cmd); stdout = stdout, stderr = stderr); wait = false)

        status = if timedwait(() -> process_exited(proc), timeout; pollint = 0.5) === :timed_out
            kill(proc); sleep(2); process_exited(proc) || kill(proc, Base.SIGKILL)
            
            :timeout
        else
            success(proc) ? :passed : :failed
        end
        
        push!(results, (ex, status, time() - t0))
        
        println("◀ $ex: $status ($(round(time() - t0, digits = 1)) s)"); flush(stdout)
    end

    println("\n", "="^80, "\nSummary\n", "="^80)
    
    for (ex, status, t) in results
        println(rpad(ex, 60), rpad(string(status), 10), status === :skipped ? "" : "$(round(t, digits = 1)) s")
    end

    nfailed = count(r -> r[2] in (:failed, :timeout), results)
    
    println("\n$(count(r -> r[2] === :passed, results)) passed, $nfailed failed, $(count(r -> r[2] === :skipped, results)) skipped")
    
    nfailed == 0
end

main(ARGS) || exit(1)