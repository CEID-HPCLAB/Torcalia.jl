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

module Torcalia

include("./runtime.jl")
import .runtime: add_worker, argo_barrier, argo_init, ctx, filter, finalize, get, gettime, init, input,
                 kw_input, launch, map, mapReduce, mapPairs, mapPairsReduce,
                 map_async, pdsm_alloc, ready, reduce, remove_worker, result, 
                 scan, set_logger_level, shw_alloc, spmd, starmap,
                 starmap_async, submit, wait,
                 AsyncResult, DistributionPolicy, Future, TaskPriority, TaskPriorityLevel

export add_worker, argo_barrier, argo_init, gettime, init, input, kw_input,
       mapReduce, mapPairs, mapPairsReduce, map_async, pdsm_alloc, ready, 
       remove_worker, result, scan, set_logger_level,
       shw_alloc, spmd, starmap, starmap_async, submit, submit_wait,
       Future, TaskPriority, TaskPriorityLevel

# The following queries initialize MPI on first use if the runtime system has not been launched yet (see `runtime._mpi_init()`);
# with ArgoDSM, call `argo_init` before any of them

"""
    node_id()::Int

Returns the rank of the calling MPI process.
"""
node_id() = (runtime._mpi_init(); Int(runtime.ctx[].rank))

"""
    num_nodes()::Int

Returns the total number of MPI processes used by the `Torcalia` runtime.
"""
num_nodes() = (runtime._mpi_init(); Int(runtime.ctx[].num_procs))

"""
    num_local_workers()::Int

Returns the number of worker threads per MPI process.
"""
num_local_workers() = (runtime._mpi_init(); Int(runtime.TORCALIA_NUM_WORKERS[]))

"""
    num_workers()::Int

Returns the total number of worker threads used by the `Torcalia` runtime.
"""
num_workers() = (runtime._mpi_init(); Int(runtime.ctx[].num_procs) * Int(runtime.TORCALIA_NUM_WORKERS[]))

"""
    worker_local_id()::Int

Returns the ID of the calling worker thread within its MPI process.
"""
worker_local_id() = (runtime._mpi_init(); Int(runtime._torcalia_tls_get_id()))

"""
    worker_id()::Int

Returns the global ID of the calling worker thread across all MPI processes.

!!! note
    When `Torcalia` is launched with ``N`` MPI processes, each running ``T`` worker threads, calling `worker_id` from
    the ``k``-th worker thread of the MPI process with rank ``r`` returns ``r`` * ``T`` + ``k``, where ``0 \\leq r < N``
    and ``1 \\leq k \\leq T``.

    For example, with ``2`` MPI processes and ``4`` worker threads per process, calling `worker_id` from the third
    worker thread on `MPI rank 1` returns ``1 * 4 + 3 = 7``.
"""
worker_id() = (runtime._mpi_init(); Int(runtime.ctx[].rank) * Int(runtime.TORCALIA_NUM_WORKERS[]) + Int(runtime._torcalia_tls_get_id()))

"""
    enable_stealing()

Activates the inter-node work stealing mechanism.
"""
enable_stealing() = (runtime._enable_stealing())

"""
    disable_stealing()

Deactivates the inter-node work stealing mechanism.
"""
disable_stealing() = (runtime._disable_stealing())

"""
    is_stealing_enabled()::Bool

Returns `true` if the inter-node work stealing mechanism is enabled, and `false` otherwise.
"""
is_stealing_enabled()::Bool = (runtime._get_stealing_status())

"""
    set_scheduling_policy(policy::Symbol, weights::Union{Vector{Int}, Nothing} = nothing)

Sets the task scheduling policy used by the `Torcalia` runtime.

The `policy` argument specifies the scheduling policy and must be one of the following `Symbols`:

- `:ROUND_ROBIN`: Distributes tasks across MPI processes in a round-robin (cyclic) fashion.

- `:WRR`: Distributes tasks according to the specified `weights`, with one weight per MPI process.

- `:LOCAL`: Assigns each task to the MPI process that submitted it.

- `:RANDOM`: Assigns each task to a randomly selected MPI process.

The `weights` argument is used only when `policy` is `:WRR`. It must be a vector of integers, with each element
specifying the relative computational capacity of the corresponding MPI node. These weights determine the proportion of
tasks assigned to each node.

For example, given four MPI nodes and weights `[1, 1, 2, 3]`, tasks are distributed according to a `1:1:2:3` ratio.
Thus, nodes `0` and `1` receive an equal share of tasks, node `2` receives twice as many tasks as either node `0` or
node `1`, and node `3` receives three times as many tasks, assuming a sufficiently large number of tasks (see
[Task Scheduling Policies](#Task-Scheduling-Policies)).

For all other policies, `weights` is ignored.

!!! tip
    Standard *round-robin* scheduling is a special case of `WRR` in which all MPI nodes are assigned an equal weight of
    `1`.
"""
set_scheduling_policy(policy::Symbol, weights::Union{Vector{Int}, Nothing} = nothing) = (runtime._set_scheduling_policy(policy, weights))

"""
    get_scheduling_policy()::Torcalia.DistributionPolicy

Returns the task scheduling policy used by the `Torcalia` runtime environment.
"""
get_scheduling_policy()::DistributionPolicy = (runtime._get_scheduling_policy())

"""
    submit_wait(func::Function, args...; kwargs...)

Implements the *submit-wait* pattern by submitting `func` for execution with the provided positional (`args`) and
keyword (`kwargs`) arguments, waiting for the submitted task to complete, and returning its result.
"""
function submit_wait(func, args...; kwargs...)
    task = submit(func, args...; kwargs...)
    
    wait(task)
    
    result(task)
end

"""
    init(func::Function; MPI_finalize::Bool = true)

Initializes the `Torcalia` runtime and launches `func` as the primary application task on the main thread of the MPI
process with rank 0 (master process). When `func` completes, the runtime shuts down. If `MPI_finalize` is `true` (the
default), the underlying MPI environment is also finalized; otherwise, MPI remains active. This allows the library to be
initialized and shut down multiple times within the same application. For further details, see
[this example](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/mpi_interoperability.jl).
"""
function init(func::Function; MPI_finalize::Bool = true)
    init()  

    launch(func) 
    
    finalize(MPI_finalize) 
end

end