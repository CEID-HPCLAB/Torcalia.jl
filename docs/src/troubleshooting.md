# Troubleshooting

This page lists common problems, with the messages that `Torcalia` prints for them, and their solutions.

## Startup

### Interactive threads

```console
[runtime.logger ERROR] Torcalia does not support interactive threads: launch Julia with `--threads=N,0`
ERROR: Torcalia cannot start with this thread configuration (see the error above)
```

Since Julia `1.12`, the `--threads=N` option also starts one interactive thread, and `Torcalia` assigns its roles by thread ID, assuming that all threads belong to the default threadpool. Launch Julia with `--threads=N,0`, which starts no interactive thread.

### Too few threads per MPI process

```console
[runtime.logger ERROR] Torcalia requires at least 2 threads (1 manager, 1 worker) per MPI process when running with multiple MPI processes
ERROR: Torcalia cannot start with this thread configuration (see the error above)
```

With multiple MPI processes, one thread of each process is its manager thread (see [Threads and Roles](manual/runtime.md#Threads-and-Roles)). Launch each process with at least two threads, e.g., `--threads=2,0`.

### Every MPI process runs the main function

If `Torcalia: main starts` and the output of the primary application task appear once per MPI process, every process runs as an independent `MPI rank 0`. This happens when the `mpiexec` launcher does not belong to the MPI library that [MPI.jl](https://github.com/JuliaParallel/MPI.jl) uses, so the processes do not join the same MPI job. Launch the application with the `mpiexecjl` wrapper, which selects the matching launcher (see [Installation](getting_started/installation.md#Dependencies)).

### Undefined MPI symbols

An error such as `undefined symbol: MPIR_fortran_false` while loading `MPI.jl` means that two different MPI libraries are mixed in the same process, typically because `LD_LIBRARY_PATH` points to a system MPI installation while `MPI.jl` uses `MPICH_jll`. Unset `LD_LIBRARY_PATH` for the Julia process (e.g., `env -u LD_LIBRARY_PATH mpiexecjl ...`), or configure `MPI.jl` to use the system MPI library with [MPIPreferences.jl](https://juliaparallel.org/MPI.jl/stable/configuration/).

### MPI without thread support

```console
[runtime.logger WARNING] Warning: MPI.Query_thread returns MPI.ThreadLevel(2) < MPI.ThreadLevel(3)
```

`Torcalia` calls MPI from several threads of each process, which requires an MPI library that supports `MPI.THREAD_MULTIPLE` (`MPI.ThreadLevel(3)`). The warning shows the thread support level that the library provides instead. The `MPICH_jll` library that `MPI.jl` uses by default supports it. If `MPI.jl` is configured to use a system MPI library, use a build of it with full thread support.

## Using the API

### The runtime has not been launched

```console
ERROR: Torcalia: the runtime has not been launched; call `submit`, `wait`, and the skeletons inside the function passed to `Torcalia.init`
```

`submit`, `wait`, and the algorithmic skeletons can only be called while the runtime runs, i.e., from the function passed to `Torcalia.init` and from the tasks that it submits. Move these calls into that function.

### Changes to arguments or global variables are lost

A task that runs on another MPI process operates on copies of its arguments and on the global variables of that process. Return the values that a task computes, and read them with `result` (see [Writing Task Functions](manual/tasks.md#Writing-Task-Functions)).

## Failures and Hangs

### A task failed

```console
[runtime.logger ERROR] Torcalia: a task (function `fails`) failed on MPI process 0; aborting all MPI processes
```

An exception in a task, or in the primary application task, aborts all MPI processes. The message names the function of the failed task and the MPI process on which it ran, and it is followed by the exception and its stack trace (see [Errors](manual/tasks.md#Errors)).

### Stack overflow

```console
Warning: detected a stack overflow; program state may be corrupted, so further execution might be unreliable.
```

A task that waits executes other tasks on its own stack, so a deep recursion of many fine-grained tasks can overflow the stack of a worker thread, after which the application may hang. Increase the granularity of the tasks, e.g., with a cutoff below which subproblems are solved sequentially (see [Granularity and Stack Depth](manual/nested.md#Granularity-and-Stack-Depth)).

### The application hangs

- A task that *busy-waits* for another task, e.g., by spinning until a flag is set, can occupy the worker thread that would execute the awaited task. Use `wait` instead (see [Concurrency](manual/tasks.md#Concurrency)).

- A stack overflow can leave the application hanging (see above).

## Warnings

| Message | Meaning |
|:--------|:--------|
| `Invalid task distribution policy: ... -> falling back to Round-Robin` | `TORCALIA_DISTRIBUTION_POLICY` or `set_scheduling_policy` names an unknown policy. |
| `Weighted Round-Robin (WRR) requires weights to be set beforehand -> falling back to Round-Robin` | `TORCALIA_DISTRIBUTION_POLICY` selects `WRR`, but no weights were set with `set_scheduling_policy(:WRR, weights)`. |
| `Node weights not provided for Weighted Round-Robin (WRR) -> falling back to Round-Robin` | `set_scheduling_policy(:WRR)` was called without weights. |
| `Weights size (...) doesn't match the number of nodes (...) -> falling back to Round-Robin` | The `weights` passed to `set_scheduling_policy(:WRR, weights)` do not have one entry per MPI process. |
| `submit: task assignment failed - ... -> task will be reassigned` | A user-defined distribution policy threw an exception, is not a function, or returned an invalid rank. The task is assigned according to the current scheduling policy instead. |
| `Reduction chunksize cannot be 1. Setting to 2.` | A reduction skeleton was called with `chunksize = 1`. Each reduction task combines at least two elements. |
| `Duplicate task detected: ... — will be ignored` | The same `Future` appears more than once in the vector passed to `wait`. |

## Logging

`Torcalia` logs its own messages at the `Debug` level by default. To show only warnings and errors, call `Torcalia.set_logger_level(Logging.Warn)` at the beginning of the primary application task (see [Logging](manual/configuration.md#Logging)). The messages of the application and of other packages are not affected.
