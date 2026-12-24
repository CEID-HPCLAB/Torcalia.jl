# Nested Parallelism

Each term of the Fibonacci sequence is defined as the sum of the two preceding terms and can thus be computed recursively. This example demonstrates the parallel recursive computation of the ``n``-th term using `Torcalia`.

Multiple levels of parallelism are exposed by recursively submitting two tasks within each task function and waiting for their results, forming a hierarchical dependency graph. To avoid task oversubscription, the depth of recursive task spawning is bounded.

!!! note
    Since this example is intended to show `Torcalia's` support for nested parallelism, identical function calls are recomputed rather than memoized.

```julia
import Torcalia as Torc

function fibonacci(n::Int)::Int
  n < 2 && return n
  n < 30 && return fibonacci(n - 1) + fibonacci(n - 2)

  taskA = Torc.submit(fibonacci, n - 1)
  taskB = Torc.submit(fibonacci, n - 2)

  Torc.wait([taskA, taskB])
  Torc.result(taskA) + Torc.result(taskB)
end

function main()
  N = 42

  t0 = Torc.gettime()

  value = fibonacci(N)

  elapsed = Torc.gettime() - t0

  @assert value == 267_914_296
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `2` MPI processes and `1` worker thread per process:
```console
$ mpiexecjl -np 2 julia --project=<path/to/julia/environment> --threads 2,0 <path/to/script>.jl
Torcalia: main starts
Torcalia [node 0]: created = 610, executed = 609, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 10
Torcalia [node 1]: created = 608, executed = 609, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 10
Torcalia [tasks]: average pending time = 0.455s, average execution time = 0.947s
```

Tasks are created on both MPI processes, since every task that runs on `MPI rank 1` submits its own subtasks there (see [Runtime Statistics](statistics.md)).

## Spawning Levels

Every task has a *spawning level*, i.e., its depth in the tree of tasks: the tasks submitted by the primary application task are at level `1`, the tasks submitted by those tasks are at level `2`, and so on. Each MPI process keeps one task queue per level, and its worker threads serve the outermost levels first, since outer tasks are coarser and generate more work. Tasks of the same level are served in submission order (FIFO), and tasks submitted with a medium or high priority are served before all of them (see [Task Prioritization](scheduling.md#Task-Prioritization)).

!!! note
    The runtime keeps separate queues for the first `10` levels. Tasks at deeper levels share the queue of level `10`, which is why `max_queue_depth` is `10` in the output above, although the recursion is deeper.

## Granularity and Stack Depth

The example above computes the terms below `30` sequentially. This *cutoff* controls the granularity of the tasks: a task must carry enough work to amortize the cost of creating, scheduling, and possibly transferring it (see [Performance Tips](../performance.md)). Without the cutoff, the program would create a task for each of the hundreds of millions of calls.

The cutoff also bounds the stack usage of the worker threads. A task that calls `wait` executes other tasks on its own thread while it waits (see [Threads and Roles](runtime.md#Threads-and-Roles)), and these tasks run on top of its stack. In a deep recursion of fine-grained tasks, the stack of a worker thread can therefore grow with the number of tasks that it executes while waiting.

!!! warning
    If the stack of a worker thread overflows, Julia prints `Warning: detected a stack overflow; program state may be corrupted, so further execution might be unreliable.`, and the application may hang. For example, the recursion above without a cutoff overflows the stack for ``n = 19`` with `1` MPI process and `2` threads, i.e., with about `13,500` tasks. Increase the cutoff, so that each task performs more work and fewer tasks are created.
