# Getting Started

## Installation

!!! info "Important"
    `Torcalia` has been tested with Julia `version 1.11`, `1.12`, and `1.13`, and with the `1.14` pre-release. Ensure that one of these versions is installed on your system before proceeding.

Clone the repository and navigate to the project directory:
```bash
git clone https://github.com/CEID-HPCLAB/Torcalia.jl.git
cd Torcalia.jl
```

Alternatively, to use `Torcalia` in your own Julia project without cloning the repository, add it directly from GitHub:
```julia
julia> using Pkg
julia> Pkg.add(url = "https://github.com/CEID-HPCLAB/Torcalia.jl", subdir = "Torcalia", rev = "v0.3.0")
```

!!! note
    `Pkg.add` records the source of the package in the `[sources]` section of your project's `Project.toml`, pinned to the given release (`rev`). The examples, the experiments and the `ArgoDSM` integration require a clone of the repository.

### Dependencies

To install the dependencies required by `Torcalia`, launch the `Julia REPL` from the repository root and run the following commands:
```julia
julia> using Pkg
julia> Pkg.activate("./Torcalia")
julia> Pkg.instantiate()
```

!!! warning
    By default, [MPI.jl](https://github.com/JuliaParallel/MPI.jl) uses `MPICH_jll` on non-Windows platforms and `MicrosoftMPI_jll` on Windows. No separate MPI installation is required. To use a different MPI implementation, configure the desired backend using [MPIPreferences.jl](https://juliaparallel.org/MPI.jl/stable/reference/mpipreferences/). For details, see the [MPI.jl configuration guide](https://juliaparallel.org/MPI.jl/stable/configuration/).

To make `Torcalia` available in your Julia environment, activate the environment and add the local package:
```julia
julia> using Pkg
julia> Pkg.activate(".") # Assumes the Julia environment is located at the repository root
julia> Pkg.develop(path = "./Torcalia")
```

!!! tip
    To verify that `Torcalia` package has been added successfully to the active Julia environment, run `using Torcalia` in the `Julia REPL`.

We recommend launching `Torcalia`-based applications with the `mpiexecjl` wrapper. To use it, also install [MPI.jl](https://github.com/JuliaParallel/MPI.jl) in the active environment by running:
```julia
julia> Pkg.add("MPI")
```

!!! info "Important"
    `mpiexecjl` is a project-aware MPI launcher provided by [MPI.jl](https://github.com/JuliaParallel/MPI.jl). Since different Julia projects can be configured to use different MPI implementations, selecting the appropriate `mpiexec` executable can otherwise be cumbersome. The `mpiexecjl` wrapper addresses this by selecting the launcher associated with the specified Julia project through the `--project` option. To use it, run `MPI.install_mpiexecjl` in the `Julia REPL` after loading MPI, and add the installation directory (by default, `~/.julia/bin`) to your `PATH`. For further details, see the [MPI.jl documentation](https://juliaparallel.org/MPI.jl/stable/usage/#Julia-wrapper-for-mpiexec).

## Quick Start

Once installed, `Torcalia` can be loaded in the project environment using the following command:
```julia
using Torcalia
```

To verify the installation and configuration of `Torcalia` and demonstrate how its API supports task submission and synchronization, run the following example:
```julia
using Torcalia

double(x::Int)::Int = 2 * x

square(x::Torcalia.Future)::Int = Torcalia.result(x)^2

function add(x::Torcalia.Future, y::Torcalia.Future, z::Torcalia.Future)::Int
  Torcalia.result(x) + Torcalia.result(y) + Torcalia.result(z)
end

"""
Task dependency DAG:

  taskA ──────┬──────────────┐
              │              │
              ▼              │
            taskB ───────────┤
                             │
  taskC ─────────────────────▼
                           taskD
"""

function main()
  init_value = 5

  taskA = Torcalia.submit(double, init_value) # Computes 2 * 5 = 10

  # taskB depends on taskA and executes after taskA completes
  taskB = Torcalia.submit(square, taskA) # Computes 10² = 100

  taskC = Torcalia.submit(double, init_value - 3) # Computes (5 - 3) * 2 = 4

  # taskD depends on taskA, taskB, and taskC
  taskD = Torcalia.submit(add, taskA, taskB, taskC) # Computes 10 + 100 + 4 = 114

  # Wait for taskD to complete
  Torcalia.wait(taskD)

  @assert Torcalia.result(taskD) == 114
end

Torcalia.init(main)
```

The example can be executed using the following command:
```bash
mpiexecjl -n <num_MPI_processes> julia --project=<path_to_environment> --threads <num_threads_per_process>,0 <path_to_file.jl>
```

!!! tip
    Replace the placeholders with the desired number of MPI processes, the path to the Julia environment, the number of Julia threads per process, and the path to the script. For Julia versions earlier than `1.12`, omit `,0` from the `--threads` argument.

!!! warning
    When launching `Torcalia` with multiple MPI processes, one thread in each process is dedicated to handling task coordination and does not execute tasks (see [Software Architecture](architecture.md)). Therefore, each process must be configured with at least **two** threads whenever `MPI.NUM_PROCS > 1`. You can set the number of threads per process using the `-t/--threads` command-line option or the `JULIA_NUM_THREADS` environment variable.

## Master-Worker Example

Using the [`master_worker.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/master_worker.jl) example, we demonstrate the fundamental *master-worker* paradigm in `Torcalia` with varying numbers of MPI processes and Julia threads per process.

The task function `work` takes an input value `x`, sleeps for one second, computes its square, and returns the result. The main application task, which runs on the main thread of the master process, spawns `ntasks` tasks. By default, these tasks are distributed among the available workers in a *round-robin* fashion (see [Scheduling Policies](examples.md#Task-Scheduling-Policies)). The main task then calls `wait` to block until all spawned tasks have completed. While waiting, the master's main thread actively participates in executing tasks rather than remaining idle. Finally, it prints the results and reports the elapsed execution time.

```julia
using Torcalia

function work(x::Int)::Int
  sleep(1)

  y = x^2

  println("Work: input = $x, output = $y on worker thread $(Torcalia.worker_local_id()) \
          of node $(Torcalia.node_id()).")
  y
end

function main()
  ntasks = 8

  inputs = 1:ntasks

  t0 = Torcalia.gettime()

  tasks = [Torcalia.submit(work, x) for x in inputs]
  Torcalia.wait(tasks)

  elapsed = Torcalia.gettime() - t0

  for (i, task) in enumerate(tasks)
      y = Torcalia.result(task)
      println("Task $i: $(inputs[i])² = $y.")
  end

  println("Total elapsed time: $(round(elapsed, digits = 3)) seconds.")
end

Torcalia.init(main)
```

!!! note
    Calling `Torcalia.init(main)` initializes the tasking library and runs the primary application task (`main`) on the main thread of the master process (`MPI rank 0`).

### An MPI process with a worker thread

This execution mode is similar to sequential execution, except that task functions are submitted for asynchronous (*deferred*) execution. No MPI communication is involved, as tasks are enqueued directly in the local task queue. When `wait` is called, the main task (`main`) suspends, and the worker thread starts executing the child tasks. Once all child tasks have completed, the main task resumes and prints the results.

```console
$ mpiexecjl -np 1 julia --project=<path/to/julia/environment> --threads 1,0 <path/to/script>.jl
Torcalia: main starts
Work: input = 1, output = 1 on worker thread 1 of node 0.
Work: input = 2, output = 4 on worker thread 1 of node 0.
Work: input = 3, output = 9 on worker thread 1 of node 0.
Work: input = 4, output = 16 on worker thread 1 of node 0.
Work: input = 5, output = 25 on worker thread 1 of node 0.
Work: input = 6, output = 36 on worker thread 1 of node 0.
Work: input = 7, output = 49 on worker thread 1 of node 0.
Work: input = 8, output = 64 on worker thread 1 of node 0.
Task 1: 1² = 1.
Task 2: 2² = 4.
Task 3: 3² = 9.
Task 4: 4² = 16.
Task 5: 5² = 25.
Task 6: 6² = 36.
Task 7: 7² = 49.
Task 8: 8² = 64.
Total elapsed time: 8.41 seconds.
Torcalia [node 0]: created = 8, executed = 8, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [tasks]: average pending time = 3.601s, average execution time = 1.003s
```

### An MPI process with two worker threads

The MPI process is launched with two threads. As in the previous configuration, no MPI communication takes place, and submitted tasks are enqueued in the local task queue. When `wait` is called, the main thread also participates in task execution alongside the second thread, allowing both threads to execute tasks concurrently. Given the uniform task granularity, this configuration achieves an approximately 2× speedup over sequential execution.

```console
$ mpiexecjl -np 1 julia --project=<path/to/julia/environment> --threads 2,0 <path/to/script>.jl
Torcalia: main starts
Work: input = 1, output = 1 on worker thread 2 of node 0.
Work: input = 2, output = 4 on worker thread 1 of node 0.
Work: input = 4, output = 16 on worker thread 1 of node 0.
Work: input = 3, output = 9 on worker thread 2 of node 0.
Work: input = 6, output = 36 on worker thread 2 of node 0.
Work: input = 5, output = 25 on worker thread 1 of node 0.
Work: input = 8, output = 64 on worker thread 1 of node 0.
Work: input = 7, output = 49 on worker thread 2 of node 0.
Task 1: 1² = 1.
Task 2: 2² = 4.
Task 3: 3² = 9.
Task 4: 4² = 16.
Task 5: 5² = 25.
Task 6: 6² = 36.
Task 7: 7² = 49.
Task 8: 8² = 64.
Total elapsed time: 4.434 seconds.
Torcalia [node 0]: created = 8, executed = 8, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [tasks]: average pending time = 1.587s, average execution time = 1.007s
```

### Two MPI processes with one worker thread

Two MPI processes are launched, each configured with one worker thread and one manager thread (hence `--threads 2,0`). The primary task runs on the main thread of the master process (`MPI rank 0`) and spawns eight tasks. By default, the tasks are assigned to the worker threads according to a round-robin scheduling policy. Consequently, tasks 1, 3, 5, and 7 are assigned to the worker thread on MPI rank 0, while tasks 2, 4, 6, and 8 are assigned to the worker thread on MPI rank 1.

!!! note
    Compared with the previous configuration, in which two worker threads execute tasks within a single MPI process, this configuration results in a slightly longer elapsed time, despite using the same number of worker threads. This difference arises from the communication overhead associated with running two separate MPI processes. In the previous configuration, both worker threads reside within the same process, eliminating the need for inter-process MPI communication.

```console
$ mpiexecjl -np 2 julia --project=<path/to/julia/environment> --threads 2,0 <path/to/script>.jl
Torcalia: main starts
Work: input = 1, output = 1 on worker thread 1 of node 0.
Work: input = 2, output = 4 on worker thread 1 of node 1.
Work: input = 3, output = 9 on worker thread 1 of node 0.
Work: input = 4, output = 16 on worker thread 1 of node 1.
Work: input = 5, output = 25 on worker thread 1 of node 0.
Work: input = 6, output = 36 on worker thread 1 of node 1.
Work: input = 7, output = 49 on worker thread 1 of node 0.
Work: input = 8, output = 64 on worker thread 1 of node 1.
Task 1: 1² = 1.
Task 2: 2² = 4.
Task 3: 3² = 9.
Task 4: 4² = 16.
Task 5: 5² = 25.
Task 6: 6² = 36.
Task 7: 7² = 49.
Task 8: 8² = 64.
Total elapsed time: 4.503 seconds.
Torcalia [node 0]: created = 8, executed = 4, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 4, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 1.643s, average execution time = 1.003s
```

### Two MPI processes with two worker threads each (MPI+X model)

Two MPI processes are launched, each with two worker threads. Worker threads 1 and 2 belong to `MPI rank 0`, while worker threads 3 and 4 belong to `MPI rank 1`. Under the round-robin scheduling policy, the first four tasks are assigned to the workers on `MPI rank 0`, and the remaining four to the workers on `MPI rank 1`. Given the uniform task granularity, this configuration results in an approximately 4× speedup over sequential execution.

```console
$ mpiexecjl -np 2 julia --project=<path/to/julia/environment> --threads 3,0 <path/to/script>.jl
Torcalia: main starts
Work: input = 1, output = 1 on worker thread 2 of node 0.
Work: input = 2, output = 4 on worker thread 1 of node 0.
Work: input = 4, output = 16 on worker thread 2 of node 1.
Work: input = 3, output = 9 on worker thread 1 of node 1.
Work: input = 5, output = 25 on worker thread 2 of node 0.
Work: input = 6, output = 36 on worker thread 1 of node 0.
Work: input = 7, output = 49 on worker thread 1 of node 1.
Work: input = 8, output = 64 on worker thread 2 of node 1.
Task 1: 1² = 1.
Task 2: 2² = 4.
Task 3: 3² = 9.
Task 4: 4² = 16.
Task 5: 5² = 25.
Task 6: 6² = 36.
Task 7: 7² = 49.
Task 8: 8² = 64.
Total elapsed time: 2.527 seconds.
Torcalia [node 0]: created = 8, executed = 4, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 4, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.621s, average execution time = 1.007s
```