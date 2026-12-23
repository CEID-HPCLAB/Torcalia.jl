# Application Programming Interface (API)

Inspired by [PEP 3148](https://peps.python.org/pep-3148/), `Torcalia` provides a high-level interface similar to Python's [concurrent.futures](https://docs.python.org/3/library/concurrent.futures.html) module.

Tasks are submitted through the `submit` function, which asynchronously schedules their execution and returns a *future* representing the pending result of the task function. Execution parameters, including the scheduling policy for the submitted task, can be specified as keyword arguments to `submit`.

Upon task completion, the result is stored in the corresponding *future* object and can be retrieved using the `result` method. Synchronization is achieved through the `wait` function, which blocks the execution of the calling task until a specified set of previously submitted tasks have been completed.

Skeletons are exposed through dedicated functions, while the number of MPI processes can be dynamically adjusted using the `add_worker` and `remove_worker` functions.

!!! note
    The skeletons `map`, `filter`, and `reduce`, as well as `get` for asynchronous skeletons, are not exported, since their names coincide with functions of Julia's `Base` module. Call them with the module prefix, e.g., `Torcalia.map(...)`, or `Torc.map(...)` after `import Torcalia as Torc`.

Additional routines are provided for engine setup, querying the runtime environment, configuring the scheduling policy, and controlling the work-stealing mechanism.

## Runtime Engine Setup

```julia
init(func::Function; MPI_finalize::Bool = true)
```

Initializes the `Torcalia` runtime and launches `func` as the primary application task on the main thread of the MPI process with rank 0 (master process). When `func` completes, the runtime shuts down. If `MPI_finalize` is `true` (the default), the underlying MPI environment is also finalized; otherwise, MPI remains active. This allows the library to be initialized and shut down multiple times within the same application. For further details, see [this example](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/mpi_interoperability.jl).

## Runtime Engine Query and Configuration

```julia
node_id()::Int
```

Returns the rank of the calling MPI process.

```julia
num_nodes()::Int
```

Returns the total number of MPI processes used by the `Torcalia` runtime.

```julia
num_workers()::Int
```

Returns the total number of worker threads used by the `Torcalia` runtime.

```julia
num_local_workers()::Int
```

Returns the number of worker threads per MPI process.

```julia
worker_local_id()::Int
```

Returns the ID of the calling worker thread within its MPI process.

```julia
worker_id()::Int
```

Returns the global ID of the calling worker thread across all MPI processes.

!!! note
    When `Torcalia` is launched with ``N`` MPI processes, each running ``T`` worker threads, calling `worker_id` from the ``k``-th worker thread of the MPI process with rank ``r`` returns ``r`` * ``T`` + ``k``, where ``0 \leq r < N`` and ``1 \leq k \leq T``.

    For example, with ``2`` MPI processes and ``4`` worker threads per process, calling `worker_id` from the third worker thread on `MPI rank 1` returns ``1 * 4 + 3 = 7``.

!!! tip
    For usage examples of the runtime query routines provided by `Torcalia`, see [this example](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/worker-management/query.jl).

```julia
enable_stealing()
```

Activates the inter-node work stealing mechanism.

```julia
disable_stealing()
```

Deactivates the inter-node work stealing mechanism.

```julia
is_stealing_enabled()::Bool
```

Returns `true` if the inter-node work stealing mechanism is enabled, and `false` otherwise.

!!! warning
    Work stealing is disabled by default. Call `Torcalia.enable_stealing` to activate the work-stealing mechanism.

!!! tip
    Enabling work stealing is recommended for applications with irregular workloads.

```julia
set_scheduling_policy(policy::Symbol, weights::Union{Vector{Int}, Nothing} = nothing)
```

Sets the task scheduling policy used by the `Torcalia` runtime.

The `policy` argument specifies the scheduling policy and must be one of the following `Symbols`:

- `:ROUND_ROBIN`: Distributes tasks across MPI processes in a round-robin (cyclic) fashion.

- `:WRR`: Distributes tasks according to the specified `weights`, with one weight per MPI process.

- `:LOCAL`: Assigns each task to the MPI process that submitted it.

- `:RANDOM`: Assigns each task to a randomly selected MPI process.

The `weights` argument is used only when `policy` is `:WRR`. It must be a vector of integers, with each element specifying the relative computational capacity of the corresponding MPI node. These weights determine the proportion of tasks assigned to each node.

For example, given four MPI nodes and weights `[1, 1, 2, 3]`, tasks are distributed according to a `1:1:2:3` ratio. Thus, nodes `0` and `1` receive an equal share of tasks, node `2` receives twice as many tasks as either node `0` or node `1`, and node `3` receives three times as many tasks, assuming a sufficiently large number of tasks (see [Task Scheduling Policies](examples.md#Task-Scheduling-Policies)).

For all other policies, `weights` is ignored.

!!! tip
    Standard *round-robin* scheduling is a special case of `WRR` in which all MPI nodes are assigned an equal weight of `1`.

!!! note
    For a detailed overview of the scheduling policies supported by `Torcalia`, including how to configure them using `Torcalia.set_scheduling_policy`, see [this example](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/scheduling-policies/set_policy.jl).

```julia
get_scheduling_policy()::Torcalia.DistributionPolicy
```

Returns the task scheduling policy used by the `Torcalia` runtime environment.

```julia
set_logger_level(level::LogLevel)
```

Sets the minimum severity level for the `Torcalia` logger. Supported levels are `Debug`, `Info`, `Warn`, and `Error` (default: `Debug`). The level applies only to the messages of `Torcalia`. Messages of the application and of other packages are not affected.

## Low-level Application Setup

```julia
init()
```

Initializes the runtime environment of `Torcalia`. If launching with multiple MPI processes, the last thread of each MPI process is reserved for the manager thread.

```julia
launch(func::Function)
```

Launches the application's main function `func` (i.e., the *top-level* task) on the main thread of the master node (`MPI rank 0`) and starts worker threads to handle the execution of incoming tasks.

```julia
finalize(MPI_finalize::Bool)
```

Finalizes the `Torcalia` runtime environment. If `MPI_finalize` is `true`, it also finalizes the MPI environment.

!!! note
    If the `Torcalia` runtime was launched with DSM support (on the `ArgoDSM` branch), calling `finalize` also shuts down the `ArgoDSM` system and releases its associated resources.

## Environment Variables

- `TORCALIA_DISTRIBUTION_POLICY` (`String`): Specifies the task scheduling policy used by the `Torcalia` runtime. Accepted values are `ROUND_ROBIN` (default), `WRR`, `LOCAL`, and `RANDOM`. Values are case-insensitive. If an invalid value is provided, the runtime falls back to `ROUND_ROBIN`.

- `TORCALIA_STEALING` (`Bool`): Controls whether inter-node work stealing is enabled. Accepted values are case-insensitive. Work stealing is disabled by default. If an invalid value is provided, work stealing remains disabled.

!!! note
    Setting `TORCALIA_STEALING` to `true` enables the work-stealing mechanism.

- `TORCALIA_BLOCKTIME` (`Float64`): Specifies the number of seconds an idle worker thread spins while looking for work before it sleeps until new work arrives or the tasks it waits for complete (default: `0.0001`). Larger values reduce wake-up latency at the cost of CPU time; a value of `0` makes idle workers sleep immediately, which is useful when the number of threads exceeds the number of cores.

- `TORCALIA_STEAL_MAX` (`Int`): Specifies the maximum number of tasks that a single work-stealing request takes from the victim process (default: `8`). The victim hands out half of the stealable tasks it finds, coarsest first, and at least one; the thief executes the first one and queues the rest locally.

- `TORCALIA_WORKER_YIELDTIME` (`Float64`): Specifies the maximum number of seconds a worker thread waits between successive checks while polling for MPI messages, e.g., for a work-stealing response (default: `0.01`).

- `TORCALIA_MANAGER_YIELDTIME` (`Float64`): Specifies the maximum number of seconds the manager thread waits between successive checks for incoming MPI messages (default: `0.01`). The waiting time starts at one microsecond and doubles while no message arrives, up to this value.

## Dynamic Worker Management

```julia
add_worker(; num_procs::Int = 1, weights::Union{Vector{Int}, Nothing} = nothing)
```

Launches additional MPI processes in the `Torcalia` runtime environment.

The `num_procs` parameter specifies the number of new MPI processes to launch.

The `weights` parameter is an optional vector of integers specifying the weight for each new process, which is required if the selected distribution policy is *weighted round-robin* (`WRR`). The length of `weights` must match `num_procs`.

!!! info "Important"
    Each new MPI process is launched with the same number of Julia threads as the MPI processes used to initially launch the `Torcalia` runtime environment.

```julia
remove_worker(; node_id::Int)
```

Removes the specified MPI process from the `Torcalia` runtime environment.

The `node_id` parameter specifies the rank of the MPI process to remove.

!!! warning
    Only MPI processes added after the initial launch of the `Torcalia` runtime environment can be removed.

## Task Management Routines

```julia
submit(func::Function, args...;
       node::Int = -1,
       callback::Union{Function, Nothing} = nothing,
       async_callback::Bool = true, forced_node::Bool = false,
       priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
       distribution_policy::Union{Function, Tuple, Symbol, Nothing} = nothing,
       kwargs...)::Torcalia.Future
```

Creates and submits a task for asynchronous execution of the function `func` with the given positional (`args`) and keyword (`kwargs`) arguments.

Returns a `Future` object that can be used to retrieve the result of the task once it has completed.

- `node`: The rank of the MPI process to which the task should be assigned. If not specified, the task is assigned according to the current scheduling policy, which can be configured via the `TORCALIA_DISTRIBUTION_POLICY` environment variable or by calling `Torcalia.set_scheduling_policy`.

- `callback`: A `Function` invoked on the MPI process that submitted the task when the task completes and its results become available. The callback is called with the task's execution results as input. If `async_callback` is `true`, the callback is scheduled for asynchronous execution; otherwise, it is executed immediately.

- `forced_node`: Determines whether the task is pinned to the target MPI process (default: `false`). If `true`, the task remains assigned to that process and cannot be stolen by workers on other processes. If `false`, the task may be stolen by worker threads on other MPI processes when work stealing is enabled.

- `priority`: Specifies the task's priority level. Supported values are `TaskPriority.low`, `TaskPriority.medium`, and `TaskPriority.high` (default: `TaskPriority.low`).

- `distribution_policy`: If specified, this argument overrides both the `node` parameter and the default task distribution policy for the submitted task. It can be a user-provided `Function`, a `Tuple`, or a `Symbol` specifying the desired distribution policy (e.g., `:ROUND_ROBIN`). When a `Function` is provided, either directly or as part of a tuple, it must return the rank of the MPI process to which the task will be assigned. In the `Tuple` form, the function is invoked with the specified arguments.

```julia
wait(tasks::Union{Vector{Torcalia.Future}, Torcalia.Future, Nothing} = nothing;
     return_completed::Bool = false)::Union{Vector{Torcalia.Future}, Nothing}
```

Blocks the execution of the calling task until the specified task or tasks have completed.

If `tasks` is omitted, waits for all child tasks spawned by the calling task to complete.

If `return_completed` is `true`, returns a `Vector` of `Future` objects corresponding to the completed tasks. When `tasks` is omitted, these are the child tasks of the calling task that completed since its previous `wait()` without `tasks`, except those it has already waited for with `wait(tasks)`.

!!! info "Important"
    Since v0.2.0, `wait()` releases the runtime's references to the tasks it waited for, with or without `tasks`, so that a long-running program does not keep every task it ever submitted in memory. Consequently, `wait(; return_completed = true)` no longer returns all the child tasks that completed since the start of the program, but only those described above. A `Future` returned by `submit` remains valid as long as it is referenced, and its result can be read at any time.

```julia
submit_wait(func::Function, args...; kwargs...)
```

Implements the *submit-wait* pattern by submitting `func` for execution with the provided positional (`args`) and keyword (`kwargs`) arguments, waiting for the submitted task to complete, and returning its result.

```julia
result(task::Torcalia.Future)
```

Returns the output of the task function stored in the descriptor of `task`. If the task has not completed yet, waits for it first, as `wait(task)` does.

```julia
input(task::Torcalia.Future)
```

Returns the positional arguments of the task function stored in the descriptor of `task`.

```julia
kw_input(task::Torcalia.Future)
```

Returns the keyword arguments of the task function stored in the descriptor of `task`.

!!! note
    A `Future` received by a task running on another MPI process (e.g., as an argument) carries the result of the task it refers to, but carries its arguments only when their types cannot contain other `Future` objects. Otherwise, `input` and `kw_input` raise an error on that process; the arguments remain available on the process that submitted the task.

!!! info "Important"
    By default, skeleton invocations in `Torcalia` include an implicit barrier that waits for all spawned tasks to complete. The `map` and `starmap` skeletons also provide asynchronous variants that return an `AsyncResult` object representing the ongoing computation and its eventual result.

```julia
ready(skeleton::AsyncResult)::Bool
```

Returns `true` if all tasks associated with the asynchronous algorithmic skeleton represented by `skeleton` have completed, and `false` otherwise.

```julia
wait(skeleton::AsyncResult)
```

Waits until all tasks associated with the asynchronous algorithmic skeleton represented by `skeleton` have completed.

```julia
get(skeleton::AsyncResult)
```

Waits for all tasks associated with the asynchronous algorithmic skeleton represented by `skeleton` to complete and returns the resulting `Vector`.

## SPMD Programming Model with MPI

```julia
spmd(func::Function, args...; return_completed::Bool = true, kwargs...)
```

Dynamically switches the execution model of the `Torcalia` runtime environment from AMT to SPMD mode, allowing MPI code to be executed directly within the calling function.

Executes `func` on all MPI processes in the `Torcalia` runtime environment, passing the specified positional (`args`) and keyword (`kwargs`) arguments to each invocation.

If `return_completed` is `true`, returns the `Future` objects corresponding to the completed tasks.

## MPI Shared-Memory Windows

```julia
shw_alloc(dim::Tuple{Vararg{Int}}, T::Type)
```

Allocates an `MPI shared-memory window` of the specified dimensions (`dim`) and element type (`T`) and returns the allocated array.

!!! tip
    The returned array can be passed as an argument to subsequently submitted tasks, allowing tasks executing on MPI processes within the same shared memory island to access the data directly, without explicitly copying the array contents between processes.

## Algorithmic Skeletons

```julia
map(func::Function, iterables...;
    chunksize::Union{Int, Nothing} = nothing,
    node::Int = -1, forced_node::Bool = false,
    priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
    args::Tuple = (), kwargs...)
```

Parallel version of Julia's built-in [`Base.map`](https://docs.julialang.org/en/v1/base/collections/#Base.map) function, applying `func` to each element of the input iterable or to the corresponding elements of multiple input iterables.

The `args` and `kwargs` parameters specify additional positional and keyword arguments, respectively, passed to `func` on each invocation.

Returns a `Vector` containing the results of applying `func` to the input iterables.

!!! note
    When multiple iterables are provided, `func` is applied to corresponding elements from each iterable, following the behavior of `Base.map`. For example, `map(f, [1, 2], [3, 4])` returns `[f(1, 3), f(2, 4)]`.

- `chunksize`: Specifies the number of elements processed by each task. If `chunksize` is not specified, the AMT runtime automatically determines the chunk size based on the number of available workers.

- `node`: Specifies the MPI rank to which the spawned tasks are assigned. If `node` is `-1` (the default), task placement is determined by the runtime's scheduling policy. Otherwise, all tasks are assigned to worker threads on the specified MPI process.

- `forced_node`: Determines whether tasks are pinned to the specified MPI process. If `true`, tasks remain assigned to that process and cannot be stolen by worker threads on other MPI processes. If `false` (the default), tasks may be stolen by workers on other MPI processes when work stealing is enabled.

- `priority`: Specifies the priority level of the tasks. Supported values are `TaskPriority.low` (the default), `TaskPriority.medium`, and `TaskPriority.high`.

!!! note
    For brevity, arguments that are documented in the `map` skeleton section and have the same functionality across the remaining algorithmic skeletons are not described again.

```julia
starmap(func::Function, iterable;
        chunksize::Union{Int, Nothing} = nothing,
        node::Int = -1, forced_node::Bool = false,
        priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
        args::Tuple = (), kwargs...)
```

Parallel version of Python's [`itertools.starmap`](https://docs.python.org/3/library/itertools.html#itertools.starmap), applying `func` to each element of the provided `iterable`, unpacking the elements of the iterable as separate arguments to `func`.

Returns a `Vector` containing the results of applying `func` to the elements of `iterable`.

!!! note
    Unlike `map`, which passes each element of the iterable to `func` as a single argument, `starmap` unpacks each element and passes its components as separate arguments. For example,

    `map(f, [(1, 2), (3, 4)])` returns `[f((1, 2)), f((3, 4))]`, whereas `starmap(f, [(1, 2), (3, 4)])` returns `[f(1, 2), f(3, 4)]`.

```julia
map_async(func::Function, iterables...;
          chunksize::Union{Int, Nothing} = nothing,
          node::Int = -1, forced_node::Bool = false,
          priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
          callback = nothing, args::Tuple = (), kwargs...)
```

Asynchronous version of `map`, applying `func` to each element of the input iterable or to the corresponding elements of multiple input iterables in parallel.

Returns an `AsyncResult` object that can be used to check the completion status of the tasks and retrieve their results.

The optional `callback` parameter specifies a function that is invoked once all tasks have completed. The callback receives the collected results as its argument.

!!! info "Important"
    Unlike `map`, which blocks until all spawned tasks have completed, `map_async` returns immediately with an `AsyncResult` object, allowing the calling thread to continue execution while the tasks run in the background.

```julia
starmap_async(func::Function, iterable;
              chunksize::Union{Int, Nothing} = nothing,
              node::Int = -1, forced_node::Bool = false,
              priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
              callback = nothing, args::Tuple = (), kwargs...)
```

Asynchronous version of `starmap`, applying `func` to each element of the provided `iterable` in parallel, unpacking the elements of the iterable as separate arguments to `func`.

Returns an `AsyncResult` object that can be used to check the completion status of the tasks and retrieve their results.

The optional `callback` parameter specifies a function that is invoked once all tasks have completed. The callback receives the collected results as its argument.

!!! info "Important"
    Unlike `starmap`, which blocks until all spawned tasks have completed, `starmap_async` returns immediately with an `AsyncResult` object, allowing the calling thread to continue execution while the tasks run in the background.

```julia
reduce(func::Function, data::AbstractArray;
       chunksize::Union{Int, Nothing} = nothing,
       direction::Symbol = :column, mode::String = "1d",
       node::Int = -1, forced_node::Bool = false,
       priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
       args::Tuple = (), kwargs...)
```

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

```julia
mapReduce(map_func::Function, reduce_func::Function, iterables...;
          chunksize::Union{Int, Nothing} = nothing,
          direction::Symbol = :column,
          mode::String = "1d", node::Int = -1,
          forced_node::Bool = false,
          priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
          args::Tuple = (), kwargs...)
```

Parallel version of Julia's built-in [`Base.mapreduce`](https://docs.julialang.org/en/v1/base/collections/#Base.mapreduce-Tuple{Any,%20Any,%20Any}) function. Combines the parallel `map` and `reduce` operations into a single algorithmic skeleton. It applies `map_func` to the elements of the input iterable or to the corresponding elements of multiple input iterables, then reduces the resulting values using `reduce_func`.

Returns the result of the reduction performed by `reduce_func` on the output elements of `map_func`.

!!! note
    For example, `mapReduce(f, g, [1, 2, 3])` computes `g(f(1), f(2), f(3))`.

```julia
filter(func::Function, iterables...;
       chunksize::Union{Int, Nothing} = nothing,
       node::Int = -1, forced_node::Bool = false,
       priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
       args::Tuple = (), kwargs...)
```

Parallel version of Julia's built-in [`Base.filter`](https://docs.julialang.org/en/v1/base/collections/#Base.filter) function, applying `func` to each element of the provided `iterables` and returning a `Vector` containing the elements of the input iterables for which `func` returns `true`.

!!! note
    For example, `filter(iseven, 1:8)` returns `[2, 4, 6, 8]`.

```julia
mapPairs(func::Function, xs::AbstractVector, ys::AbstractVector;
         chunksize::Union{Int, Nothing} = nothing,
         node::Int = -1, forced_node::Bool = false,
         priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
         args::Tuple = (), kwargs...)
```

Applies `func` in parallel to every pair of elements from `xs` and `ys`, covering their Cartesian product.

Returns a `Matrix` of size `length(xs) × length(ys)`, where the entry at position `(i, j)` contains the result of applying `func` to `xs[i]` and `ys[j]`.

!!! note
    For example, `mapPairs(+, [1, 2], [10, 20])` returns `[11 21; 12 22]`.

```julia
mapPairsReduce(map_func::Function, reduce_func::Function,
               xs::AbstractVector, ys::AbstractVector;
               chunksize::Union{Int, Nothing} = nothing,
               direction::Symbol = :column, mode::String = "1d",
               node::Int = -1, forced_node::Bool = false,
               priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
               args::Tuple = (), kwargs...)
```

Combines the parallel `mapPairs` and `reduce` operations into a single algorithmic skeleton. It applies `map_func` to every pair of elements in the Cartesian product of `xs` and `ys`, then reduces the resulting values using `reduce_func`.

Returns the result of the reduction performed by `reduce_func`.

!!! note
    For example, `mapPairsReduce(f, g, [1, 2], [3, 4])` computes `g(f(1, 3), f(1, 4), f(2, 3), f(2, 4))`.

```julia
scan(func::Function, data::AbstractVector;
     chunksize::Union{Int, Nothing} = nothing,
     mode::String = "inclusive", identity::Union{Any, Nothing} = nothing,
     node::Int = -1, forced_node::Bool = false,
     priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
     args::Tuple = (), kwargs...)
```

Computes the prefix scan of `data` in parallel using the specified associative binary operation `func`.

The `identity` parameter specifies the identity element used for an exclusive scan. If `identity` is not specified, it defaults to `0`.

The `mode` parameter determines the type of scan:

- `"inclusive"` (default): Each output element includes the corresponding input element.

- `"exclusive"`: Each output element excludes the corresponding input element. The scan starts with the value specified by `identity`.

Returns a `Vector` containing the prefix scan results, with the same length as `data`.

!!! note
    For example, `scan(+, [1, 2, 3, 4], mode = "inclusive")` returns `[1, 3, 6, 10]`, whereas `scan(+, [1, 2, 3, 4], mode = "exclusive", identity = 0)` returns `[0, 1, 3, 6]`.