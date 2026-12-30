# Release Notes

This page summarizes the changes of each release of `Torcalia`. The complete list of changes is available on the [releases page](https://github.com/CEID-HPCLAB/Torcalia.jl/releases) of the repository.

## v1.0.2

- A task executed on another MPI process can complete before the child tasks that it did not wait for. Previously, the completion of such a child task failed with a `KeyError` ([#9](https://github.com/CEID-HPCLAB/Torcalia.jl/issues/9)).
- `scan` returns correct results for operations other than addition, e.g., `max` or `*`, and for operations that are not commutative, e.g., string concatenation. Previously, the first chunk was combined with `zero(T)`, and the total of the preceding chunks was applied as the right operand.
- Once an MPI shared-memory window is allocated, the arguments of a task reach it unchanged. Previously, the runtime rebuilt every struct in the arguments of every task: `Future` arguments caused a `StackOverflowError`, ranges and sets failed, and mutable arguments were copied, so that the changes of a task were lost. Shared arrays are now sent as references to their windows wherever they are in a message: in collections, structs, views, closures and the results of tasks.
- `map` over iterables of different lengths and `filter` over tuples behave as `Base.map` and `Base.filter`.
- Waiting for a `Future` that was received from another MPI process before its task completed, e.g., as the result of a task or as a variable captured by a closure, fails with an error that explains how to avoid it. Previously, it never returned, since such a copy is never updated.
- `map` over iterables of different lengths or over empty iterables, and `filter` over tuples behave as `Base.map` and `Base.filter`.

## v1.0.1

- The installation instructions use `Pkg.add("Torcalia")`, since `Torcalia` is registered in the Julia General Registry. The instructions of `v1.0.0` installed `v0.3.0` from GitHub.
- The documentation has badges for its stable and development versions, and the README of the package links to the stable documentation.

## v1.0.0

This release marks `Torcalia` as stable: from now on, changes follow [semantic versioning](https://semver.org/), and breaking changes are made only in major releases. It is the first release registered in the Julia General Registry.

- The tasks that the primary application task submits and does not wait for are now executed before the runtime shuts down. Previously, the tasks still queued on `MPI rank 0` were lost.
- `wait` on a vector of tasks checks their completion in linear time. Previously, the check took quadratic time in the number of tasks, which dominated the cost of waiting for tens of thousands of tasks.
- The average pending time is measured with the clock of the MPI process that submitted each task, so that it is also correct when MPI processes run on different machines.
- An MPI process removed with `remove_worker` prints its statistics in the same format as at shutdown.
- With multiple MPI processes and too few threads per process, `init` reports the problem instead of aborting when `Torcalia` is loaded.
- The package directory has a README of its own, which describes the package and its relation to the repository.
- The documentation is built with [Documenter.jl](https://github.com/JuliaDocs/Documenter.jl), and every public function and type has a docstring.

## v0.3.0

This release prepares `Torcalia` for the Julia General Registry and makes the runtime more robust.

!!! danger "Breaking"
    `map`, `filter`, `reduce`, and `get` are no longer exported, since their names coincide with functions of Julia's `Base` module. Call them with the module prefix, e.g., `Torcalia.map`.

- An exception in a task or in the primary application task aborts all MPI processes with a diagnostic, instead of leaving the application hanging.
- Thread configuration errors are reported by `init`, instead of aborting the Julia session when `Torcalia` is loaded.
- Closures and anonymous functions received from other MPI processes can be executed as tasks.
- Calls to the API before the runtime is launched report a clear error.
- `result` waits for a task that has not completed yet, as `wait` does.
- The logger of `Torcalia` passes the messages of the application and of other packages through unchanged.
- The lock-free queue of [ConcurrentCollections.jl](https://github.com/JuliaConcurrent/ConcurrentCollections.jl) is included in `Torcalia`, which supports Julia `1.11` to `1.14`.

## v0.2.0

This release improves the performance and the memory usage of the runtime.

!!! danger "Breaking"
    `wait()` releases the runtime's references to the tasks it waited for. Consequently, `wait(; return_completed = true)` returns only the child tasks that completed since the previous call of `wait()` without `tasks` (see [Tasks and Futures](manual/tasks.md)).

- Completed tasks are released once their parent has waited for them, so that long-running applications do not keep every task in memory.
- A work-stealing request takes half of the stealable tasks of the victim, coarsest first, up to `TORCALIA_STEAL_MAX`, and victims are selected in a random order.
- Task messages carry only the necessary entries of the task descriptors, and empty queues are polled without allocations or locks.
- If the manager thread of an MPI process fails, all MPI processes are aborted.
- Several race conditions that could leave idle worker threads sleeping while tasks were available were fixed.

## v0.1.3

- A `Future` passed as an argument to a task on another MPI process carries its arguments only when their types cannot contain other `Future` objects, which reduces the size of task messages.
- `Torcalia` can be added to a Julia project directly from GitHub with `Pkg.add`.

## v0.1.2

- Interactive threads are rejected with a clear error message.
- Under the `WRR` policy without weights, the runtime falls back to round-robin scheduling.
- Skeletons wait only for the tasks that they submit, and `wait` returns as soon as the awaited tasks have completed.
- Asynchronous callbacks receive the output of the task as a single argument, and synchronous callbacks of remote tasks are executed by worker threads.
- Distribution policy symbols are parsed case-insensitively.

## v0.1.1

- An MPI-based test suite and GitHub Actions workflows for the tests and the examples were added.
- Race conditions in the tracking of task dependencies and a deadlock between blocking MPI sends and garbage collection were fixed.
- Workers spawned with `add_worker` inherit the Julia options, the project, and the arguments of the application.

## v0.1.0

First public release of `Torcalia`.
