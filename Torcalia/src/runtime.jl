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

module runtime

include("config.jl")    
using .config

include("logger.jl")    
import .logger:init_logger, set_logger_level

include("argodsm/bindings.jl")
using .ArgoDSMBindings

using MPI

using ThreadPinning

include("vendor/msqueue.jl")

using DataStructures

using Logging

using Match
using Printf
using Serialization
using Crayons

mutable struct MPIContext{T}
    comm::T
    rank::UInt
    num_procs::UInt
end

const ctx = Ref{MPIContext}()

const TORCALIA_STARTUP_ERROR = Ref{Union{String, Nothing}}(nothing)

# Number of Julia worker threads per MPI process
const TORCALIA_NUM_WORKERS = Ref{UInt}(0)

const TORCALIA_USE_MANAGER = Ref{Bool}(false)
const TORCALIA_INIT_NODES = Ref{Int}(0)
const TORCALIA_MPI_READY = Ref{Bool}(false)

const TORCALIA_STEALING_ENABLED = Ref{Bool}(false)

# Polling interval between consecutive checks for incoming MPI messages by the manager thread
const TORCALIA_MANAGER_YIELDTIME = Ref{Float64}(0.01)

# Delay before a worker thread retries task retrieval in the dispatch loop when no tasks were available in the previous iteration
const TORCALIA_WORKER_YIELDTIME = Ref{Float64}(0.01)

# Time (in nanoseconds) an idle worker spins before going to sleep (`TORCALIA_BLOCKTIME` env variable, in seconds)
const TORCALIA_BLOCKTIME_NS = Ref{UInt64}(100_000)

# Maximum number of tasks handed to a thief by a single stealing request (`TORCALIA_STEAL_MAX` env variable)
const TORCALIA_STEAL_MAX = Ref{Int}(8)

"""
    Torcalia.DistributionPolicy

Task scheduling policies of the `Torcalia` runtime, returned by `get_scheduling_policy`: `ROUND_ROBIN`, `LOCAL`,
`RANDOM`, and `WRR`. They correspond to the `Symbol` and `String` values accepted by `set_scheduling_policy` and the
`TORCALIA_DISTRIBUTION_POLICY` environment variable.
"""
@enum DistributionPolicy ROUND_ROBIN LOCAL RANDOM WRR

const TORCALIA_DISTRIBUTION_POLICY = Ref{DistributionPolicy}()

const node_weights = Ref(Int[]); node_weights_cumsum =  Ref(Int[])

"""
    _set_policy(policy::DistributionPolicy, weights::Union{Vector{Int}, Nothing})

Sets the task scheduling policy used by the Torcalia runtime engine.

The `policy` argument specifies the scheduling policy and must be one of the following symbols:
- `:ROUND_ROBIN`: Distributes tasks across MPI nodes in a round-robin (cyclic) fashion.
- `:WRR`: Distributes tasks according to the specified weights, with one weight per MPI node.
- `:LOCAL`: Assigns each task to the MPI node that submitted it.
- `:RANDOM`: Assigns each task to a randomly selected MPI node.

The `weights` argument is used only when `policy` is `:WRR`. It must be a vector of integers, with each element specifying the weight of the
corresponding MPI node. For example, with four MPI nodes and weights `[1, 1, 2, 3]`, node 0 and node 1 will receive tasks in a 1:1 ratio, 
node 2 will receive tasks in a 2:1 ratio compared to nodes 0 and 1, and node 3 will receive tasks in a 3:1 ratio compared to nodes 0 and 1. 

For all other policies, `weights` is ignored.
"""
function _set_policy(policy::DistributionPolicy, weights::Union{Vector{Int}, Nothing})
    TORCALIA_DISTRIBUTION_POLICY[] = policy
    
    if policy == WRR
        node_weights[] = weights
        node_weights_cumsum[] = cumsum(weights)
    end
end

"""
    _parse_policy(policy::Union{String, Symbol})::DistributionPolicy

Parses the specified task distribution `policy` and returns the corresponding `DistributionPolicy` enum value. If the provided policy is invalid,
the function falls back to `ROUND_ROBIN` and emits a warning.
"""
function _parse_policy(policy::Union{String, Symbol})::DistributionPolicy
    _policy = uppercase(strip(string(policy)))
    
    for _cand_policy in instances(DistributionPolicy)
        if string(_cand_policy) == _policy
            return _cand_policy
        end
    end
    
    if ctx[].rank == 0
        _supported = join([join(uppercasefirst.(split(lowercase(replace(string(inst), "_" => "-")), "-")), "-") for inst in instances(DistributionPolicy)], ", ")
        @warn "Invalid task distribution policy: $policy -> falling back to Round-Robin (supported policies: $_supported)"
    end

    DistributionPolicy(0)
end

# Maps each Julia worker thread ID to its corresponding local ID within the Torcalia runtime system (1-based)
const torcalia_tls_id = Int[]

const torcalia_tls_curr_task = Vector{Base.RefValue{Dict{Symbol, Any}}}()

# shw_ptr => (shared array, MPI.Win object)
const torcalia_shw = Dict{UInt, Tuple{Any, Any}}()

# local_shw_ptr => master_shw_ptr (pointer of the shared array on the node that created it)
const torcalia_shw_local_to_master = Dict{UInt, UInt}()

# sdm_ptr => (ArgoDSM object)
const torcalia_dsm = Dict{UInt, Any}()

# local_dsm_ptr => master_dsm_ptr (pointer of the ArgoDSM object on the node that created it)
const torcalia_dsm_local_to_master = Dict{UInt, UInt}()

const torcalia_queue = Vector{ConcurrentQueue{Union{Dict{Symbol, Any}, Nothing}}}()

const torcalia_executed = Threads.Atomic{UInt}(0) 
const torcalia_created = Threads.Atomic{UInt}(0)
const torcalia_stole = Threads.Atomic{UInt}(0)
const torcalia_steal_attempts = Threads.Atomic{UInt}(0)
const torcalia_last_node = Threads.Atomic{UInt}(0)
const torcalia_max_queue_depth = Threads.Atomic{UInt}(0)

const torcalia_stolen = Ref{UInt}(0) 

# Event ensures that a notification is not lost if notify is called before wait
# Auto-reset ensures that each notification releases at most one waiting task
# This is required because the event is waited on twice (initialization and termination)
const manager_thread_lock = Threads.Event(true) 

const completed_tasks_lock = Threads.SpinLock()
const dependent_tasks_lock = Threads.SpinLock()

const shutdown_node_flag = Ref{Bool}(false)
const torcalia_terminate_flag = Threads.Atomic{Bool}(false)

function __init__()
    # Default logging level is `Logging.Debug` (users can change it via `set_logger_level(level::LogLevel)`)
    logger.init_logger(Logging.Debug)
 
    @debug "MPI module was successfully imported"

   # Configure work stealing via the `TORCALIA_STEALING` env variable (default: disabled)
    TORCALIA_STEALING_ENABLED[] = lowercase(Base.get(ENV, "TORCALIA_STEALING", "false")) == "true"
    
    TORCALIA_MANAGER_YIELDTIME[] = (arg = tryparse(Float64, Base.get(ENV, "TORCALIA_MANAGER_YIELDTIME", "0.01"))) === nothing ? 0.01 : arg
    TORCALIA_WORKER_YIELDTIME[] = (arg = tryparse(Float64, Base.get(ENV, "TORCALIA_WORKER_YIELDTIME", "0.01"))) === nothing ? 0.01 : arg
    TORCALIA_BLOCKTIME_NS[] = round(UInt64, 1e9 * ((arg = tryparse(Float64, Base.get(ENV, "TORCALIA_BLOCKTIME", "0.0001"))) === nothing ? 0.0001 : arg))
    TORCALIA_STEAL_MAX[] = max(1, something(tryparse(Int, Base.get(ENV, "TORCALIA_STEAL_MAX", "8")), 8))
    
    # Thread-safe, multi-level (hierarchical) queue for low-priority (general-purpose) tasks
    for _ in 1:TORCALIA_QUEUE_LEVELS
        push!(torcalia_queue, ConcurrentQueue{Union{Dict{Symbol, Any}, Nothing}}())
    end
end

function _mpi_init()
    TORCALIA_MPI_READY[] && return

    # Initialize the MPI environment only if it has not been initialized yet (Required for ArgoDSM integration)
    if !MPI.Initialized()
        MPI.Init(threadlevel = MPI.THREAD_MULTIPLE)
    else
        @warn "MPI is already initialized"
    end
    
    comm = MPI.Comm_dup(MPI.COMM_WORLD)
    ctx[] = MPIContext(comm, UInt(MPI.Comm_rank(comm)), UInt(MPI.Comm_size(comm)))

    # Configure the task distribution policy via the `TORCALIA_DISTRIBUTION_POLICY` env variable (default: ROUND_ROBIN)
    # Parsed after MPI is initialized, since an invalid policy is reported by MPI rank 0 only
    TORCALIA_DISTRIBUTION_POLICY[] = _parse_policy(Base.get(ENV, "TORCALIA_DISTRIBUTION_POLICY", "ROUND_ROBIN"))

    nthreads = Threads.nthreads()
    
    multiprocess = ctx[].num_procs > 1

    TORCALIA_STARTUP_ERROR[] = if Threads.nthreads(:interactive) > 0
        # Torcalia assigns its roles (main, workers, manager) by thread ID, assuming that all threads belong to the default threadpool
        # Since Julia 1.12, `--threads=N` also starts one interactive thread by default, which must be disabled (`--threads=N,0`)
        "Torcalia does not support interactive threads: launch Julia with `--threads=N,0`"
    elseif multiprocess && nthreads < 2
        "Torcalia requires at least 2 threads (1 manager, 1 worker) per MPI process when running with multiple MPI processes"
    else
        nothing
    end
    
    # If running with multiple MPI processes, reserve one thread for the manager and the rest for workers 
    # Otherwise, all threads are used as workers (signle-node mode)
    num_workers = multiprocess ? (nthreads - 1) : nthreads
    
    TORCALIA_NUM_WORKERS[] = UInt(num_workers)
    TORCALIA_USE_MANAGER[]  = multiprocess
    TORCALIA_INIT_NODES[]  = Int(ctx[].num_procs)
 
    resize!(torcalia_tls_id, nthreads); fill!(torcalia_tls_id, -1)

    resize!(torcalia_time_stats, TIME_STATS_STRIDE * nthreads); fill!(torcalia_time_stats, 0)
 
    resize!(torcalia_tls_curr_task, num_workers)
    
    for i in 1:num_workers
        torcalia_tls_curr_task[i] = Base.RefValue{Dict{Symbol, Any}}()
    end

    resize!(torcalia_worker_state, num_workers); resize!(torcalia_worker_event, num_workers)

    for i in 1:num_workers
        torcalia_worker_state[i] = Threads.Atomic{Int}(WORKER_ACTIVE); torcalia_worker_event[i] = Base.Event(true)
    end

    TORCALIA_MPI_READY[] = true
end

"""
    ConcurrentPriorityQueue{T}

Thread-safe priority queue. 

Wraps `DataStructures.PriorityQueue`. The number of items is also kept in the atomic counter `size`,
so that `isempty` and `_maybepopfirst!` on an empty queue return without taking the lock.
"""
mutable struct ConcurrentPriorityQueue{T}
    queue::PriorityQueue{Int, Tuple{UInt, Int}}
    items::Dict{Int, T}
    seq::Int
    lock::Threads.SpinLock
    size::Threads.Atomic{Int}
    ConcurrentPriorityQueue{T}() where T = new(PriorityQueue{Int, Tuple{UInt, Int}}(Base.Order.Reverse), Dict{Int, T}(), 0, Threads.SpinLock(), Threads.Atomic{Int}(0))
end

"""
    Base.push!(priority_queue::ConcurrentPriorityQueue{T}, item::T, priority::UInt) where T

Adds a task `item` with the specified `priority` to the `priority_queue`.
"""
function Base.push!(priority_queue::ConcurrentPriorityQueue{T}, item::T, priority::UInt) where T
    lock(priority_queue.lock)
    try
        priority_queue.seq += 1
        
        priority_queue.items[priority_queue.seq] = item
        push!(priority_queue.queue, priority_queue.seq => (priority, -priority_queue.seq))
        Threads.atomic_add!(priority_queue.size, 1)
    finally
        unlock(priority_queue.lock)
    end
end

"""
    _maybepopfirst!(priority_queue::ConcurrentPriorityQueue{T}) where T

Remove and return the highest-priority item, or nothing if `priority_queue` is empty.
"""
function _maybepopfirst!(priority_queue::ConcurrentPriorityQueue{T}) where T
    priority_queue.size[] == 0 && return nothing
    
    lock(priority_queue.lock)
    try
        isempty(priority_queue.queue) && return nothing
        
        seq = popfirst!(priority_queue.queue).first
        Threads.atomic_sub!(priority_queue.size, 1)
        
        return Some(pop!(priority_queue.items, seq))
    finally
        unlock(priority_queue.lock)
    end
end

"""
    Base.isempty(priority_queue::ConcurrentPriorityQueue)

Returns `true` if the `priority_queue` is empty, `false` otherwise.
"""
Base.isempty(priority_queue::ConcurrentPriorityQueue) = priority_queue.size[] == 0

const torcalia_priority_queue = ConcurrentPriorityQueue{Dict{Symbol, Any}}()

"""
    _nap(t::Float64)

Suspends the calling OS thread for `t` seconds (at most `TORCALIA_MAX_NAP`) without involving libuv timers.
"""
@inline function _nap(t::Float64)
    Libc.systemsleep(min(t, TORCALIA_MAX_NAP))

    yield() # Let other runnable Julia tasks scheduled on this thread make progress

    nothing
end

const WORKER_ACTIVE = 0
const WORKER_SLEEPING = 1

# Per-worker state (`WORKER_ACTIVE` or `WORKER_SLEEPING`) and wake-up event, indexed by the Torcalia worker ID
const torcalia_worker_state = Threads.Atomic{Int}[]
const torcalia_worker_event = Base.Event[]

const torcalia_sleeping = Threads.Atomic{Int}(0)
const torcalia_spinning = Threads.Atomic{Int}(0)

const torcalia_foreign_waiters = Threads.Atomic{Int}(0)

"""
    _wake_worker(id::Int)::Bool

Wakes up the worker with the specified ID if it is sleeping. Returns `true` if the worker was woken up by this call.
"""
@inline function _wake_worker(id::Int)::Bool
    if Threads.atomic_cas!(torcalia_worker_state[id], WORKER_SLEEPING, WORKER_ACTIVE) == WORKER_SLEEPING
        Threads.atomic_sub!(torcalia_sleeping, 1)
        notify(torcalia_worker_event[id])

        return true
    end

    false
end

"""
    _wake_one()

Wakes up one sleeping worker, unless a worker is already spinning in search of work (it will pick up the new task).
"""
@inline function _wake_one()
    (torcalia_spinning[] > 0 || torcalia_sleeping[] == 0) && return nothing

    for id in eachindex(torcalia_worker_state)
        _wake_worker(id) && return nothing
    end

    nothing
end

"""
    _wake_all()

Wakes up all sleeping workers.
"""
@inline function _wake_all()
    torcalia_sleeping[] == 0 && return nothing
    
    foreach(_wake_worker, eachindex(torcalia_worker_state))
    
    nothing
end

"""
    _notify_completion(task::Dict{Symbol, Any})

Wakes up the worker waiting for the completion of `task`, i.e., the worker that submitted it.
"""
@inline function _notify_completion(task::Dict{Symbol, Any})
    owner = Base.get(task, :owner, 0)::Int
    
    1 <= owner <= length(torcalia_worker_state) && _wake_worker(owner)
    torcalia_foreign_waiters[] > 0 && _wake_all()

    nothing
end

"""
    NO_TASK

Shared sentinel returned by `dequeue`, `dequeue_steal` and `_idle_wait` when no task is available.

It is compared by identity (`===`) and must never be modified.
"""
const NO_TASK = Dict{Symbol, Any}()

@inline _is_task(task) = task !== NO_TASK

"""
    _idle_wait(done::Function)

Waits until a task becomes available in the local queues or `done()` is satisfied.

The calling worker first spins for `TORCALIA_BLOCKTIME_NS` nanoseconds and then sleeps on its event until it is woken up.
Returns the dequeued task, `nothing` (termination signal), or an empty `Dict` if `done()` is satisfied.
"""
function _idle_wait(done::Function)
    id = _torcalia_tls_get_id()
    
    while true
        Threads.atomic_add!(torcalia_spinning, 1)
        t0 = time_ns()
        task = NO_TASK

        while true
            task = dequeue()
            (_is_task(task) || done()) && break
            time_ns() - t0 >= TORCALIA_BLOCKTIME_NS[] && break
            ccall(:jl_cpu_pause, Cvoid, ())
            GC.safepoint()
        end
        
        if Threads.atomic_sub!(torcalia_spinning, 1) == 1 && _is_task(task)
            _wake_one()
        end

        _is_task(task) && return task

        done() && (_wake_one(); return NO_TASK)

        Threads.atomic_xchg!(torcalia_worker_state[id], WORKER_SLEEPING)
        Threads.atomic_add!(torcalia_sleeping, 1)

        # Re-check after announcing that the worker sleeps, so that a task enqueued in the meantime is never missed
        task = dequeue()
        ready = _is_task(task) || done()

        if ready
            if Threads.atomic_cas!(torcalia_worker_state[id], WORKER_SLEEPING, WORKER_ACTIVE) == WORKER_SLEEPING
                Threads.atomic_sub!(torcalia_sleeping, 1)
            else
                Base.wait(torcalia_worker_event[id])
            end
            
            _is_task(task) && (_wake_one(); return task)

            _wake_one()
            return NO_TASK
        end

        Base.wait(torcalia_worker_event[id])
    end
end

"""
    _torcalia_tls_get_id()::Int

Returns the local ID of the calling Julia worker thread within its MPI process (1-based).
"""
@inline function _torcalia_tls_get_id()
    torcalia_tls_id[Threads.threadid()]
end

"""
    _torcalia_tls_set_id(id::Int)

Sets the local ID of the calling Julia worker thread within its MPI process (1-based).
"""
@inline function _torcalia_tls_set_id(id::Int)
    torcalia_tls_id[Threads.threadid()] = id
end

"""
    _torcalia_tls_get_curr_task()::Dict{Symbol, Any}

Returns the descriptor of the current task of the calling Julia worker thread.
"""
@inline function _torcalia_tls_get_curr_task()::Dict{Symbol, Any}
    tid = Threads.threadid()

    # Before the runtime is launched for the first time, the per-thread slots do not exist yet (they are created by `_mpi_init`)
    checkbounds(Bool, torcalia_tls_curr_task, tid) || _runtime_not_launched()

    curr_task = torcalia_tls_curr_task[tid]

    isdefined(curr_task, :x) || _runtime_not_launched()

    curr_task[]
end

@noinline _runtime_not_launched() = 
    error("Torcalia: the runtime has not been launched; call `submit`, `wait`, and the skeletons inside the function passed to `Torcalia.init`")

"""
    _torcalia_tls_set_curr_task(task::Dict{Symbol, Any})

Sets the current task descriptor for the calling Julia worker thread.
"""
@inline function _torcalia_tls_set_curr_task(task::Dict{Symbol, Any})
    torcalia_tls_curr_task[Threads.threadid()][] = task
end

"""
    Torcalia.Future

Handle of a task submitted with `submit`. It is returned as soon as the task is created, before the task runs, and can
be passed to `wait`, `result`, `input`, and `kw_input`, or to other tasks as an argument.
"""
mutable struct Future
    desc::Dict{Symbol,Any}   
end

struct NoResult end

const NO_RESULT = NoResult()

"""
    input(task::Torcalia.Future)

Returns the positional arguments of the task function stored in the descriptor of `task`.
"""
@inline input(task::Future) = Base.get(() -> _not_shipped(:input), task.desc, :args)

"""
    kw_input(task::Torcalia.Future)

Returns the keyword arguments of the task function stored in the descriptor of `task`.
"""
@inline kw_input(task::Future) = Base.get(() -> _not_shipped(:kw_input), task.desc, :kwargs)

"""
    result(task::Torcalia.Future)

Returns the output of the task function stored in the descriptor of `task`. If the task has not completed yet, waits for
it first, as `wait(task)` does.
"""
@inline function result(task::Future)
    out = task.desc[:out]
    
    out isa NoResult ? _wait_for_result(task) : out
end

"""
    _wait_for_result(task::Future)

Waits for `task` to complete, as `wait(task)` does, and returns the output of its task function.
"""
@noinline function _wait_for_result(task::Future)
    wait(task)

    task.desc[:out]
end

_not_shipped(name::Symbol) = error("$name: the arguments of a task that may contain other `Future`s are not sent to other MPI processes, " *
                                    "so they are available only on the process that submitted the task")

"""
    Serialization.serialize(s::AbstractSerializer, f::Future)

Sends only what another MPI process may read from a `Future`: its result, state and identity, and its arguments 
when their types cannot contain other `Future`s.

The full descriptor links to the tasks that depend on it (`:dependent`), its child tasks (`:completed`) and, through
`Future` arguments, to the tasks it depends on. Serializing it would send a large part of the task graph with every message.
"""
function Serialization.serialize(s::Serialization.AbstractSerializer, f::Future)
    desc = f.desc
    wire = Dict{Symbol, Any}()

    for k in (:out, :state, :mytask, :homenode)
        haskey(desc, k) && (wire[k] = desc[k])
    end

    for k in (:args, :kwargs)
        haskey(desc, k) && !_may_hold_future(typeof(desc[k])) && (wire[k] = desc[k])
    end

    Serialization.writetag(s.io, Serialization.OBJECT_TAG)
    Serialization.serialize(s, Future)
    Serialization.serialize(s, wire)
end

function Serialization.deserialize(s::Serialization.AbstractSerializer, ::Type{Future})
    wire = Serialization.deserialize(s)::Dict{Symbol, Any}

    # A copy received from another MPI process is never updated: see `_check_received`
    wire[:received] = true

    Future(wire)
end

"""
    _check_received(task::Future)

Fails if `task` is a copy received from another MPI process before its task completed, e.g., as the result of a task or
as a variable captured by a closure that runs on another process.
"""
@inline function _check_received(task::Future)
    haskey(task.desc, :received) && task.desc[:state] != completed && _received_pending()

    nothing
end

@noinline _received_pending() = error("this `Future` was received from another MPI process before its task completed, so it is never " *
                                      "updated and cannot be waited for; pass a `Future` to a task as an argument rather than " *
                                      "through a closure, and return the result of a task rather than its `Future`")

@enum TaskState pending running completed

"""
    TaskPriorityLevel

Type of the task priority levels defined in `TaskPriority`, which are passed to `submit` and to the algorithmic
skeletons through the `priority` keyword argument.
"""
struct TaskPriorityLevel
    level::Symbol
    val::UInt
end

"""
    TaskPriority

Named tuple with the priority levels a task can be submitted with: `TaskPriority.low` (the default),
`TaskPriority.medium`, and `TaskPriority.high`.

Worker threads serve medium- and high-priority tasks before low-priority ones, and high-priority tasks before
medium-priority ones. Tasks of the same priority are served in submission order.
"""
const TaskPriority = (
    low = TaskPriorityLevel(:low, UInt(1)),
    medium = TaskPriorityLevel(:medium, UInt(2)),
    high = TaskPriorityLevel(:high, UInt(3))
)

const torcalia_remote_tasks = Dict{UInt, Dict{Symbol, Any}}()
const remote_tasks_lock = Threads.SpinLock()

const TIME_STATS_STRIDE = 8
const torcalia_time_stats = UInt[]

"""
    init()

Initializes the runtime environment of `Torcalia`. If launching with multiple MPI processes, the last thread of each MPI
process is reserved for the manager thread.
"""
function init()
    _mpi_init()

    if TORCALIA_STARTUP_ERROR[] !== nothing
        ctx[].rank == 0 && @error TORCALIA_STARTUP_ERROR[]
        error("Torcalia cannot start with this thread configuration (see the error above)")
    end

    if MPI.Comm_get_parent() != MPI.COMM_NULL
        parent_comm = MPI.Comm_get_parent()
        
        ctx[].comm = MPI.Intercomm_merge(parent_comm, true)
        
        ctx[].rank = MPI.Comm_rank(ctx[].comm) 
        ctx[].num_procs = MPI.Comm_size(ctx[].comm) 
        
        # Handle the case where only one new MPI process is requested via `add_worker`
        # in `__init__()`, `ctx[].num_procs == 1`, so TORCALIA_USE_MANAGER[] is set to `false` 
        # and the manager thread is not spawned => deadlock
        if !TORCALIA_USE_MANAGER[]
            TORCALIA_NUM_WORKERS[] -= 1
            TORCALIA_USE_MANAGER[] = true
        end
    end

    if ctx[].rank == 0
        provided = MPI.Query_thread()
        
        @debug "MPI.Query_thread returns $(parse(Int, match(r"\d+", string(provided)).match))"

        if provided < MPI.THREAD_MULTIPLE
            @warn "Warning: MPI.Query_thread returns $provided < $(MPI.THREAD_MULTIPLE)"
        else
            @debug "Info: MPI.Query_thread returns MPI.THREAD_MULTIPLE"
        end

        # Task descriptor for the main (i.e., top-level) task (serves as the primary application task)
        main_task = Dict{Symbol, Any}(
            :deps   => Threads.Atomic{UInt}(0),
            :parent => nothing,
            :level  => UInt(0),
            :completed => Vector{Dict{Symbol, Any}}(),
            :state => running
        )   

        main_task[:mytask] = UInt(pointer_from_objref(main_task))
        
        _torcalia_tls_set_id(1); _torcalia_tls_set_curr_task(main_task)

        global task_execution_stats = Float64[0, 0, 0, 0]
    end

    if TORCALIA_USE_MANAGER[]
        ThreadPinning.@spawnat Threads.nthreads() manager_thread()
        
        # Wait for the manager thread to signal that it has started before proceeding with the initialization of the worker threads
        Base.wait(manager_thread_lock)
    end

    Threads.atomic_xchg!(torcalia_last_node, ctx[].rank * TORCALIA_NUM_WORKERS[])
end

"""
    _run_main(func::Function)

Runs the application's main function `func`, aborting all MPI processes if it throws (see `_task_failed`).

Once `func` returns, waits for the tasks that it submitted and did not wait for, so that the runtime does not shut down
while they are still pending.
"""
function _run_main(func::Function)
    try
        func()

        wait()
    catch err
        _task_failed("the main function", err, catch_backtrace())
    end
end

"""
    launch(func::Function)

Launches the application's main function `func` (i.e., the *top-level* task) on the main thread of the master node
(`MPI rank 0`) and starts worker threads to handle the execution of incoming tasks.
"""
function launch(func::Function)
    roles = Vector{Function}(undef, TORCALIA_NUM_WORKERS[])
    
    # For the master node (MPI rank 0), roles[1] corresponds to the main thread on the master node (rank 0) 
    # and executes the application's main function `func` (i.e., the top-level task) 
    roles[1] = () -> (ctx[].rank == 0 ? (_run_main(func); _finalize()) : worker(1))
    
    for i in 2:Int(TORCALIA_NUM_WORKERS[])
        roles[i] = () -> (worker(i))
    end

    ctx[].rank != 0 || println(Crayon(foreground = :magenta)("Torcalia: main starts"))

    if !shutdown_node_flag[]
        MPI.Barrier(ctx[].comm)
    end

    # Launch the worker threads
    Threads.@threads :static for i in 1:TORCALIA_NUM_WORKERS[]
        roles[i]()
    end

    # If the node is shutting down via an explicit call to remote_worker(), it must leave the communicator before exiting
    shutdown_node_flag[] ? MPI.Comm_split(ctx[].comm, 1, ctx[].rank) : _remote_workers_sync()
    
    # All worker threads have completed execution, so the main thread on the master node 
    # can now initiate the termination of the manager threads.
    ctx[].rank == 0 && (task = _torcalia_tls_get_curr_task(); task[:state] = completed; _terminate_manager_threads())
end

"""
    submit(func::Function, args...;
           node::Int = -1,
           callback::Union{Function, Nothing} = nothing,
           async_callback::Bool = true, forced_node::Bool = false,
           priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
           distribution_policy::Union{Function, Tuple, Symbol, Nothing} = nothing,
           kwargs...)::Torcalia.Future

Creates and submits a task for asynchronous execution of the function `func` with the given positional (`args`) and
keyword (`kwargs`) arguments.

Returns a `Future` object that can be used to retrieve the result of the task once it has completed.

- `node`: The rank of the MPI process to which the task should be assigned. If not specified, the task is assigned
  according to the current scheduling policy, which can be configured via the `TORCALIA_DISTRIBUTION_POLICY` environment
  variable or by calling `Torcalia.set_scheduling_policy`.

- `callback`: A `Function` invoked on the MPI process that submitted the task when the task completes and its results
  become available. The callback is called with the task's execution results as input. If `async_callback` is `true`,
  the callback is scheduled for asynchronous execution; otherwise, it is executed immediately.

- `forced_node`: Determines whether the task is pinned to the target MPI process (default: `false`). If `true`, the task
  remains assigned to that process and cannot be stolen by workers on other processes. If `false`, the task may be
  stolen by worker threads on other MPI processes when work stealing is enabled.

- `priority`: Specifies the task's priority level. Supported values are `TaskPriority.low`, `TaskPriority.medium`, and
  `TaskPriority.high` (default: `TaskPriority.low`).

- `distribution_policy`: If specified, this argument overrides both the `node` parameter and the default task
  distribution policy for the submitted task. It can be a user-provided `Function`, a `Tuple`, or a `Symbol` specifying
  the desired distribution policy (e.g., `:ROUND_ROBIN`). When a `Function` is provided, either directly or as part of a
  tuple, it must return the rank of the MPI process to which the task will be assigned. In the `Tuple` form, the
  function is invoked with the specified arguments.
"""
function submit(
    func::Function, 
    args...; 
    node::Int = -1, 
    callback::Union{Function, Nothing} = nothing, 
    async_callback::Bool = true, 
    counted::Bool = true, 
    forced_node::Bool = false, 
    priority::TaskPriorityLevel = TaskPriority.low, 
    distribution_policy::Union{Function, Tuple, Symbol, Nothing} = nothing, 
    kwargs...)
    
    # If the user specifies a node value, it must be within the valid range of MPI ranks (0 to num_procs - 1)
    if node != -1 && (node < 0 || node >= ctx[].num_procs)
        @error "submit: invalid node value ($node) - node must be between 0 and $(ctx[].num_procs - 1)"
        throw(ArgumentError("submit: invalid node value ($node)"))
    end

    node = !isnothing(distribution_policy) ? _assign_task(distribution_policy) : node

    task = create_task(func, callback, async_callback, counted, forced_node, priority, args...; kwargs...)

    task[:mytask] = UInt(pointer_from_objref(task))
    
    task[:counted] ? Threads.atomic_max!(torcalia_max_queue_depth, task[:level]) : nothing

    # If the user did not specify a node value, assign the task to a node based on the current distribution policy
    if node == -1
       node = _assign_task(TORCALIA_DISTRIBUTION_POLICY[]); task[:forced_node] = false
    end
    
    task[:cbtask] = !isnothing(callback) ? create_cb_task(callback, counted, priority, task[:level]) : nothing

    counted ? Threads.atomic_add!(torcalia_created, UInt(1 + (!isnothing(callback) ? 1 : 0))) : nothing

    task_f = Future(task); task[:myfuture] = task_f

    task[:node] = node

    Threads.atomic_add!(task[:deps], UInt(1))

    # Identify whether the task has data dependencies to enforce execution order
    _capture_args_deps(task)

    # If the task has no dependencies, enqueue it for execution on the assigned node
    # Otherwise, it will be enqueued for execution once its dependencies are resolved
    if Threads.atomic_sub!(task[:deps], UInt(1)) == 1
        ctx[].rank == node ? enqueue(task[:level], task) : _send(_ship_task(task, "enqueue"), ctx[].comm; dest = node, tag = TORCALIA_MANAGER_TAG)
    end

    task_f
end

"""
    _new_descriptor()::Dict{Symbol, Any}

Returns an empty task descriptor with room for all of its entries, so that filling it never triggers a rehash.
"""
@inline function _new_descriptor()::Dict{Symbol, Any}
    task = Dict{Symbol, Any}()
    sizehint!(task, 32)

    task
end

"""
    create_task(f::Function, callback::Union{Function, Nothing}, async_callback::Bool, counted::Bool, 
                forced_node::Bool, priority::TaskPriorityLevel, args...; kwargs...)::Dict{Symbol, Any}

Creates a task descriptor for the specified function `f` with the given parameters and arguments.
"""
function create_task(
    f::Function, 
    callback::Union{Function, Nothing}, 
    async_callback::Bool, 
    counted::Bool, 
    forced_node::Bool, 
    priority::TaskPriorityLevel, 
    args...; 
    kwargs...)::Dict{Symbol, Any}
    
    parent = _torcalia_tls_get_curr_task()
    Threads.atomic_add!(parent[:deps]::Threads.Atomic{UInt}, UInt(1)) 

    task = _new_descriptor()

    task[:f] = f
    task[:callback] = callback
    task[:async_callback] = async_callback
    task[:counted] = counted
    task[:deps] = Threads.Atomic{UInt}(0)
    task[:completed] = Vector{Dict{Symbol, Any}}()
    task[:dependent] = Vector{Dict{Symbol, Any}}()
    task[:homenode] = ctx[].rank
    task[:owner] = _torcalia_tls_get_id()
    task[:parent] = parent
    task[:level] = min((parent[:level]::UInt) + UInt(1), UInt(TORCALIA_QUEUE_LEVELS))
    task[:state] = pending
    task[:forced_node] = forced_node
    task[:priority] = priority
    task[:submit_t] = time_ns()
    task[:out] = NO_RESULT
    task[:args] = args
    task[:kwargs] = kwargs

    task
end

"""
    create_cb_task(f::Function, counted::Bool, priority::TaskPriorityLevel, level::UInt)::Dict{Symbol, Any}

Creates a descriptor for the callback of the specified function `f` with the given parameters.
"""
function create_cb_task(
    f::Function, 
    counted::Bool, 
    priority::TaskPriorityLevel, 
    level::UInt)::Dict{Symbol, Any}

    parent = _torcalia_tls_get_curr_task()
    Threads.atomic_add!(parent[:deps]::Threads.Atomic{UInt}, UInt(1)) 

    cb_task = _new_descriptor()

    cb_task[:f] = f
    cb_task[:callback] = nothing
    cb_task[:counted] = counted
    cb_task[:deps] = Threads.Atomic{UInt}(0)
    cb_task[:parent] = parent
    cb_task[:completed] = Vector{Dict{Symbol, Any}}()
    cb_task[:dependent] = Vector{Dict{Symbol, Any}}()
    cb_task[:homenode] = ctx[].rank
    cb_task[:owner] = _torcalia_tls_get_id()
    cb_task[:level] = level
    cb_task[:state] = pending
    cb_task[:forced_node] = true
    cb_task[:priority] = priority
    cb_task[:out] = NO_RESULT
    cb_task[:args] = ()
    cb_task[:kwargs] = NamedTuple()   

    cb_task[:mytask] = UInt(pointer_from_objref(cb_task))

    cb_task
end

"""
    _assign_task(policy::DistributionPolicy)::Int

Assigns a task to an MPI node according to the specified `policy`.

Supported policies are: ROUND_ROBIN, LOCAL, WRR, and RANDOM.
"""
function _assign_task(policy::DistributionPolicy)::Int
    if policy == ROUND_ROBIN
        _node = Threads.atomic_add!(torcalia_last_node, UInt(1)) % (ctx[].num_procs * TORCALIA_NUM_WORKERS[])
        
        return _node ÷ TORCALIA_NUM_WORKERS[]
    end

    if policy == WRR
        if isempty(node_weights[])
            @warn "Weighted Round-Robin (WRR) requires weights to be set beforehand -> falling back to Round-Robin" maxlog = 1
            
            return _assign_task(ROUND_ROBIN)
        end

        _node = Threads.atomic_add!(torcalia_last_node, UInt(1)) % (node_weights_cumsum[][end])
        _node_idx = searchsortedfirst(node_weights_cumsum[], _node + 1)

        return UInt(_node_idx - 1)
    end
    
    if policy == LOCAL
        return ctx[].rank
    end

    # policy == RANDOM
    rand(0:ctx[].num_procs - 1)
end

"""
    _assign_task(policy::Symbol)::Int

Wraps `_assign_task(policy::DistributionPolicy)` to allow users to specify the task distribution policy 
as a symbol (e.g., `:ROUND_ROBIN`, `:LOCAL`, `:WRR`, or `:RANDOM`).
"""
function _assign_task(policy::Symbol)::Int
    policy = _parse_policy(policy)
    
    _assign_task(policy)
end

"""
    _assign_task(policy::Function)::Int

`policy`: A zero-argument function that returns an integer representing the MPI node (0-based) to which the task should be assigned.
"""
function _assign_task(policy::Function)::Int
    node = policy()
    
    if node isa Integer && 0 <= node < ctx[].num_procs
        return node
    end
    
    @warn "submit: task assignment failed - provided distribution policy returned invalid value: $node (must be an integer between 0 and $(ctx[].num_procs - 1) -> task will be reassigned"
    
    # Falls back to the default Round-Robin policy if the returned value from the user-defined function is invalid
    _assign_task(ROUND_ROBIN)
end

"""
    _assign_task(policy::Tuple)::Int

`policy`: A tuple containing a scheduling function and its arguments. 
          The function should return an integer representing the MPI node (0-based) to which the task should be assigned.
"""
function _assign_task(policy::Tuple)::Int
    sched, args = policy

    if !isa(sched, Function)
        @warn "submit: task assignment failed - provided distribution policy is not a function: $sched -> task will be reassigned"
        return _assign_task(ROUND_ROBIN)
    end

    node = try
        sched(args...)
    catch err
        @warn "submit: task assignment failed - distribution policy threw an exception: $err -> task will be reassigned"

        return _assign_task(ROUND_ROBIN)
    end
    
    # Falls back to the default Round-Robin policy if the returned value from the user-defined function is invalid
    if node isa Integer && 0 <= node < ctx[].num_procs
        return node
    end

    @warn "submit: task assignment failed - provided distribution policy returned invalid value: $node (must be an integer between 0 and $(ctx[].num_procs - 1)) -> task will be reassigned"

    _assign_task(ROUND_ROBIN)
end

"""
    worker(torcalia_id::Int)

Dispatch loop of a worker thread (work-first, help-then policy).
    
The worker thread continuously retrieves and executes tasks from the local 
queues (i.e., queues containing tasks assigned to its MPI process) (work sharing). 

If no tasks are available locally and work stealing is enabled, 
it attempts to steal tasks from the workpile of other MPI processes (work stealing).
"""
function worker(torcalia_id::Int)
    _torcalia_tls_set_id(torcalia_id)
    
    while true
        task = dequeue()
        
        # If `task` is `nothing`, the worker thread should terminate,
        # typically in response to a shutdown signal from the manager thread
        isnothing(task) ? break : nothing

        if task === NO_TASK
            if ctx[].num_procs > 1 && TORCALIA_STEALING_ENABLED[]
                task = steal()
                Threads.atomic_add!(torcalia_steal_attempts, UInt(1))
                
                if task[:type] == "nowork"
                    _nap(2 * TORCALIA_WORKER_YIELDTIME[])
                    continue
                else
                    task[:counted] ? Threads.atomic_add!(torcalia_stole, UInt(1)) : nothing
                end
            
            else
                task = _idle_wait(() -> false)
                isnothing(task) && break
            end
        end

        task[:start_t] = time_ns()
        
        work(task)
    end
end

"""
    work(task::Dict{Symbol, Any})

Executes the specified `task` and handles its completion.
"""
function work(task::Dict{Symbol, Any})
    _torcalia_tls_set_curr_task(task)
    
    task[:state] = running; func = task[:f]; args = task[:args]; kwargs = task[:kwargs]

    y = try
        Base.invokelatest(func, args...; kwargs...)
    catch err
        _task_failed("a task (function `$func`)", err, catch_backtrace())
    end

    task[:out] = y
    
    task[:counted] ? Threads.atomic_add!(torcalia_executed, UInt(1)) : nothing
    task[:end_t] = time_ns()

    handle_completed_task(task)
end

"""
    _child_completed!(parent::Dict{Symbol, Any}, task::Dict{Symbol, Any})

Records that `task`, a child of `parent`, has completed, and then decrements the dependency counter of `parent`.

The child is added to the list returned by `wait(; return_completed = true)` first: a parent waiting in `wait()` returns
as soon as its counter reaches zero, so the list must already contain the child at that point. 
Nothing is added once `parent` itself has completed, since nobody can wait as `parent` anymore.
"""
@noinline function _child_completed!(parent::Dict{Symbol, Any}, task::Dict{Symbol, Any})
    lock(completed_tasks_lock)
    
    try
        parent[:state] == completed || push!(parent[:completed]::Vector{Dict{Symbol, Any}}, task)
    finally
        unlock(completed_tasks_lock)
    end

    Threads.atomic_sub!(parent[:deps]::Threads.Atomic{UInt}, UInt(1))

    nothing
end

"""
    _set_completed!(task::Dict{Symbol, Any})

Marks `task` as completed and drops the list of its completed children.

Only `wait(; return_completed = true)` called inside `task` reads that list, so it is no longer needed. 
Keeping it would keep every descendant of `task` alive for as long as `task` itself.
"""
@inline function _set_completed!(task::Dict{Symbol, Any})
    lock(completed_tasks_lock)
    
    try
        task[:state] = completed
        empty!(task[:completed]::Vector{Dict{Symbol, Any}})
    finally
        unlock(completed_tasks_lock)
    end

    nothing
end

"""
    _ship_task(task::Dict{Symbol, Any}, type::String)::Dict{Symbol, Any}

Returns the message that sends `task` to another MPI process (see `_wire_task`).

If `task` is the original descriptor of a task submitted by the current MPI process, it is also registered in 
`torcalia_remote_tasks` until its result arrives.

A copy received from another process (it has a `:type` entry, from its message) is never registered, even when its home is
the current process: this happens when a task stolen back from another process is stolen again before it runs. 
Its original descriptor is already registered under the same ID, and must stay so.
"""
function _ship_task(task::Dict{Symbol, Any}, type::String)::Dict{Symbol, Any}
    if task[:homenode] == ctx[].rank && !haskey(task, :type)
        lock(remote_tasks_lock)
        
        try
            torcalia_remote_tasks[task[:mytask]::UInt] = task
        finally
            unlock(remote_tasks_lock)
        end
    end

    _wire_task(task, type)
end

"""
    _claim_remote_task(id::UInt)::Dict{Symbol, Any}

Returns the task with ID `id` that was executed by another MPI process, and removes it from `torcalia_remote_tasks`.
"""
function _claim_remote_task(id::UInt)::Dict{Symbol, Any}
    lock(remote_tasks_lock)
    
    try
        return pop!(torcalia_remote_tasks, id)
    finally
        unlock(remote_tasks_lock)
    end
end

"""
    handle_completed_task(task::Dict{Symbol, Any})

Handles the completion of the specified `task`.

If the task was executed on a different MPI process than the one where it was submitted, 
forward its result and execution metadata to the manager thread of the original process.

Update the parent task and its dependent tasks. Decrement each dependent task's dependency counter and, 
when its dependency counter reaches zero, enqueue it for execution on its designated MPI process.

If the `task` has a callback, initiate its execution on the submitting MPI process, 
according to the `async_callback` flag.
"""
function handle_completed_task(task::Dict{Symbol, Any})
    if ctx[].rank == task[:homenode]
        is_stolen = (Base.get(task, :type, nothing) == "stolen")

        # Handle the case where a task submitted by the current MPI process is assigned
        # to another process but is subsequently stolen back by its home process
        if is_stolen
            native_task = _claim_remote_task(task[:mytask])
            
            native_task[:out] = task[:out]
            native_task[:start_t] = task[:start_t]; native_task[:end_t] = task[:end_t]
            
            _child_completed!(native_task[:parent], native_task)

            _capture_time_stats(native_task[:submit_t], native_task[:start_t], native_task[:end_t])
            
            !isnothing(native_task[:callback]) ? exec_task_callback(native_task) : nothing

            _set_completed!(native_task)

            _notify_completion(native_task)

            _release_dependent_tasks(native_task)
        
        else
            _child_completed!(task[:parent], task)

            _capture_time_stats(task[:submit_t], task[:start_t], task[:end_t])
            
            !isnothing(task[:callback]) ? exec_task_callback(task) : nothing

            _set_completed!(task)

            _notify_completion(task)

            _release_dependent_tasks(task)
        end

    else
        # The child tasks that `task` did not wait for still refer to its descriptor, so the answer is a separate message
        answer = Dict{Symbol, Any}()
        answer[:type] = "answer"; answer[:mytask] = task[:mytask]; answer[:out] = task[:out]
        answer[:start_t] = task[:start_t]; answer[:end_t] = task[:end_t]

        # Only a task with child tasks that are still running is read again, when they complete
        (task[:deps]::Threads.Atomic{UInt})[] == 0 || _set_completed!(task)
        
        _send(answer, ctx[].comm; dest = task[:homenode], tag = TORCALIA_MANAGER_TAG)
    end
end

"""
    exec_task_callback(task::Dict{Symbol, Any})

Executes the callback function associated with the specified `task` if synchronous, 
or enqueues it for later execution if asynchronous.
"""
function exec_task_callback(task::Dict{Symbol, Any})
    cb_task = task[:cbtask]
    
    cb_task[:args] = (task[:out],)
    cb_task[:submit_t] = time_ns()

    task[:async_callback] ? enqueue(cb_task[:level], cb_task) : begin
        cb_task[:start_t] = time_ns()
        cb_task[:f](cb_task[:args]...)
        cb_task[:end_t] = time_ns()
        
        Threads.atomic_sub!(cb_task[:parent][:deps]::Threads.Atomic{UInt}, UInt(1)) 
        
        task[:counted] ? Threads.atomic_add!(torcalia_executed, UInt(1)) : nothing
        
        _capture_time_stats(cb_task[:submit_t], cb_task[:start_t], cb_task[:end_t])
    end

    nothing
end

"""
    _victim(rank::Int, num_procs::Int, start::Int, i::Int)::Int

Returns the `i`-th (0-based) MPI rank to which a stealing request is sent by `rank`, for a sequence that starts at offset `start`.

For `i = 0, …, num_procs - 2`, the sequence visits every rank except `rank` exactly once.
"""
@inline _victim(rank::Int, num_procs::Int, start::Int, i::Int)::Int = (rank + 1 + (start + i) % (num_procs - 1)) % num_procs

"""
    _try_recv(comm::MPI.Comm, source::Integer, tag::Integer)::Tuple{Bool, Any}

Receives a serialized object from `source` with `tag`, if one has arrived; never blocks.

Returns `(true, obj)` or `(false, nothing)`. The matched probe (`MPI_Improbe`) removes the message from the matching queue,
so the message found by the probe is the one received, even if other threads probe for the same `source` and `tag`.
"""
function _try_recv(comm::MPI.Comm, source::Integer, tag::Integer)::Tuple{Bool, Any}
    found, msg, status = MPI.Improbe(source, tag, comm, MPI.Status)
    
    found || return false, nothing

    buf = Vector{UInt8}(undef, MPI.Get_count(status, UInt8))
    MPI.Mrecv!(buf, msg)

    true, MPI.deserialize(buf)
end

"""
    steal()::Dict{Symbol, Any}

Attempts to steal a task from remote queues (i.e., queues containing tasks assigned to other MPI processes).

The worker thread sends a task stealing request to the manager thread of one MPI rank at a time, starting from a randomly chosen rank,
so that idle workers on different processes do not all ask the same ranks in the same order.

If the request yields no work, the worker thread proceeds to the next rank and repeats the 
process until a pending task is obtained, or all ranks have been queried.
"""
function steal()::Dict{Symbol, Any}
    task = Dict{Symbol, Any}(:type => "nowork"); request = Dict(:type => "steal")
    
    rank, num_procs = Int(ctx[].rank), Int(ctx[].num_procs)
    start = rand(0:num_procs - 2)

    for i in 0:num_procs - 2
        torcalia_terminate_flag[] && return task

        node = _victim(rank, num_procs, start, i)

        _send(request, ctx[].comm; dest = node, tag = TORCALIA_MANAGER_TAG)

        received, response = false, nothing; backoff = 1e-6
        
        while true
            received, response = _try_recv(ctx[].comm, node, TORCALIA_STEAL_RESPONSE_TAG)
            received && break
            
            _nap(backoff); backoff = min(2 * backoff, TORCALIA_WORKER_YIELDTIME[])
        end

        response[:type] == "nowork" && continue

        # The first stolen task is executed right away; the others are queued locally (they can be stolen again)
        tasks = response[:tasks]::Vector{Dict{Symbol, Any}}

        for k in 2:length(tasks)
            t = _local_copy!(tasks[k])
            
            t[:counted] && Threads.atomic_add!(torcalia_stole, UInt(1))
            
            enqueue(t[:level], t)
        end

        return _local_copy!(tasks[1])
    end
    
    task
end

"""
    _take_for_thief(max_tasks::Int)::Vector{Dict{Symbol, Any}}

Removes from the local queues the tasks handed to a thief by a single stealing request: half of the stealable tasks found
(at least one, at most `max_tasks`), coarsest first. The remaining ones are put back for the local worker threads.

At most `2 * max_tasks` tasks are examined, so that serving a request takes bounded time. A termination sentinel is put back
and ends the search, since it is meant for a local worker thread.
"""
@noinline function _take_for_thief(max_tasks::Int)::Vector{Dict{Symbol, Any}}
    found = Dict{Symbol, Any}[]

    while length(found) < 2 * max_tasks
        task = dequeue_steal()
        
        task === NO_TASK && break
        
        if isnothing(task)
            enqueue(UInt(1), nothing)
            break
        end

        push!(found, task)
    end

    isempty(found) && return found

    give = max(1, length(found) ÷ 2)

    # The victim keeps the finer-grained ones
    for task in @view found[give + 1:end]
        enqueue(task[:level], task)
    end

    resize!(found, give)
end

"""
    manager_thread()

Main loop of the manager thread, processing incoming MPI requests from other nodes.

Handles all remote task-coordination operations, such as serving task-stealing requests,
enqueuing incoming tasks, processing task-completion messages, and managing node shutdown.
"""
function manager_thread()
    _torcalia_tls_set_id(Threads.nthreads())
    
    torcalia_terminate_flag[] = false
    
    notify(manager_thread_lock)

    try
        _manager_loop()
    catch err
        _manager_failed(err, catch_backtrace())
    end

    notify(manager_thread_lock)
end

"""
    _task_failed(what::String, err, bt)

Reports that `what` (a task or the main function) threw `err`, with backtrace `bt`, and aborts all MPI processes.
"""
@noinline function _task_failed(what::String, err, bt)
    @error "Torcalia: $what failed on MPI process $(ctx[].rank); aborting all MPI processes"

    showerror(stderr, err, bt); println(stderr)

    flush(stderr); flush(stdout)

    MPI.Abort(ctx[].comm, 1)
end

"""
    _manager_failed(err, bt)

Called when the manager thread throws. Reports the error and aborts all MPI processes.

Without the manager thread, the current MPI process no longer serves task stealing requests, incoming tasks or results, 
so the other processes would wait for it forever. Aborting turns this silent hang into an error with a stack trace.
"""
function _manager_failed(err, bt)
    @error "Torcalia: the manager thread of MPI process $(ctx[].rank) failed; aborting all MPI processes"
    
    # The Torcalia logger prints only the message, so the error and its stack trace are written to stderr explicitly
    showerror(stderr, err, bt); println(stderr)
    
    flush(stderr); flush(stdout)
    
    MPI.Abort(ctx[].comm, 1)
end

"""
    _handle_answer(msg::Dict{Symbol, Any})

Handles the result of a task that was executed by another MPI process: copies it into the task submitted by the current process,
marks that task as completed and releases the tasks that depend on it. Called by the manager thread.

Kept out of `_manager_loop` on purpose (`@noinline`): `_manager_loop` never returns, so values that its frame keeps
(such as the old storage of a vector that grew while a child task was recorded) would stay reachable for the whole run.
"""
@noinline function _handle_answer(msg::Dict{Symbol, Any})
    native_task = _claim_remote_task(msg[:mytask])

    native_task[:out] = msg[:out]

    # The timestamps of `msg` come from the clock of the MPI process that executed the task, which may run on another
    # machine, with a clock that starts at a different time: keep the duration of the execution, and place its end
    # at the arrival of the result, so that the pending time is measured with the clock of the current process
    exec_t = msg[:end_t] - msg[:start_t]
    native_task[:end_t] = time_ns(); native_task[:start_t] = native_task[:end_t] - exec_t

    _child_completed!(native_task[:parent], native_task)

    _capture_time_stats(native_task[:submit_t], native_task[:start_t], native_task[:end_t])

    sync_callback = !isnothing(native_task[:callback]) && !native_task[:async_callback]

    if sync_callback
        # The manager thread delegates the synchronous callback to a local worker thread, 
        # so that it keeps serving MPI messages while the callback is executed
        _delegate_sync_callback(native_task)

    else
        _set_completed!(native_task)

        _notify_completion(native_task)

        !isnothing(native_task[:callback]) ? exec_task_callback(native_task) : nothing

        _release_dependent_tasks(native_task)
    end

    nothing
end

"""
    _manager_loop()

Receives and handles the messages sent to the manager thread until an `"exit"` or `"remove"` message arrives.
"""
function _manager_loop()
    while true
        flag, status = false, nothing; backoff = 1e-6
        
        while !flag
            flag, status = MPI.Iprobe(ctx[].comm, MPI.Status; source = MPI.ANY_SOURCE, tag = TORCALIA_MANAGER_TAG)
            flag || (_nap(backoff); backoff = min(2 * backoff, TORCALIA_MANAGER_YIELDTIME[]))
        end
        
        task = MPI.recv(ctx[].comm; source = status.source, tag = TORCALIA_MANAGER_TAG)

        @match task[:type] begin 
            "exit" => begin
                # Notify the master's node manager thread to terminate
                ctx[].rank == 1 && _notify_master_manager_thread()
                
                break
            end

            "terminate" => begin
                torcalia_terminate_flag[] = true

                # Notify all worker threads to terminate, enqueueing TORCALIA_NUM_WORKERS[] termination signals
                foreach(_ -> enqueue(UInt(1), nothing), 1:TORCALIA_NUM_WORKERS[])
            end

            "enqueue" => begin
                enqueue(task[:level], _local_copy!(task))
            end

            "answer" => begin
                _handle_answer(task)
            end

            "steal" => begin
                # If no task is available for stealing, send a "nowork" response to the requesting MPI process
                # A termination sentinel found in the local workpile is put back by `_take_for_thief`, so that the local
                # worker thread for which it was intended can eventually retrieve it; otherwise, that worker thread
                # may block indefinitely, resulting in a deadlock during shutdown
                stolen = _take_for_thief(TORCALIA_STEAL_MAX[])

                t = if isempty(stolen)
                    Dict{Symbol, Any}(:type => "nowork")
                else
                    torcalia_stolen[] += count(x -> x[:counted]::Bool, stolen)
                    Dict{Symbol, Any}(:type => "stolen", :tasks => Dict{Symbol, Any}[_ship_task(x, "stolen") for x in stolen])
                end

                _send(t, ctx[].comm; dest = status.source, tag = TORCALIA_STEAL_RESPONSE_TAG)
            end

            "enable_stealing" => begin
                TORCALIA_STEALING_ENABLED[] = true
            end

            "disable_stealing" => begin
                TORCALIA_STEALING_ENABLED[] = false
            end
            
            # Handle shutdown initiated by an explicit call to remove_worker()
            "remove" => begin
                shutdown_node_flag[] = true
                
                foreach(_ -> enqueue(UInt(1), nothing), 1:TORCALIA_NUM_WORKERS[])
                
                break
            end

            _ => begin
                @warn "Unknown task type: $(task[:type])"
            end
        end
    end

    nothing
end

"""
    enqueue(level::UInt, task::Union{Dict{Symbol, Any}, Nothing})

Enqueues a task into the appropriate queue based on its priority.

`level` specifies the task's parallelism level, i.e., its depth in the task dependency tree.

Tasks with low priority are enqueued in the corresponding `level` of `torcalia_queue`, whereas tasks with 
medium or high priority are enqueued in `torcalia_priority_queue`.

Tasks are assigned low priority by default (i.e., general-purpose tasks), 
unless an explicit priority is specified when the task is submitted.
"""
@inline function enqueue(level::UInt, task::Union{Dict{Symbol, Any}, Nothing})
    if isnothing(task) || (haskey(task, :priority) && task[:priority] == TaskPriority.low)
        push!(torcalia_queue[level], task)
    
    else
        push!(torcalia_priority_queue, task, task[:priority].val)
    end
    
    _wake_one()
    
    nothing
end

"""
    dequeue()::Union{Dict{Symbol, Any}, Nothing}

Dequeues the next available task from the local queues, i.e., the queues containing tasks assigned to the current MPI process.

Tasks are dequeued according to the following scheduling policy:
    1. Medium and high-priority tasks are dequeued from `torcalia_priority_queue`, with higher-priority tasks served first.
    2. If the priority queue is empty, general-purpose tasks, i.e., those assigned the default priority, are dequeued from `torcalia_queue`, 
       Among these tasks, tasks from higher spawning levels (i.e., coarse-grained/outermost tasks) are prioritized,
       while tasks at the same level are retrieved in FIFO order. 
"""
@inline function dequeue()
    # Check tasks in the priority queue first
    task = _maybepopfirst!(torcalia_priority_queue)
    
    if !isnothing(task)
        return something(task) 
    end

    # From outermost to innermost levels: the outermost (coarsest) task carries the most work,
    # so it best amortizes the cost of moving it to another MPI process
    for level in 1:TORCALIA_QUEUE_LEVELS
        task = maybepopfirst!(torcalia_queue[level]) # -> returns (Some(T), nothing)
        
        if !isnothing(task)
            return something(task) 
        end
    end

    NO_TASK
end

"""
    dequeue_steal()::Union{Dict{Symbol, Any}, Nothing}

Dequeues the next available task that can be stolen from the local queues, 
i.e., the queues containing tasks assigned to the current MPI process, skipping tasks that are pinned to a specific node.

Tasks are dequeued according to the following scheduling policy:
    1. Medium and high-priority tasks are dequeued from `torcalia_priority_queue`, with higher-priority tasks served first.
    2. If the priority queue is empty, general-purpose tasks, i.e., those assigned the default priority, are dequeued from `torcalia_queue`, 
       Among these tasks, tasks from higher spawning levels (i.e., coarse-grained/outermost tasks) are prioritized,
       while tasks at the same level are retrieved in FIFO order. 
"""
@inline function dequeue_steal()
    # Check tasks in the priority queue first
    task_opt = _maybepopfirst!(torcalia_priority_queue)
    
    if !isnothing(task_opt)
        task = something(task_opt)

        # If the task is pinned to a specific node, it cannot be stolen by worker threads on other nodes
        if !task[:forced_node]
            return task
        end

        # Push back because this task is pinned to a specific node and must not be stolen; reinserting prevents it from being lost.
        # A worker may have found the queue empty while the task was out, and gone to sleep: `enqueue` wakes one up
        enqueue(task[:level], task)
    end

    # From outermost to innermost levels: the outermost (coarsest) task carries the most work,
    # so it best amortizes the cost of moving it to another MPI process
    for level in 1:TORCALIA_QUEUE_LEVELS
        task_opt = maybepopfirst!(torcalia_queue[level])
        
        if !isnothing(task_opt)
            task = something(task_opt)
            
            if !(task isa Dict) || !task[:forced_node]
                return task   
            end
            
            # Push back because this task is pinned to a specific node and must not be stolen; reinserting prevents it from being lost
            enqueue(level, task) 
        end
    end

    NO_TASK
end

"""
    wait_tasks_dispatch_loop(done::Function)

Dispatch loop for the `wait()` function.

The calling thread executes pending tasks until the waiting condition `done()` is satisfied. 
The condition is checked before each task is retrieved, so that the thread stops waiting as soon as the tasks it waits for have completed.
"""
function wait_tasks_dispatch_loop(done::Function)
    while !done()
        task = dequeue()
        
        # A termination signal must not be consumed by a waiting thread
        # Re-enqueue it, so that the worker thread for which it was intended can eventually retrieve it
        if isnothing(task)
            enqueue(UInt(1), nothing)
            _nap(TORCALIA_WORKER_YIELDTIME[])
            continue
        end

        if task === NO_TASK
            if ctx[].num_procs > 1 && TORCALIA_STEALING_ENABLED[]
                task = steal()
                
                Threads.atomic_add!(torcalia_steal_attempts, UInt(1))
                
                if task[:type] == "nowork"
                    # Avoid flooding the MPI comm with task stealing requests 
                    _nap(TORCALIA_WORKER_YIELDTIME[])
                    continue
                end
                
                task[:counted] ? Threads.atomic_add!(torcalia_stole, UInt(1)) : nothing
            
            else
                task = _idle_wait(done)
                isnothing(task) && (enqueue(UInt(1), nothing); _nap(TORCALIA_WORKER_YIELDTIME[]); continue)
                task === NO_TASK && continue
            end
        end
        
        task[:start_t] = time_ns()
        work(task)
    end

    nothing
end

"""
    _send(obj, comm::MPI.Comm; dest::Integer, tag::Integer)

Sends the serialized `obj` to process `dest` of `comm`.
"""
function _send(obj, comm::MPI.Comm; dest::Integer, tag::Integer)
    req = isempty(torcalia_shw) && isempty(torcalia_dsm) ? MPI.isend(obj, comm; dest = dest, tag = tag) : MPI.Isend(_serialize_shm(obj), comm; dest = dest, tag = tag)

    while !MPI.Test(req)
        yield()
    end

    nothing
end

const TASK_WIRE_KEYS = (:f, :args, :kwargs, :level, :priority, :forced_node, :counted, :homenode, :mytask)

"""
    _wire_task(task::Dict{Symbol, Any}, type::String)::Dict{Symbol, Any}

Returns the message of type `type` (`"enqueue"` or `"stolen"`) that sends `task` to another MPI process.

The message holds only the entries listed in `TASK_WIRE_KEYS`; `task` itself is not modified.
"""
function _wire_task(task::Dict{Symbol, Any}, type::String)::Dict{Symbol, Any}
    msg = Dict{Symbol, Any}()
    sizehint!(msg, 2 * length(TASK_WIRE_KEYS))

    for k in TASK_WIRE_KEYS
        haskey(task, k) && (msg[k] = task[k])
    end

    msg[:type] = type

    msg
end

"""
    _local_copy!(msg::Dict{Symbol, Any})::Dict{Symbol, Any}

Turns a task received from another MPI process into a descriptor that can be executed locally, 
adding the entries that are not sent (dependency counter, child and dependent task lists, state and output).
"""
function _local_copy!(msg::Dict{Symbol, Any})::Dict{Symbol, Any}
    msg[:deps] = Threads.Atomic{UInt}(0)
    msg[:completed] = Vector{Dict{Symbol, Any}}()
    msg[:dependent] = Vector{Dict{Symbol, Any}}()
    msg[:state] = pending
    msg[:out] = NO_RESULT

    msg
end

"""
    wait(tasks::Union{Vector{Torcalia.Future}, Torcalia.Future, Nothing} = nothing;
         return_completed::Bool = false)::Union{Vector{Torcalia.Future}, Nothing}

Blocks the execution of the calling task until the specified task or tasks have completed.

If `tasks` is omitted, waits for all child tasks spawned by the calling task to complete.

If `return_completed` is `true`, returns a `Vector` of `Future` objects corresponding to the completed tasks. When
`tasks` is omitted, these are the child tasks of the calling task that completed since its previous `wait()` without
`tasks`, except those it has already waited for with `wait(tasks)`.

!!! info "Important"
    Since v0.2.0, `wait()` releases the runtime's references to the tasks it waited for, with or without `tasks`, so
    that a long-running program does not keep every task it ever submitted in memory. Consequently,
    `wait(; return_completed = true)` no longer returns all the child tasks that completed since the start of the
    program, but only those described above. A `Future` returned by `submit` remains valid as long as it is referenced,
    and its result can be read at any time.
"""
function wait(tasks::Union{Vector{Future}, Future, Nothing} = nothing; return_completed::Bool = false)
    isnothing(tasks) && return _waitall(return_completed)

    tasks isa Future && return _waitspec([tasks], return_completed)

    _waitspec(tasks, return_completed)
end

"""
    _waitall(return_completed::Bool)

Waits for all tasks spawned by the current task (child tasks) to complete. 

While waiting, the current worker thread participates in executing pending tasks rather than remaining idle.

If `return_completed` is `true`, returns the `Future` objects for the child tasks that completed since the previous call
of `_waitall` in the current task.

The list of completed child tasks is emptied in both cases: otherwise, a task that keeps submitting and waiting 
(such as the main task of a long-running program) would keep every task it ever submitted alive.
"""
function _waitall(return_completed::Bool)
    main_task = _torcalia_tls_get_curr_task()

    # The thread executing the task that called `wait()` becomes a worker thread until all child tasks have completed
    wait_tasks_dispatch_loop(() -> main_task[:deps][] == 0)

    _torcalia_tls_set_curr_task(main_task)

    lock(completed_tasks_lock)
    
    try
        children = main_task[:completed]::Vector{Dict{Symbol, Any}}
        
        futures = return_completed ? Future[task[:myfuture] for task in children if haskey(task, :myfuture)] : nothing
        
        empty!(children)
        
        return futures
    
    finally
        unlock(completed_tasks_lock)
    end
end

"""
    _waitspec(tasks::Vector{Future}, return_completed::Bool; ref_task::Union{Dict{Symbol, Any}, Nothing} = nothing)

Waits for the specified tasks (`tasks`) to complete.

While waiting, the current worker thread participates in executing pending tasks rather than remaining idle.

If `return_completed` is `true`, returns the `Future` objects for the completed tasks.

If `ref_task` is provided, it is used to identify the reference task for which the specified tasks are being waited on.
"""
function _waitspec(tasks::Vector{Future}, return_completed::Bool; ref_task::Union{Dict{Symbol, Any}, Nothing} = nothing)
    foreach(_check_received, tasks)

    main_task = isnothing(ref_task) ? _torcalia_tls_get_curr_task() : ref_task
    
    rec_tasks = Dict{UInt, Bool}(); pending_tasks = UInt[]

    for task in tasks
        t = task.desc[:mytask]
        
        if !haskey(rec_tasks, t)
            rec_tasks[t] = true; push!(pending_tasks, t)
        
        else
            @warn "Duplicate task detected: $t — will be ignored"
        end
    end

    # A task is considered completed once its state is set to `completed`, regardless of which task submitted it
    # A completed task stays completed, so the scan resumes from the first task not yet seen completed: checking the
    # condition before each task that the waiting thread executes would otherwise cost quadratic time in `length(tasks)`
    next_pending = Ref(1)

    _all_completed() = lock(completed_tasks_lock) do
        i = next_pending[]

        while i <= length(tasks) && tasks[i].desc[:state] == completed
            i += 1
        end

        next_pending[] = i

        i > length(tasks)
    end

    me = _torcalia_tls_get_id()
    foreign = any(task -> Base.get(task.desc, :owner, me) != me, tasks)
    foreign && Threads.atomic_add!(torcalia_foreign_waiters, 1)

    # The thread executing the task that called `wait()` becomes a worker thread until all specified tasks have completed
    try
        wait_tasks_dispatch_loop(_all_completed)
    finally
        foreign && Threads.atomic_sub!(torcalia_foreign_waiters, 1)
    end

    _torcalia_tls_set_curr_task(main_task)

    _drop_waited_children!(main_task, tasks)

    return_completed ? tasks : nothing
end

"""
    _drop_waited_children!(parent::Dict{Symbol, Any}, tasks::Vector{Future})

Removes the tasks of `tasks` that `parent` submitted from its list of completed children.

Tasks waited for with `wait(tasks)` would otherwise stay in that list, and thus alive, until `parent` calls `wait()` or completes.
"""
@noinline function _drop_waited_children!(parent::Dict{Symbol, Any}, tasks::Vector{Future})
    waited = Base.IdSet{Dict{Symbol, Any}}()

    for task in tasks
        Base.get(task.desc, :parent, nothing) === parent && push!(waited, task.desc)
    end

    isempty(waited) && return nothing

    lock(completed_tasks_lock)
    
    try
        filter!(task -> !(task in waited), parent[:completed]::Vector{Dict{Symbol, Any}})
    finally
        unlock(completed_tasks_lock)
    end

    nothing
end

"""
    _remote_workers_sync()

Blocks the calling thread until the main thread of all MPI nodes reaches the barrier.
"""
function _remote_workers_sync()
    req = MPI.Ibarrier(ctx[].comm)
    
    flag = false; backoff = 1e-6
    
    while !flag
        flag = MPI.Test(req)
        flag || (_nap(backoff); backoff = min(2 * backoff, TORCALIA_WORKER_YIELDTIME[]))
    end

    nothing
end

"""
    _release_dependent_tasks(task::Dict{Symbol, Any})

Decrements the dependency counter of each task that depends on the completed `task`, 
and enqueues it for execution on its designated MPI process when its counter reaches zero.
"""
function _release_dependent_tasks(task::Dict{Symbol, Any})
    for dep_task in task[:dependent]
        if Threads.atomic_sub!(dep_task[:deps], UInt(1)) == 1
            ctx[].rank == dep_task[:node] ? enqueue(dep_task[:level], dep_task) : begin
                        _send(_ship_task(dep_task, "enqueue"), ctx[].comm; dest = dep_task[:node], tag = TORCALIA_MANAGER_TAG)
                    end
        end
    end

    lock(dependent_tasks_lock)
    
    try
        empty!(task[:dependent]::Vector{Dict{Symbol, Any}})
    finally
        unlock(dependent_tasks_lock)
    end

    nothing
end

"""
    _delegate_sync_callback(task::Dict{Symbol, Any})

Enqueues the synchronous callback of the specified `task`, which was executed on another MPI process, 
as a high-priority task pinned to the current MPI process. Once the callback has been executed by a worker thread, 
`task` is marked as completed and its dependent tasks are released.
"""
function _delegate_sync_callback(task::Dict{Symbol, Any})
    cb_task = task[:cbtask]
    callback = cb_task[:f]

    cb_task[:f] = out -> begin
        callback(out)

        _set_completed!(task)

        _notify_completion(task)

        _release_dependent_tasks(task)
    end

    cb_task[:args] = (task[:out],)
    cb_task[:submit_t] = time_ns()
    cb_task[:priority] = TaskPriority.high

    enqueue(cb_task[:level], cb_task)
end

"""
    _terminate_nodes()

Sends a termination signal to the manager thread of each remote MPI node, initating the shutdown of its worker threads.

This function is called from the main thread of the master node (MPI rank 0).
"""
function _terminate_nodes() 
    foreach(node -> _send(Dict(:type => "terminate"), ctx[].comm; dest = node, tag = TORCALIA_MANAGER_TAG), 1:(ctx[].num_procs - 1))

    nothing
end

"""
    _terminate_manager_threads()

Sends a termination signal to the manager thread of each remote MPI process.

This function is called from the main thread of the master node (MPI rank 0).
"""
function _terminate_manager_threads()
    foreach(node -> _send(Dict(:type => "exit"), ctx[].comm; dest = node, tag = TORCALIA_MANAGER_TAG), 1:(ctx[].num_procs - 1))

    nothing
end

"""
    _notify_master_manager_thread()

Sends a termination signal to the manager thread of the master node (MPI rank 0).

This function is called by the manager thread of MPI rank 1 immediately after receiving a termination signal from the master node.
"""
function _notify_master_manager_thread()
    _send(Dict(:type => "exit"), ctx[].comm; dest = 0, tag = TORCALIA_MANAGER_TAG)

    nothing
end

"""
    finalize(MPI_finalize::Bool)

Finalizes the `Torcalia` runtime environment. If `MPI_finalize` is `true`, it also finalizes the MPI environment.

!!! note
    If the `Torcalia` runtime was launched with DSM support (on the `ArgoDSM` branch), calling `finalize` also shuts
    down the `ArgoDSM` system and releases its associated resources.
"""
function finalize(MPI_finalize::Bool)
    TORCALIA_USE_MANAGER[] ? Base.wait(manager_thread_lock) : nothing
   
    !shutdown_node_flag[] ? _torcalia_stats() : nothing
    
    # Free all MPI shared-memory windows
    torcalia_stolen[] = 0; _free_shw() 

    # If shutdown_node_flag[] is true, shutdown was explicitly initiated by a call to remove_worker() on the current MPI process
    # Skip the barrier to avoid deadlock
    !shutdown_node_flag[] ? MPI.Barrier(ctx[].comm) : nothing
    
    (MPI_finalize || shutdown_node_flag[]) ? MPI.Finalize() : nothing
end

"""
    _finalize()

Called from the main thread of the master node (MPI rank 0) immediately after 
the primary application task passed to `torcalia.init()` completes.

Initiates the shutdown of the master node's worker threads and sends termination signals to the manager threads 
of all remote MPI nodes to shutdown their worker threads.
"""
function _finalize()
    torcalia_terminate_flag[] = true
    
    foreach(_ -> enqueue(UInt(1), nothing), 1:TORCALIA_NUM_WORKERS[]) 
    
    ctx[].num_procs > 1 ? _terminate_nodes() : nothing
end

"""
    _type_may_hold_future(T, seen)::Bool

Returns `false` if no value of type `T` can contain a `Future`, and `true` otherwise.

Abstract element or field types are treated conservatively, since their values may be of any subtype.
"""
function _type_may_hold_future(@nospecialize(T), seen::Base.IdSet{Any})::Bool
    T isa Union && return _type_may_hold_future(T.a, seen) || _type_may_hold_future(T.b, seen)

    T === Union{} && return false
    
    isconcretetype(T) || return true
    
    T <: Future && return true
    
    (isbitstype(T) || T <: Union{Number, AbstractString, Symbol, Type, Module}) && return false

    T in seen && return false
    
    push!(seen, T)

    T <: AbstractArray && return _type_may_hold_future(eltype(T), seen)
    T <: AbstractDict && return _type_may_hold_future(valtype(T), seen)

    isstructtype(T) && return any(F -> _type_may_hold_future(F, seen), fieldtypes(T))

    false
end

"""
    _may_hold_future(::Type{T})::Bool

Compile-time version of `_type_may_hold_future`: computed once per type and folded into the calling code.
"""
@generated _may_hold_future(::Type{T}) where {T} = _type_may_hold_future(T, Base.IdSet{Any}())

"""
    _scan_deps!(x, task::Dict{Symbol, Any}, deps::Base.RefValue{UInt})

Recursively scans `x` for data dependencies of `task` on other pending tasks.

Values whose type cannot contain a `Future` (e.g., arrays of numbers) are skipped in constant time.
"""
function _scan_deps!(x, task::Dict{Symbol, Any}, deps::Base.RefValue{UInt})
    _may_hold_future(typeof(x)) || return nothing
    
    if x isa Future
        _check_received(x)

        lock(completed_tasks_lock) do
            if x.desc[:state] != completed
                deps[] += 1

                lock(dependent_tasks_lock) do
                    push!(x.desc[:dependent], task)
                end 

                Threads.atomic_add!(task[:deps], UInt(1))
            end
        end
    
    elseif x isa AbstractArray || x isa Tuple
        for y in x
            _scan_deps!(y, task, deps)
        end
    
    elseif x isa AbstractDict
        for y in values(x)
            _scan_deps!(y, task, deps)
        end
    
    else
        for i in 1:nfields(x)
            isdefined(x, i) && _scan_deps!(getfield(x, i), task, deps)
        end
    end

    nothing
end

"""
    _capture_args_deps(task::Dict{Symbol, Any})::Bool

Scans the arguments of the specified `task` to identify any data dependencies on other pending tasks.

If a dependency is found, the function increments the dependency counter of the current task 
and adds it to the dependent list of the task it depends on.

Returns `true` if any dependencies were found, otherwise returns `false`.
"""
function _capture_args_deps(task::Dict{Symbol, Any})::Bool
    deps = Ref(UInt(0))
    
    _scan_deps!(task[:args], task, deps); _scan_deps!(values(task[:kwargs]), task, deps)
    
    deps[] > 0
end

"""
    _ShmSerializer{I<:IO}

Serializes the messages sent to other MPI processes while MPI shared-memory windows or ArgoDSM arrays exist.

It writes each shared array in a message, wherever it is (an argument, an element of a collection, a field of a struct,
a variable captured by a closure, the parent of a view or the result of a task), as a reference to its MPI shared-memory
window or ArgoDSM array instead of its data. The receiving process reads the reference back as its own array on the same
memory, with the default deserializer. Other values are serialized as by `Serialization.Serializer`.

Its fields are those that `Serialization` reads from any `AbstractSerializer`, as in the `ClusterSerializer` of
`Distributed`; from Julia 1.14 on, only `Serialization.Serializer` itself has other fields.
"""
mutable struct _ShmSerializer{I<:IO} <: Serialization.AbstractSerializer
    io::I
    counter::Int
    table::IdDict{Any, Any}
    pending_refs::Vector{Int}
    known_object_data::Dict{UInt64, Any}
    version::Int

    _ShmSerializer(io::I) where {I<:IO} = new{I}(io, 0, IdDict(), Int[], Dict{UInt64, Any}(), Serialization.ser_version)
end

"""
    _ShwRef

Marks, in a serialized message, the reference to an MPI shared-memory window that replaces a shared array.
"""
struct _ShwRef end

"""
    _DsmRef

Marks, in a serialized message, the reference to an ArgoDSM array that replaces a shared array.
"""
struct _DsmRef end

"""
    _serialize_shm(obj)::Vector{UInt8}

Serializes `obj` with a `_ShmSerializer`, in the format that `MPI.deserialize` reads.
"""
function _serialize_shm(obj)::Vector{UInt8}
    io = IOBuffer()
    s = _ShmSerializer(io)

    Serialization.writeheader(s)
    Serialization.serialize(s, obj)

    take!(io)
end

"""
    _shw_ptr(a::Array)::Union{UInt, Nothing}

Returns the pointer that identifies the MPI shared-memory window of `a` on all MPI processes, or `nothing` if `a` is not
on an MPI shared-memory window.
"""
_shw_ptr(a::Array)::Union{UInt, Nothing} = Base.get(torcalia_shw_local_to_master, UInt(pointer_from_objref(a)), nothing)

"""
    _dsm_ptr(a::Array)::Union{UInt, Nothing}

Returns the pointer that identifies the ArgoDSM array of `a` on all MPI nodes, or `nothing` if `a` is not an ArgoDSM
array.
"""
_dsm_ptr(a::Array)::Union{UInt, Nothing} = Base.get(torcalia_dsm_local_to_master, UInt(pointer_from_objref(a)), nothing)

function Serialization.serialize(s::_ShmSerializer, a::Array)
    ptr = _shw_ptr(a)
    ref = _ShwRef

    if isnothing(ptr)
        ptr = _dsm_ptr(a)
        ref = _DsmRef
    end

    isnothing(ptr) && return invoke(Serialization.serialize, Tuple{Serialization.AbstractSerializer, Array}, s, a)

    Serialization.writetag(s.io, Serialization.OBJECT_TAG)
    Serialization.serialize(s, ref)
    Serialization.serialize(s, ptr)
end

function Serialization.serialize(s::_ShmSerializer, a::SubArray{T, N, A}) where {T, N, A<:Array}
    isnothing(_shw_ptr(parent(a))) && isnothing(_dsm_ptr(parent(a))) &&
        return invoke(Serialization.serialize, Tuple{Serialization.AbstractSerializer, SubArray{T, N, A}}, s, a)

    Serialization.serialize_any(s, a)
end

function Serialization.deserialize(s::Serialization.AbstractSerializer, ::Type{_ShwRef})
    ptr = Serialization.deserialize(s)::UInt
    arr = _get_shared_memwin(ptr)

    isnothing(arr) && error("the MPI shared-memory window of a shared array is not available on MPI process $(ctx[].rank)")

    arr
end

function Serialization.deserialize(s::Serialization.AbstractSerializer, ::Type{_DsmRef})
    ptr = Serialization.deserialize(s)::UInt
    arr = _get_argo_dsm(ptr)

    isnothing(arr) && error("the ArgoDSM array of a shared array is not available on MPI process $(ctx[].rank)")

    arr
end

"""
    pdsm_alloc(size::Int, T::Type)

Allocates a distributed shared-memory array of element type `T`  across all MPI processes using ArgoDSM.

The argument `size` specifies the number of elements to allocate, not the size in bytes.
"""
function pdsm_alloc(size::Int, T::Type)
    for rank in Base.filter(r -> r != Int(ctx[].rank), 0:(Int(ctx[].num_procs) - 1))
        submit(_alloc_argo_dsm, size, T, ctx[].rank; node = rank, forced_node = true, counted = false)
    end
    
    n = prod(size)

    ptr = collective_alloc(n * sizeof(T))
    arr = unsafe_wrap(Array{T}, Ptr{T}(ptr), n; own = false)

    id = UInt(pointer_from_objref(arr))
    
    id = MPI.bcast(id, ctx[].comm; root = ctx[].rank)
    
    _reg_argo_dsm(id, arr)

    _waitall(false)
    
    arr
end

"""
    _free_argo_dsm()

Frees all distributed shared-memory arrays allocated by the Torcalia runtime environment using ArgoDSM and finalizes the ArgoDSM environment.
"""
function _free_argo_dsm()
    argo_finalize()
    
    isempty(torcalia_dsm) && return

    empty!(torcalia_dsm)
    empty!(torcalia_dsm_local_to_master)
end

"""
    _alloc_argo_dsm(size::Int, type::Type, master::UInt)

Allocate a distributed shared-memory array of the specified `size` and `type` using ArgoDSM, with the specified `master` MPI process as the owner.

This function is called by a worker thread on each remote MPI process, excluding the owner process.
"""
function _alloc_argo_dsm(size::Int, type::Type, master::UInt)
    n = prod(size)

    ptr = collective_alloc(n * sizeof(type))
    arr = unsafe_wrap(Array{type}, Ptr{type}(ptr), n; own = false)

    id = MPI.bcast(UInt(0), ctx[].comm; root = master)
    
    _reg_argo_dsm(id, arr)
    
    nothing
end

"""
    _reg_argo_dsm(ptr::UInt, buffer)

Registers the specified `buffer` under the corresponding pointer (`ptr`) in the ArgoDSM environment.

Also, maps the buffer's local pointer to its corresponding pointer on the owner process.
"""
function _reg_argo_dsm(ptr::UInt, buffer) 
    torcalia_dsm[ptr] = buffer

    torcalia_dsm_local_to_master[UInt(pointer_from_objref(buffer))] = ptr
end

"""
    _get_argo_dsm(ptr::UInt)

Retrieves the distributed shared-memory array associated with the specified pointer (`ptr`) in the ArgoDSM environment.

If the pointer is not registered, returns `nothing`.
"""
_get_argo_dsm(ptr::UInt) = haskey(torcalia_dsm, ptr) ? torcalia_dsm[ptr] : nothing

"""
    shw_alloc(dim::Tuple{Vararg{Int}}, T::Type)

Allocates an `MPI shared-memory window` of the specified dimensions (`dim`) and element type (`T`) and returns the allocated array.

!!! tip
    The returned array can be passed as an argument to subsequently submitted tasks, allowing tasks executing on MPI processes within the same shared memory island to access the data directly, without explicitly copying the array contents between processes.
"""
function shw_alloc(dim::Tuple{Vararg{Int}}, T::Type)
    for rank in Base.filter(r -> r != Int(ctx[].rank), 0:(Int(ctx[].num_procs) - 1))
        submit(_alloc_shared_memwin, dim, T, ctx[].rank; node = rank, forced_node = true, counted = false)
    end
    
    win, arr = MPI.Win_allocate_shared(Array{T}, dim, ctx[].comm)
    
    ptr = MPI.bcast(UInt(pointer_from_objref(arr)), ctx[].comm; root = ctx[].rank)
    
    _reg_shared_memwin(ptr, arr, win)

    _waitall(false)
    
    arr
end

"""
    _free_shw()

Frees all MPI shared-memory windows allocated by the Torcalia runtime environment.
"""
function _free_shw()
    isempty(torcalia_shw) && return
    
    for (_, (_, win)) in torcalia_shw
        MPI.free(win)
    end
    
    empty!(torcalia_shw)
    empty!(torcalia_shw_local_to_master)
end

"""
    _alloc_shared_memwin(size::Tuple{Vararg{Int}}, type::Type, master::UInt)

Allocate an MPI shared-memory window for the specified `size` and `type`, with the specified `master` MPI process as the owner.

This function is called by a worker thread on each remote MPI process, excluding the owner process.
"""
function _alloc_shared_memwin(size::Tuple{Vararg{Int}}, type::Type, master::UInt)
    win, arr = MPI.Win_allocate_shared(Array{type}, (0,), ctx[].comm)
    
    arr = MPI.Win_shared_query(Array{type}, size, win; rank = master)
    
    ptr = MPI.bcast(UInt(0), ctx[].comm; root = master)
    
    _reg_shared_memwin(ptr, arr, win)
    
    nothing
end

"""
    _reg_shared_memwin(ptr::UInt, buffer, win)

Registers the specified `buffer` and its associated MPI shared-memory window (`win`) under the corresponding pointer (`ptr`).

Also, maps the buffer's local pointer to its corresponding pointer on the owner process.
"""
function _reg_shared_memwin(ptr::UInt, buffer, win) 
    torcalia_shw[ptr] = (buffer, win)

    torcalia_shw_local_to_master[UInt(pointer_from_objref(buffer))] = ptr
end

"""
    _get_shared_memwin(ptr::UInt)

Retrieves the MPI shared-memory window associated with the specified pointer (`ptr`).

If the pointer is not registered, returns `nothing`.
"""
_get_shared_memwin(ptr::UInt) = haskey(torcalia_shw, ptr) ? torcalia_shw[ptr][1] : nothing

"""
    _agg_time_stats()::Tuple{Tuple{UInt, UInt}, Tuple{UInt, UInt}}

Returns the total pending time and count, and the total execution time and count, of the tasks completed on the current MPI node,
summed over all threads, and resets them.

This function is called by the master thread of each MPI node.
"""
function _agg_time_stats()::Tuple{Tuple{UInt, UInt}, Tuple{UInt, UInt}}
    totals = zeros(UInt, 4)

    for base in 0:TIME_STATS_STRIDE:length(torcalia_time_stats) - 1, k in 1:4
        totals[k] += torcalia_time_stats[base + k]
    end

    fill!(torcalia_time_stats, 0)

    (totals[1], totals[2]), (totals[3], totals[4])
end

"""
    _torcalia_stats()

Collects and displays runtime statistics for the Torcalia environment across all MPI nodes, including the number of tasks created, executed, 
stolen, and stolen attempts,the maximum queue depth and the average task pending and execution times.

This function is called by the master thread of each MPI node right before the Torcalia runtime environment is finalized.

WARNING: If an MPI node is shutdown by a call to `remove_worker()`, this function is also called immediately before that node terminates. 
"""
function _torcalia_stats()
    created = Threads.atomic_xchg!(torcalia_created, UInt(0))
    executed = Threads.atomic_xchg!(torcalia_executed, UInt(0))
    
    stole = Threads.atomic_xchg!(torcalia_stole, UInt(0))
    steal_attempts = Threads.atomic_xchg!(torcalia_steal_attempts, UInt(0))
    
    max_queue_depth = Threads.atomic_xchg!(torcalia_max_queue_depth, UInt(0))

    (pending_sum, pending_cnt), (exec_sum, exec_cnt) = _agg_time_stats()

    println(Crayon(foreground = :green)(
        @sprintf("Torcalia [node %d]: created = %d, executed = %d, stole = %d, stolen = %d, steal_attempts = %d, max_queue_depth = %d",
                    ctx[].rank, created, executed, stole, torcalia_stolen[], steal_attempts, max_queue_depth)
    ))

    flush(stdout)

    _local = Float64[pending_sum, pending_cnt, exec_sum, exec_cnt]
    _global = ctx[].num_procs > 1 ? MPI.Reduce(_local, +, 0, ctx[].comm) : _local

    if ctx[].rank == 0
        global task_execution_stats
        
        _global .+= task_execution_stats
        
        total_pending_sum, total_pending_cnt, total_exec_sum, total_exec_cnt = _global
        
        avg_pending = total_pending_cnt == 0 ? 0.0 : total_pending_sum / total_pending_cnt / 1e9
        avg_exec = total_exec_cnt == 0 ? 0.0 : total_exec_sum / total_exec_cnt / 1e9

        println(Crayon(foreground = :magenta)(
            @sprintf("Torcalia [tasks]: average pending time = %.3fs, average execution time = %.3fs",
                    avg_pending, avg_exec)
        ))
    end

    flush(stdout)
    
    nothing
end

"""
    _capture_time_stats(submit_t::UInt64, start_t::UInt64, end_t::UInt64)

Records the pending and execution times of the completed task in the statistics of the calling thread.
"""
function _capture_time_stats(submit_t::UInt64, start_t::UInt64, end_t::UInt64)
    base = TIME_STATS_STRIDE * (Threads.threadid() - 1)

    @inbounds begin
        torcalia_time_stats[base + 1] += start_t - submit_t
        torcalia_time_stats[base + 2] += 1
        torcalia_time_stats[base + 3] += end_t - start_t
        torcalia_time_stats[base + 4] += 1
    end
    
    nothing
end

"""
    spmd(func::Function, args...; return_completed::Bool = true, kwargs...)

Dynamically switches the execution model of the `Torcalia` runtime environment from AMT to SPMD mode, allowing MPI code to be executed directly within the calling function.

Executes `func` on all MPI processes in the `Torcalia` runtime environment, passing the specified positional (`args`) and keyword (`kwargs`) arguments to each invocation.

If `return_completed` is `true`, returns the `Future` objects corresponding to the completed tasks.
"""
function spmd(
    func, 
    args...; 
    counted = true, 
    return_completed = true, 
    kwargs...)
    
    futures = [submit(func, args...; kwargs..., node = node, priority = TaskPriority.high, forced_node = true, counted = counted) 
               for node in 0:Int(ctx[].num_procs) - 1]

    _waitspec(futures, return_completed)
end

"""
    map(func::Function, iterables...;
        chunksize::Union{Int, Nothing} = nothing,
        node::Int = -1, forced_node::Bool = false,
        priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
        args::Tuple = (), kwargs...)

Parallel version of Julia's built-in [`Base.map`](https://docs.julialang.org/en/v1/base/collections/#Base.map) function, applying `func` to each element of the input iterable or to the corresponding elements of multiple input iterables.

The `args` and `kwargs` parameters specify additional positional and keyword arguments, respectively, passed to `func` on each invocation.

Returns a `Vector` containing the results of applying `func` to the input iterables.

!!! note
    When multiple iterables are provided, `func` is applied to corresponding elements from each iterable, following the behavior of `Base.map`. For example, `map(f, [1, 2], [3, 4])` returns `[f(1, 3), f(2, 4)]`.

- `chunksize`: Specifies the number of elements processed by each task. If `chunksize` is not specified, the AMT runtime automatically determines the chunk size based on the number of available workers.

- `node`: Specifies the MPI rank to which the spawned tasks are assigned. If `node` is `-1` (the default), task placement is determined by the runtime's scheduling policy. Otherwise, all tasks are assigned to worker threads on the specified MPI process.

- `forced_node`: Determines whether tasks are pinned to the specified MPI process. If `true`, tasks remain assigned to that process and cannot be stolen by worker threads on other MPI processes. If `false` (the default), tasks may be stolen by workers on other MPI processes when work stealing is enabled.

- `priority`: Specifies the priority level of the tasks. Supported values are `TaskPriority.low` (the default), `TaskPriority.medium`, and `TaskPriority.high`.
"""
function map(
    func::Function, 
    iterables...; 
    chunksize::Union{Int, Nothing} = nothing, 
    node::Int = -1, 
    counted::Bool = true, 
    forced_node::Bool = false, 
    priority::TaskPriorityLevel = TaskPriority.low, 
    args::Tuple = (), 
    kwargs...)

        items = zip(iterables...)

    _wrapper = x -> func(x..., args...; kwargs...)
    
    if isempty(items)
        empty = Base.promote_op(_wrapper, eltype(items))[]

        return all(x -> size(x) == size(iterables[1]), iterables) ? reshape(empty, size(iterables[1])...) : empty
    end

    chunksize = something(chunksize, max(cld(length(items), ctx[].num_procs * TORCALIA_NUM_WORKERS[]), 1))
    
    futures = if chunksize == 1
        [submit(_wrapper, x; node = node, counted = counted, forced_node = forced_node, priority = priority) for x in items]
    
    else
        _ch_wrapper = ch -> [_wrapper(x) for x in ch]
        
        [submit(_ch_wrapper, ch; node = node, counted = counted, forced_node = forced_node, priority = priority) 
                for ch in Iterators.partition(items, chunksize)]
    end
    
    _waitspec(futures, false)
    
    results = [result(t) for t in futures]
    
    flat = chunksize == 1 ? results : vcat(results...)
    all(x -> size(x) == size(iterables[1]), iterables) ? reshape(flat, size(iterables[1])...) : flat   
end

"""
    starmap(func::Function, iterable;
            chunksize::Union{Int, Nothing} = nothing,
            node::Int = -1, forced_node::Bool = false,
            priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
            args::Tuple = (), kwargs...)

Parallel version of Python's [`itertools.starmap`](https://docs.python.org/3/library/itertools.html#itertools.starmap), applying `func` to each element of the provided `iterable`, unpacking the elements of the iterable as separate arguments to `func`.

Returns a `Vector` containing the results of applying `func` to the elements of `iterable`.

!!! note
    Unlike `map`, which passes each element of the iterable to `func` as a single argument, `starmap` unpacks each element and passes its components as separate arguments. For example,

    `map(f, [(1, 2), (3, 4)])` returns `[f((1, 2)), f((3, 4))]`, whereas `starmap(f, [(1, 2), (3, 4)])` returns `[f(1, 2), f(3, 4)]`.
"""
function starmap(
    func::Function, 
    iterable; 
    chunksize::Union{Int, Nothing} = nothing, 
    node::Int = -1, 
    counted::Bool = true, 
    forced_node::Bool = false, 
    priority::TaskPriorityLevel = TaskPriority.low, 
    args::Tuple = (), 
    kwargs...)

    chunksize = something(chunksize, max(cld(length(iterable), ctx[].num_procs * TORCALIA_NUM_WORKERS[]), 1))

    _wrapper = x -> func(x..., args...; kwargs...)
    
    futures = if chunksize == 1
        [submit(_wrapper, x; node = node, counted = counted, forced_node = forced_node, priority = priority) for x in iterable]
    
    else
        _ch_wrapper = ch -> [func(x..., args...; kwargs...) for x in ch]
        
        [submit(_ch_wrapper, ch; node = node, counted = counted, forced_node = forced_node, priority = priority) 
                for ch in Iterators.partition(iterable, chunksize)]
    end

    _waitspec(futures, false)
    
    results = [result(t) for t in futures]
    
    # Narrow the element type of the collected results (e.g., `Vector{Any}` -> `Vector{Int}`)
    identity.(chunksize == 1 ? results : Base.reduce(vcat, results))
end

"""
    AsyncResult

Handle of an asynchronous algorithmic skeleton, returned by `map_async` and `starmap_async`. It is passed to `ready`,
`wait`, and `get` to check the completion of the skeleton's tasks and to retrieve their results.
"""
mutable struct AsyncResult
    tasks::Vector{Future}
end

"""
    ready(skeleton::AsyncResult)::Bool

Returns `true` if all tasks associated with the asynchronous algorithmic skeleton represented by `skeleton` have completed, and `false` otherwise.
"""
@inline function ready(ar::AsyncResult)::Bool
    all(t -> t.desc[:state] == completed, ar.tasks)
end

"""
    wait(skeleton::AsyncResult)

Waits until all tasks associated with the asynchronous algorithmic skeleton represented by `skeleton` have completed.
"""
function wait(ar::AsyncResult)
    _waitspec(ar.tasks, false)
end

"""
    get(skeleton::AsyncResult)

Waits for all tasks associated with the asynchronous algorithmic skeleton represented by `skeleton` to complete and returns the resulting `Vector`.
"""
function get(ar::AsyncResult)
    _waitspec(ar.tasks, false)
    
    results = [result(t) for t in ar.tasks]
    all(x -> isa(x, AbstractArray), results) ? collect(Iterators.flatten(results)) : results
end

"""
    map_async(func::Function, iterables...;
              chunksize::Union{Int, Nothing} = nothing,
              node::Int = -1, forced_node::Bool = false,
              priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
              callback = nothing, args::Tuple = (), kwargs...)

Asynchronous version of `map`, applying `func` to each element of the input iterable or to the corresponding elements of multiple input iterables in parallel.

Returns an `AsyncResult` object that can be used to check the completion status of the tasks and retrieve their results.

The optional `callback` parameter specifies a function that is invoked once all tasks have completed. The callback receives the collected results as its argument.

!!! info "Important"
    Unlike `map`, which blocks until all spawned tasks have completed, `map_async` returns immediately with an `AsyncResult` object, allowing the calling thread to continue execution while the tasks run in the background.
"""
function map_async(
    func::Function, 
    iterables...; 
    chunksize::Union{Int, Nothing} = nothing, 
    node::Int = -1, 
    counted::Bool = true, 
    forced_node::Bool = false, 
    priority::TaskPriorityLevel = TaskPriority.low, 
    callback = nothing, 
    args::Tuple = (), 
    kwargs...)

    items = zip(iterables...) 

    chunksize = something(chunksize, max(cld(length(iterables[1]), ctx[].num_procs * TORCALIA_NUM_WORKERS[]), 1))

    _wrapper = x -> func(x..., args...; kwargs...)

    futures = if chunksize == 1
        [submit(_wrapper, x; node = node, counted = counted, forced_node = forced_node, priority = priority) for x in items]
    
    else
        _ch_wrapper = ch -> [_wrapper(x) for x in ch]
        
        [submit(_ch_wrapper, ch; node = node, counted = counted, forced_node = forced_node, priority = priority) 
                for ch in Iterators.partition(items, chunksize)]
    end

    if !isnothing(callback)
        function _exec_cb(ref_task, tasks, cb)
            _waitspec(tasks, false; ref_task = ref_task)
            
            res = [result(t) for t in tasks]
            res = all(x -> isa(x, AbstractArray), res) ? vcat(res...) : res
            
            cb(res)
        end
        
        ref_task = _torcalia_tls_get_curr_task(); _node = ctx[].rank
        
        submit((tasks, cb) -> _exec_cb(ref_task, tasks, cb), futures, callback; node = Int(_node), forced_node = true)
    end

    AsyncResult(futures)
end

"""
    starmap_async(func::Function, iterable;
                  chunksize::Union{Int, Nothing} = nothing,
                  node::Int = -1, forced_node::Bool = false,
                  priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
                  callback = nothing, args::Tuple = (), kwargs...)

Asynchronous version of `starmap`, applying `func` to each element of the provided `iterable` in parallel, unpacking the elements of the iterable as separate arguments to `func`.

Returns an `AsyncResult` object that can be used to check the completion status of the tasks and retrieve their results.

The optional `callback` parameter specifies a function that is invoked once all tasks have completed. The callback receives the collected results as its argument.

!!! info "Important"
    Unlike `starmap`, which blocks until all spawned tasks have completed, `starmap_async` returns immediately with an `AsyncResult` object, allowing the calling thread to continue execution while the tasks run in the background.
"""
function starmap_async(
    func::Function, 
    iterable; 
    chunksize::Union{Int, Nothing} = nothing, 
    node::Int = -1, 
    counted::Bool = true, 
    forced_node::Bool = false, 
    priority::TaskPriorityLevel = TaskPriority.low, 
    callback = nothing, 
    args::Tuple = (), 
    kwargs...)

    chunksize = something(chunksize, max(cld(length(iterable), ctx[].num_procs * TORCALIA_NUM_WORKERS[]), 1))

    _wrapper = x -> func(x..., args...; kwargs...)

    futures = if chunksize == 1
        [submit(_wrapper, x; node = node, counted = counted, forced_node = forced_node, priority = priority) for x in iterable]
    
    else
        _ch_wrapper = ch -> [_wrapper(x) for x in ch]
       
        [submit(_ch_wrapper, ch; node = node, counted = counted, forced_node = forced_node, priority = priority) 
                for ch in Iterators.partition(iterable, chunksize)]
    end

    if !isnothing(callback)
        function _exec_cb(ref_task, tasks, cb)
            _waitspec(tasks, false; ref_task = ref_task)
            res = [result(t) for t in tasks]
            res = all(x -> isa(x, AbstractArray), res) ? vcat(res...) : res
            cb(res)
        end
        
        ref_task = _torcalia_tls_get_curr_task(); _node = ctx[].rank
        
        submit((tasks, cb) -> _exec_cb(ref_task, tasks, cb), futures, callback; node = Int(_node), forced_node = true)
    end

    AsyncResult(futures)
end

"""
    reduce(func::Function, data::AbstractArray;
           chunksize::Union{Int, Nothing} = nothing,
           direction::Symbol = :column, mode::String = "1d",
           node::Int = -1, forced_node::Bool = false,
           priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
           args::Tuple = (), kwargs...)

Parallel version of Julia's built-in [`Base.reduce`](https://docs.julialang.org/en/v1/base/collections/#Base.reduce-Tuple{Any,%20Any}) function, applying the given binary associative operation `func` to reduce the provided `data` along the specified `direction`.

The `data` argument can be either a `Vector` or a `Matrix`. The reduction operation depends on the input type and the values of `direction` and `mode`:

- `Vector`

  Reduces all elements of `data` to a single scalar. The `direction` and `mode` parameters do not affect the reduction.

- `Matrix`

  The `direction` parameter specifies the dimension along which the reduction is performed:

  - `:column` (default): Reduces each column across its rows.

  - `:row`: Reduces each row across its columns.

  The `mode` parameter determines the reduction output structure:

  - `"1d"` (default): Reduces each row or column to a single scalar, returning a `Vector` of reduced values.

  - `"2d"`: Performs a two-stage reduction, first along the specified direction and then over the resulting `Vector`, returning a single scalar. This mode requires `data` to be a `Matrix`.

Returns a scalar (e.g., `Int`, `Float64`) or a `Vector`, depending on the input type and the selected reduction mode.

!!! note
    The following examples illustrate the different reduction modes: `reduce(+, 1:3)` returns `6`, `reduce(+, [1 2 3; 4 5 6])` returns `[5, 7, 9]`, `reduce(+, [1 2 3; 4 5 6]; direction = :row)` returns `[6, 15]`, and `reduce(+, [1 2 3; 4 5 6]; mode = "2d")` returns `21`.
"""
function reduce(
    func::Function, 
    data::AbstractArray; 
    chunksize::Union{Int, Nothing} = nothing, 
    direction::Symbol = :column, 
    mode::String = "1d", 
    node::Int = -1, 
    counted::Bool = true, 
    forced_node::Bool = false, 
    priority::TaskPriorityLevel = TaskPriority.low, 
    args::Tuple = (), 
    kwargs...)

    if !(direction in (:column, :row))
        @error "direction must be :column or :row"
        MPI.Abort(ctx[].comm, 1)
    end

    if !(mode in ("1d", "2d"))
        @error "mode must be \"1d\" or \"2d\""
        MPI.Abort(ctx[].comm, 1)
    end

    if mode == "2d" && isa(data, AbstractVector) 
        @error "2D reduction requires a matrix."
        MPI.Abort(ctx[].comm, 1)
    end

    isa(chunksize, Int) && chunksize == 1 && (@warn "Reduction chunksize cannot be 1. Setting to 2."; chunksize = 2)
    
    ndim = isa(data, AbstractVector) ? length(data) : (direction === :column ? size(data, 1) : size(data, 2))
    
    if ndim == 1
        return (data isa AbstractVector ? data[1] : (mode === "1d" ? (direction === :column ? data[1, :] : data[:, 1]) :
                (direction === :column ? reduce(func, data[1, :]; chunksize = chunksize, node = node, 
                forced_node = forced_node, priority = priority, args = args, kwargs...) 
                : reduce(func, data[:, 1]; chunksize = chunksize, node = node, 
                forced_node = forced_node, priority = priority, args = args, kwargs...))))
    end
    
    chunksize = something(chunksize, max(cld(ndim, ctx[].num_procs * TORCALIA_NUM_WORKERS[]), 2))

    local_reduce(x) = begin
        if isa(x, AbstractVector)
            acc = x[1]
            
            @inbounds for i in 2:length(x)
                acc = func(acc, x[i], args...; kwargs...)
            end
            
            return acc
        
        else
            rows, cols = size(x)
            
            if direction === :column
                acc = [x[1, j] for j in 1:cols]
                
                @inbounds for j in 1:cols
                    @simd for i in 2:rows
                        acc[j] = func(acc[j], x[i,j], args...; kwargs...)
                    end
                end
            
            else
                acc = [x[i, 1] for i in 1:rows]
                
                @inbounds for i in 1:rows
                    @simd for j in 2:cols
                        acc[i] = func(acc[i], x[i,j], args...; kwargs...)
                    end
                end
            end
            
            return acc
        end
    end

    current = data
    
    while true
        len = isa(current, AbstractVector) ? length(current) :
              (direction === :column ? size(current, 1) : size(current, 2))

        if len ≤ chunksize
            res = len == 1 ? (current isa AbstractVector ? current[1] :
                               direction === :column ? current[1, :] : current[:, 1]) :
                  local_reduce(current)
            break
        end

        if current isa AbstractVector
            @views chunks = [current[i:min(i+chunksize-1, len)] for i in 1:chunksize:len]
        
        elseif direction === :column
            @views chunks = [current[i:min(i+chunksize-1, len), :] for i in 1:chunksize:len]
        
        else
            @views chunks = [current[:, i:min(i+chunksize-1, len)] for i in 1:chunksize:len]
        end

        futures = submit.(local_reduce, chunks; node = node, counted = counted, forced_node = forced_node, priority = priority)
        
        _waitspec(futures, false)
        
        partials = result.(futures)

        if all(p -> p isa AbstractVector, partials)
            current = direction === :column ? vcat(reshape.(partials, 1, :)...) :
                                             hcat(reshape.(partials, :, 1)...)
        
                                            else
            current = partials  
        end
    end

    if mode == "2d"
        while length(res) > chunksize
            chunks = [@view res[i:min(i+chunksize-1, length(res))] for i in 1:chunksize:length(res)]
            
            futures = submit.(local_reduce, chunks; node = node, counted = counted, forced_node = forced_node, priority = priority)
            
            _waitspec(futures, false)
            
            res = result.(futures)
        end
        
        res = res isa AbstractVector ? (length(res) == 1 ? res[1] : local_reduce(res)) : res
    end

    res
end

"""
    mapReduce(map_func::Function, reduce_func::Function, iterables...;
              chunksize::Union{Int, Nothing} = nothing,
              direction::Symbol = :column,
              mode::String = "1d", node::Int = -1,
              forced_node::Bool = false,
              priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
              args::Tuple = (), kwargs...)

Parallel version of Julia's built-in [`Base.mapreduce`](https://docs.julialang.org/en/v1/base/collections/#Base.mapreduce-Tuple{Any,%20Any,%20Any}) function. Combines the parallel `map` and `reduce` operations into a single algorithmic skeleton. It applies `map_func` to the elements of the input iterable or to the corresponding elements of multiple input iterables, then reduces the resulting values using `reduce_func`.

Returns the result of the reduction performed by `reduce_func` on the output elements of `map_func`.

!!! note
    For example, `mapReduce(f, g, [1, 2, 3])` computes `g(f(1), f(2), f(3))`.
"""
function mapReduce(
    map_func::Function, 
    reduce_func::Function, 
    iterables...; 
    chunksize::Union{Int, Nothing} = nothing, 
    direction::Symbol = :column, 
    mode::String = "1d", 
    node::Int = -1, 
    counted::Bool = true, 
    forced_node::Bool = false, 
    priority::TaskPriorityLevel = TaskPriority.low, 
    args::Tuple = (),
    kwargs...)

    chunksize = something(chunksize, max(cld(length(iterables[1]), ctx[].num_procs * TORCALIA_NUM_WORKERS[]), 1))

    map_items = map(map_func, iterables...; chunksize = chunksize, node = node, counted = counted, forced_node = forced_node,
                    priority = priority, args = args, kwargs...)

    reduce(reduce_func, map_items; chunksize = chunksize, direction = direction, mode = mode, node = node, counted = counted,
           forced_node = forced_node, priority = priority, args = args, kwargs...)
end

"""
    filter(func::Function, iterables...;
           chunksize::Union{Int, Nothing} = nothing,
           node::Int = -1, forced_node::Bool = false,
           priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
           args::Tuple = (), kwargs...)

Parallel version of Julia's built-in [`Base.filter`](https://docs.julialang.org/en/v1/base/collections/#Base.filter) function, applying `func` to each element of the provided `iterables` and returning a `Vector` containing the elements of the input iterables for which `func` returns `true`.

!!! note
    For example, `filter(iseven, 1:8)` returns `[2, 4, 6, 8]`.
"""
function filter(
    func::Function, 
    iterables...; 
    chunksize::Union{Int, Nothing} = nothing,  
    node::Int = -1, 
    counted::Bool = true, 
    forced_node::Bool = false, 
    priority::TaskPriorityLevel = TaskPriority.low, 
    args::Tuple = (), 
    kwargs...)

    items = zip(iterables...)
    T = eltype(iterables[1])
   
    _constr = iterables[1] isa AbstractArray ? collect : iterables[1] isa Tuple ? Tuple : typeof(iterables[1])

    chunksize = something(chunksize, max(cld(length(iterables[1]), ctx[].num_procs * TORCALIA_NUM_WORKERS[]), 1))

    _wrapper = chunksize == 1 ? (x -> func(x..., args...; kwargs...) ? Some(T(x[1])) : nothing) :
        (ch -> begin out = Vector{T}(); for x in ch func(x..., args...; kwargs...) && push!(out, T(x[1])); end; out end)

    futures = chunksize == 1 ? [submit(_wrapper, x; node = node, counted = counted, forced_node = forced_node, priority = priority) for x in items] :
                               [submit(_wrapper, ch; node = node, counted = counted, forced_node = forced_node, priority = priority) 
                                        for ch in Iterators.partition(items, chunksize)]
                
    _waitspec(futures, false)

    results = [result(t) for t in futures]
    
    _constr(chunksize == 1 ? T[something(x) for x in results if x !== nothing] : Base.reduce(vcat, results; init = T[]))
end

"""
    mapPairs(func::Function, xs::AbstractVector, ys::AbstractVector;
             chunksize::Union{Int, Nothing} = nothing,
             node::Int = -1, forced_node::Bool = false,
             priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
             args::Tuple = (), kwargs...)

Applies `func` in parallel to every pair of elements from `xs` and `ys`, covering their Cartesian product.

Returns a `Matrix` of size `length(xs) × length(ys)`, where the entry at position `(i, j)` contains the result of applying `func` to `xs[i]` and `ys[j]`.

!!! note
    For example, `mapPairs(+, [1, 2], [10, 20])` returns `[11 21; 12 22]`.
"""
function mapPairs(
    func::Function, 
    xs::AbstractVector, 
    ys::AbstractVector; 
    chunksize::Union{Int, Nothing} = nothing, 
    node::Int = -1, 
    counted::Bool = true, 
    forced_node::Bool = false, 
    priority::TaskPriorityLevel = TaskPriority.low, 
    args::Tuple = (), 
    kwargs...)

    nx, ny = length(xs), length(ys)

    chunksize = something(chunksize, max(cld(length(xs) * length(ys), ctx[].num_procs * TORCALIA_NUM_WORKERS[]), 1))
    
    idx_pairs = Iterators.product(1:nx, 1:ny)
    chunks = chunksize == 1 ? [(i,) for i in idx_pairs] : Iterators.partition(idx_pairs, chunksize)

    futures = vec([submit(ch -> [func(xs[i], ys[j], args...; kwargs...) for (i,j) in ch], ch; node = node, 
                          counted = counted, forced_node = forced_node, priority = priority) for ch in chunks])

    _waitspec(futures, false)

    partials = Iterators.flatten(result.(futures))
    T = typeof(first(partials)); results = Array{T}(undef, nx, ny)

    for (val, (i,j)) in zip(Iterators.flatten(result.(futures)), idx_pairs)
        results[i,j] = val
    end

    results
end

"""
    mapPairsReduce(map_func::Function, reduce_func::Function,
                   xs::AbstractVector, ys::AbstractVector;
                   chunksize::Union{Int, Nothing} = nothing,
                   direction::Symbol = :column, mode::String = "1d",
                   node::Int = -1, forced_node::Bool = false,
                   priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
                   args::Tuple = (), kwargs...)

Combines the parallel `mapPairs` and `reduce` operations into a single algorithmic skeleton. It applies `map_func` to every pair of elements in the Cartesian product of `xs` and `ys`, then reduces the resulting values using `reduce_func`.

Returns the result of the reduction performed by `reduce_func`.

!!! note
    For example, `mapPairsReduce(f, g, [1, 2], [3, 4])` computes `g(f(1, 3), f(1, 4), f(2, 3), f(2, 4))`.
"""
function mapPairsReduce(
    map_func::Function, 
    reduce_func::Function, 
    xs::AbstractVector, 
    ys::AbstractVector; 
    chunksize::Union{Int, Nothing} = nothing, 
    direction::Symbol = :column, 
    mode::String = "1d", 
    node::Int = -1, 
    counted::Bool = true, 
    forced_node::Bool = false, 
    priority::TaskPriorityLevel = TaskPriority.low, 
    args::Tuple = (), 
    kwargs...)

    chunksize = something(chunksize, max(cld(length(xs) * length(ys), ctx[].num_procs * TORCALIA_NUM_WORKERS[]), 1))
    
    mapPair_mat = mapPairs(map_func, xs, ys; chunksize = chunksize, node = node, counted = counted,
                           forced_node = forced_node, priority = priority, args = args, kwargs...)

    reduce(reduce_func, mapPair_mat; chunksize = chunksize, direction = direction, mode = mode, node = node, counted = counted,
           forced_node = forced_node, priority = priority, args = args, kwargs...)
end

"""
    scan(func::Function, data::AbstractVector;
         chunksize::Union{Int, Nothing} = nothing,
         mode::String = "inclusive", identity::Union{Any, Nothing} = nothing,
         node::Int = -1, forced_node::Bool = false,
         priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
         args::Tuple = (), kwargs...)

Computes the prefix scan of `data` in parallel using the specified associative binary operation `func`.

The `identity` parameter specifies the identity element used for an exclusive scan. If `identity` is not specified, it defaults to `0`.

The `mode` parameter determines the type of scan:

- `"inclusive"` (default): Each output element includes the corresponding input element.

- `"exclusive"`: Each output element excludes the corresponding input element. The scan starts with the value specified by `identity`.

Returns a `Vector` containing the prefix scan results, with the same length as `data`.

!!! note
    For example, `scan(+, [1, 2, 3, 4], mode = "inclusive")` returns `[1, 3, 6, 10]`, whereas `scan(+, [1, 2, 3, 4], mode = "exclusive", identity = 0)` returns `[0, 1, 3, 6]`.
"""
function scan(
    func::Function, 
    data::AbstractVector; 
    chunksize::Union{Int, Nothing} = nothing, 
    mode::String = "inclusive", 
    identity::Union{Any, Nothing} = nothing, 
    node::Int = -1, 
    counted::Bool = true, 
    forced_node::Bool = false, 
    priority::TaskPriorityLevel = TaskPriority.low, 
    args::Tuple = (), 
    kwargs...)
    
     if !(mode in ("inclusive", "exclusive"))
        @error "mode must be \"inclusive\" or \"exclusive\""
        MPI.Abort(ctx[].comm, 1)
    end
    
    T = eltype(data)

    if identity !== nothing && !(identity isa T)
        @error "identity type must match data element type"
        MPI.Abort(ctx[].comm, 1)
    end

    ndim = length(data)
    chunksize = something(chunksize, max(cld(ndim, ctx[].num_procs * TORCALIA_NUM_WORKERS[]), 1))

    prefix_chunk = (x, args...; kwargs...) -> begin
        _x = collect(x)
        res = similar(_x)
        
        res[1] = _x[1]
        
        for i in 2:length(_x)
            res[i] = func(res[i-1], _x[i], args...; kwargs...)
        end
        
        res
    end
    
    _wrapper_prefix = x -> prefix_chunk(x, args...; kwargs...)
    
    futures = [submit(_wrapper_prefix, ch; node = node, counted = counted, forced_node = forced_node, priority = priority) 
               for ch in Iterators.partition(data, chunksize)]
    
    _waitspec(futures, false)
    
    chunk_pref = [result(f) for f in futures]

    _chunk_acc = [c[end] for c in chunk_pref]
    
    _total_acc = similar(_chunk_acc); _total_acc[1] = _chunk_acc[1]
    
    for i in 2:length(_chunk_acc)
        _total_acc[i] = func(_total_acc[i-1], _chunk_acc[i], args...; kwargs...)
    end

    _wrapper_offset = (c, offset) -> [func(offset, x, args...; kwargs...) for x in c]

    futures = [submit(_wrapper_offset, ch, off; node = node, counted = counted, forced_node = forced_node, priority = priority)
               for (ch, off) in zip(chunk_pref[2:end], _total_acc[1:end-1])]

    _waitspec(futures, false)

    results = [chunk_pref[1], (result(f) for f in futures)...]

    if mode == "inclusive"
        return vcat(results...)
    end
    
    identity = identity === nothing ? zero(T) : identity
        
    [identity; vcat(results...)[1:end-1]]
end

"""
    add_worker(; num_procs::Int = 1, weights::Union{Vector{Int}, Nothing} = nothing)

Launches additional MPI processes in the `Torcalia` runtime environment.

The `num_procs` parameter specifies the number of new MPI processes to launch.

The `weights` parameter is an optional vector of integers specifying the weight for each new process, which is required if the selected distribution policy is *weighted round-robin* (`WRR`). The length of `weights` must match `num_procs`.

!!! info "Important"
    Each new MPI process is launched with the same number of Julia threads as the MPI processes used to initially launch the `Torcalia` runtime environment.
"""
function add_worker(; num_procs::Int = 1, weights::Union{Vector{Int}, Nothing} = nothing)

    if TORCALIA_DISTRIBUTION_POLICY[] == WRR
        if isnothing(weights)
            @error "Node launch aborted: Weighted Round-Robin (WRR) policy requires node weights"
            return 
            
        elseif length(weights) != num_procs
            @error "Node launch aborted: expected $(num_procs) weights for WRR, got $(length(weights))"
            return
        end
    end

    function _launch_mpi_workers(; num_procs::Int, weights::Union{Vector{Int}, Nothing})
        threads = TORCALIA_NUM_WORKERS[] + (TORCALIA_USE_MANAGER[] ? 1 : 0)

        if VERSION >= v"1.12"
            threads = "$threads,0"
        end

        MPI.Barrier(ctx[].comm)

        julia_cmd = Base.julia_cmd()
        project = Base.active_project()

        spawn_args = String[
            julia_cmd.exec[2:end]...,
            "--threads=$threads",
            (isnothing(project) ? String[] : ["--project=$project"])...,
            PROGRAM_FILE,
            ARGS...
        ]

        intercomm = MPI.Comm_spawn(
                    julia_cmd.exec[1],
                    spawn_args,
                    num_procs,
                    ctx[].comm
                )
        
        # Merge the intercommunicator into a new intracommunicator that includes both the parent (initial) and child processes
        ctx[].comm = MPI.Intercomm_merge(intercomm, false)
        ctx[].num_procs = MPI.Comm_size(ctx[].comm)

        MPI.Barrier(ctx[].comm)
        
        if TORCALIA_DISTRIBUTION_POLICY[] == WRR
            append!(node_weights[], weights)
            node_weights_cumsum[] = cumsum(node_weights[])
        end
        
        node_weights_cumsum[] = TORCALIA_DISTRIBUTION_POLICY[] == WRR ? cumsum(node_weights[]) : node_weights_cumsum[]

        if ctx[].rank == 0
            message = TORCALIA_STEALING_ENABLED[] ? "enable_stealing" : "disable_stealing"
            
            msg_dict = Dict(:type => message)

            # Set the state (enabled/disabled) of the stealing mechanism on the newly added nodes 
            foreach(node -> _send(msg_dict, ctx[].comm; dest = Int(node), tag = TORCALIA_MANAGER_TAG), (ctx[].num_procs - num_procs):(ctx[].num_procs - 1))
            
            # Configure the scheduling policy on the newly added nodes
            tasks = [submit(_set_policy, TORCALIA_DISTRIBUTION_POLICY[], node_weights[]; node = Int(node), counted = false, 
                            forced_node = true) for node in (ctx[].num_procs - num_procs):(ctx[].num_procs - 1)]
            
            _waitspec(tasks, false)
        end
    end

    spmd(_launch_mpi_workers; num_procs = num_procs, weights = weights, counted = false) 
end

"""
    remove_worker(; node_id::Int)

Removes the specified MPI process from the `Torcalia` runtime environment.

The `node_id` parameter specifies the rank of the MPI process to remove.

!!! warning
    Only MPI processes added after the initial launch of the `Torcalia` runtime environment can be removed.
"""
function remove_worker(; node_id::Int)
    if node_id < 0 || node_id >= ctx[].num_procs
        @error "Node removal aborted: invalid node ID ($node_id)"
        return
    end

    if node_id < TORCALIA_INIT_NODES[]
        @error "Node removal aborted: initial (parent) nodes cannot be removed"
        return
    end

    """
        _split_comm(node::Int) [Helper]
    
    Splits the communicator to exclude the specified node (`node`).
    """
    function _split_comm(node::Int)
        updated_comm = MPI.Comm_split(ctx[].comm, 0, ctx[].rank)
        
        ctx[].comm = updated_comm
        ctx[].rank = MPI.Comm_rank(ctx[].comm)
        ctx[].num_procs = MPI.Comm_size(ctx[].comm)

        if TORCALIA_DISTRIBUTION_POLICY[] == WRR
            deleteat!(node_weights[], node + 1)
            node_weights_cumsum[] = cumsum(node_weights[])
        end

        MPI.Barrier(ctx[].comm)

        nothing
    end

    """
        _get_stats()::Vector{Float64} [Helper]

    Displays and returns task execution statistics for the calling MPI process.

    This function is called by a worker thread on the MPI process being removed.
    """
    function _get_stats()::Vector{Float64}
        created = Threads.atomic_xchg!(torcalia_created, UInt(0))
        executed = Threads.atomic_xchg!(torcalia_executed, UInt(0))
        
        stole = Threads.atomic_xchg!(torcalia_stole, UInt(0))
        steal_attempts = Threads.atomic_xchg!(torcalia_steal_attempts, UInt(0))
        
        max_queue_depth = Threads.atomic_xchg!(torcalia_max_queue_depth, UInt(0))

        (pending_sum, pending_cnt), (exec_sum, exec_cnt) = _agg_time_stats()

        _local = Float64[pending_sum, pending_cnt, exec_sum, exec_cnt]

        println(Crayon(foreground = :green)(
            @sprintf("Torcalia [node %d]: created = %d, executed = %d, stole = %d, stolen = %d, steal_attempts = %d, max_queue_depth = %d",
                        ctx[].rank, created, executed, stole, torcalia_stolen[], steal_attempts, max_queue_depth)
        ))

        flush(stdout)
        
        _local
    end

    task = submit(_get_stats; node = node_id, priority = TaskPriority.high, counted = false, forced_node = true)

    wait(task)

    global task_execution_stats

    # Record the task execution statistics from the removed node
    task_execution_stats .+= result(task)

    # Trigger the specified node to initiate its shutdown
    _send(Dict(:type => "remove"), ctx[].comm; dest = node_id, tag = TORCALIA_MANAGER_TAG)

    tasks = [submit(_split_comm, node_id; node = Int(node), priority = TaskPriority.high, counted = false, forced_node = true) 
                    for node in 0:ctx[].num_procs - 1 if node != node_id]
  
    wait(tasks)
    
    @info "MPI node $node_id shut down successfully"
    
    nothing
end

"""
    _set_scheduling_policy(policy::Symbol, weights::Union{Vector{Int}, Nothing})

    Sets the task scheduling policy used by the Torcalia runtime environment.

The `policy` argument specifies the scheduling policy and must be one of the following symbols:
- `:ROUND_ROBIN`: Distributes tasks across MPI nodes in a round-robin (cyclic) fashion.
- `:WRR`: Distributes tasks according to the specified weights, with one weight per MPI node.
- `:LOCAL`: Assigns each task to the MPI node that submitted it.
- `:RANDOM`: Assigns each task to a randomly selected MPI node.

The `weights` argument is used only when `policy` is `:WRR`. It must be a vector of integers, with each element specifying the weight of the
corresponding MPI node. For example, with four MPI nodes and weights `[1, 1, 2, 3]`, node 0 and node 1 will receive tasks in a 1:1 ratio, 
node 2 will receive tasks in a 2:1 ratio compared to nodes 0 and 1, and node 3 will receive tasks in a 3:1 ratio compared to nodes 0 and 1. 

For all other policies, `weights` is ignored.
"""
function _set_scheduling_policy(policy::Symbol, weights::Union{Vector{Int}, Nothing})
    if policy == :WRR
        if isnothing(weights)
            @warn "Node weights not provided for Weighted Round-Robin (WRR) -> falling back to Round-Robin"
            policy = :ROUND_ROBIN
        
        elseif length(weights) != ctx[].num_procs
            @warn "Weights size ($(length(weights))) doesn't match the number of nodes ($(ctx[].num_procs)) -> falling back to Round-Robin"
            policy = :ROUND_ROBIN
        end
    end

    spmd(_set_policy, _parse_policy(policy), weights; counted = false)
end

"""
    _get_scheduling_policy()::DistributionPolicy [Helper]

    Returns the current task scheduling policy used by the Torcalia runtime environment.
"""
_get_scheduling_policy()::DistributionPolicy = TORCALIA_DISTRIBUTION_POLICY[]

"""
    _enable_stealing() [Helper]

Enables the work stealing mechanism.
"""
function _enable_stealing()
    # By default, `forced_node` is set to `false` when a task is submitted
    # As a result, a task assigned to one MPI process may be stolen by a worker
    # thread on another process where work stealing has already been enabled
    # In this case, work stealing may remain enabled on the MPI process the task was stolen from
    # To prevent this, set `forced_node` to `true`
    spmd(() -> (TORCALIA_STEALING_ENABLED[] = true), counted = false)
end

"""
    _disable_stealing() [Helper]

Disables the work stealing mechanism.
"""
function _disable_stealing()
    # By default, `forced_node` is set to `false` when a task is submitted
    # As a result, a task assigned to one MPI process may be stolen by a worker
    # thread on another process where work stealing has not yet been disabled
    # In this case, work stealing may remain enabled on the MPI process the task was stolen from
    # To prevent this, set `forced_node` to `true`
    spmd(() -> (TORCALIA_STEALING_ENABLED[] = false), priority = TaskPriority.high, counted = false)
end

"""
    _get_stealing_status() [Helper]

Returns the current status of the work stealing mechanism.

If work stealing is enabled, returns `true`; otherwise, returns `false`.
"""
function _get_stealing_status()::Bool
    TORCALIA_STEALING_ENABLED[]
end

"""
    gettime()::Float64

Returns the current time in seconds, measured from an arbitrary point in the past. It is meant for timing code, as the
difference of two calls, e.g., `t0 = gettime(); ...; elapsed = gettime() - t0`.
"""
function gettime()::Float64
    time_ns() * 1e-9
end

end