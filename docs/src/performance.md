# Performance Tips

## Task Granularity

Every task has a fixed cost: the runtime creates a task descriptor, places the task in a queue, and records its completion. For a task executed on another MPI process, the task and its result are also serialized and transferred via MPI. A task should therefore perform enough work to amortize this cost.

The cost on a specific system can be measured by submitting tasks that perform no work:

```julia
import Torcalia as Torc

noop(x) = x

function cost_per_task(n::Int; node::Int)::Float64
  t0 = Torc.gettime()

  tasks = [Torc.submit(noop, i; node = node, forced_node = true) for i in 1:n]
  Torc.wait(tasks)

  (Torc.gettime() - t0) / n
end

function main()
  cost_per_task(1_000; node = 0) # The first call includes compilation

  println("Local task:  ", round(1e6 * cost_per_task(20_000; node = 0), digits = 2), " µs")

  if Torc.num_nodes() > 1
    cost_per_task(1_000; node = 1)

    println("Remote task: ", round(1e6 * cost_per_task(20_000; node = 1), digits = 2), " µs")
  end
end

Torc.init(main)
```

On a virtual machine with two cores (Julia `1.12`, MPICH `5.0`), this program reports about `2`–`4` µs per local task and `20`–`45` µs per remote task, with two MPI processes on the same machine. Between machines, the cost of a remote task also depends on the network. As a rule of thumb, a task should run for at least a few hundred microseconds, and considerably longer if it may run on another MPI process.

To increase the granularity of the tasks:

- In recursive algorithms, solve small subproblems sequentially, as the cutoff in [Nested Parallelism](manual/nested.md) does.

- In loops, submit a task per block of iterations rather than per iteration, or use an [algorithmic skeleton](manual/skeletons.md), which groups the elements of its input into chunks (see below).

## Chunk Size of the Algorithmic Skeletons

If `chunksize` is not specified, the skeletons split their input into one chunk per worker thread, i.e., `cld(length(input), num_workers())` elements per task. This minimizes the number of tasks and is the best choice when all elements require the same amount of work.

If the cost of the elements varies, a worker thread that receives expensive elements finishes last while the others are idle. A smaller `chunksize`, e.g., a few chunks per worker thread, lets the worker threads that finish early take the remaining chunks, at the cost of more tasks:

```julia
results = Torc.map(simulate, inputs; chunksize = cld(length(inputs), 4 * Torc.num_workers()))
```

## Data Transfer

The arguments of a task that runs on another MPI process are copied to that process, and its result is copied back (see [Writing Task Functions](manual/tasks.md#Writing-Task-Functions)). Large arguments can therefore cost more than the computation itself:

- Pass only the data that a task needs, e.g., a range of indices or a view of the part of an array it processes, rather than the whole array.

- Keep tasks that operate on large data on the MPI process that holds it, by submitting them with `node` and `forced_node = true`, or with the `:LOCAL` scheduling policy (see [Task Scheduling](manual/scheduling.md)).

- Share large arrays among the MPI processes of a node through [MPI Shared-Memory Windows](manual/shared_memory.md) instead of copying them.

## Load Balancing

- **Irregular workloads.** Work stealing is disabled by default. For workloads whose tasks differ in cost, enable it with `TORCALIA_STEALING=true` or `Torcalia.enable_stealing()`, so that idle MPI processes take tasks from busy ones. `TORCALIA_STEAL_MAX` limits the number of tasks taken by a single request (see [Configuration](manual/configuration.md)).

- **Heterogeneous nodes.** If the MPI processes run on nodes of different speed, the weighted round-robin policy (`:WRR`) assigns tasks in proportion to user-defined weights (see [Task Scheduling](manual/scheduling.md)).

- **Critical tasks.** Tasks on the critical path of an application, e.g., tasks that many other tasks depend on, can be submitted with a higher priority, so that they are executed before low-priority tasks (see [Task Prioritization](manual/scheduling.md#Task-Prioritization)).

## Threads and MPI Processes

- Tasks within an MPI process share memory, so their arguments and results are not copied. Prefer few MPI processes with many threads, e.g., one MPI process per node or per NUMA domain, to many MPI processes with few threads.

- With multiple MPI processes, one thread per process is the manager thread, which does not execute tasks (see [Threads and Roles](manual/runtime.md#Threads-and-Roles)). The manager thread mostly waits for messages, with a back-off controlled by `TORCALIA_MANAGER_YIELDTIME`, so launching each process with one thread more than the cores it uses (e.g., `--threads=9,0` on `8` cores) keeps all cores busy with worker threads. Whether this pays off depends on the system, and it is worth measuring.

- `TORCALIA_BLOCKTIME` trades latency for CPU usage: idle worker threads spin for this long before they sleep. Longer spin times reduce the delay until an idle worker thread starts a new task, while shorter ones release the cores sooner.

## Measuring Performance

- Use `Torcalia.gettime` around the part of the application to measure, as in the examples of this documentation, and exclude the first execution of each task function, which includes compilation.

- The [Runtime Statistics](manual/statistics.md) printed at shutdown show how tasks were distributed across the MPI processes, how many were stolen, and how long they waited in queues.
