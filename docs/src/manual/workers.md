# Dynamic Worker Management

```@docs
Torcalia.add_worker
Torcalia.remove_worker
```

## Example

This example demonstrates dynamic process management in `Torcalia` by adding and removing MPI processes at runtime.

The master process initially submits `16` tasks that compute the squares of the integers from `1` to `16`. It then adds two MPI processes and executes the same set of tasks again. Next, it removes one MPI process and re-executes the tasks to demonstrate the effect of process removal on execution time. In each case, the wall-clock time required to complete the submitted set of tasks is printed.

!!! warning
    The initial processes of the MPI communicator cannot be removed.

!!! info "Important"
    This example assumes that `Torcalia` is launched with 2 MPI processes.

!!! note
    Each task introduces an artificial delay of `2` seconds to illustrate the impact of adding and removing MPI processes on overall execution time.

```julia
import Torcalia as Torc

function work(x::Int)::Int
  sleep(2)

  y = x^2

  println("Work: input = $x, output = $y \
            on worker thread $(Torc.worker_local_id()) of node $(Torc.node_id()).")
  y
end

function main()
  ntasks = 16

  inputs = 1:ntasks

  t0 = Torc.gettime()

  tasks = [Torc.submit(work, x) for x in inputs]

  Torc.wait(tasks)

  elapsed = Torc.gettime()- t0

  @assert all(Torc.result(task) == inputs[i]^2 for (i, task) in enumerate(tasks))

  println("\nTotal elapsed time: $(round(elapsed, digits = 3)) seconds with $(Torc.num_nodes()) MPI processes \
              and $(Torc.num_local_workers()) Julia worker threads per process.")

  num_new_procs = 2

  Torc.add_worker(; num_procs = num_new_procs)

  println("\nAdded $num_new_procs new MPI processes. Total MPI processes: $(Torc.num_nodes()).")

  t0 = Torc.gettime()

  tasks = [Torc.submit(work, x) for x in inputs]

  Torc.wait(tasks)

  elapsed = Torc.gettime()- t0

  @assert all(Torc.result(task) == inputs[i]^2 for (i, task) in enumerate(tasks))

  println("\nTotal elapsed time: $(round(elapsed, digits = 3)) seconds with $(Torc.num_nodes()) MPI processes \
              and $(Torc.num_local_workers()) Julia worker threads per process.")

  remove_node_rank = 3

  Torc.remove_worker(; node_id = remove_node_rank)

  println("\nRemoved MPI process with rank: $remove_node_rank. Total MPI processes: $(Torc.num_nodes()).")

  t0 = Torc.gettime()

  tasks = [Torc.submit(work, x) for x in inputs]

  Torc.wait(tasks)

  elapsed = Torc.gettime()- t0

  @assert all(Torc.result(task) == inputs[i]^2 for (i, task) in enumerate(tasks))

  println("\nTotal elapsed time: $(round(elapsed, digits = 3)) seconds with $(Torc.num_nodes()) MPI processes \
              and $(Torc.num_local_workers()) Julia worker threads per process.")
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `2` MPI processes and `2` worker threads per process:
```console
$ mpiexecjl -np 2 julia --project=<path/to/julia/environment> --threads 3,0 <path/to/script>.jl
Torcalia: main starts
Work: input = 1, output = 1 on worker thread 2 of node 0.
Work: input = 2, output = 4 on worker thread 1 of node 0.
Work: input = 3, output = 9 on worker thread 2 of node 1.
Work: input = 4, output = 16 on worker thread 1 of node 1.
Work: input = 5, output = 25 on worker thread 2 of node 0.
Work: input = 6, output = 36 on worker thread 1 of node 0.
Work: input = 7, output = 49 on worker thread 1 of node 1.
Work: input = 8, output = 64 on worker thread 2 of node 1.
Work: input = 9, output = 81 on worker thread 2 of node 0.
Work: input = 10, output = 100 on worker thread 1 of node 0.
Work: input = 11, output = 121 on worker thread 1 of node 1.
Work: input = 12, output = 144 on worker thread 2 of node 1.
Work: input = 13, output = 169 on worker thread 2 of node 0.
Work: input = 14, output = 196 on worker thread 1 of node 0.
Work: input = 16, output = 256 on worker thread 2 of node 1.
Work: input = 15, output = 225 on worker thread 1 of node 1.

Total elapsed time: 8.491 seconds with 2 MPI processes and 2 Julia worker threads per process.

Added 2 new MPI processes. Total MPI processes: 4.
Work: input = 1, output = 1 on worker thread 2 of node 0.
Work: input = 3, output = 9 on worker thread 1 of node 1.
Work: input = 4, output = 16 on worker thread 2 of node 1.
Work: input = 5, output = 25 on worker thread 2 of node 2.
Work: input = 7, output = 49 on worker thread 2 of node 3.
Work: input = 8, output = 64 on worker thread 1 of node 3.
Work: input = 2, output = 4 on worker thread 1 of node 0.
Work: input = 6, output = 36 on worker thread 1 of node 2.
Work: input = 9, output = 81 on worker thread 2 of node 0.
Work: input = 11, output = 121 on worker thread 1 of node 1.
Work: input = 12, output = 144 on worker thread 2 of node 1.
Work: input = 13, output = 169 on worker thread 2 of node 2.
Work: input = 15, output = 225 on worker thread 2 of node 3.
Work: input = 16, output = 256 on worker thread 1 of node 3.
Work: input = 10, output = 100 on worker thread 1 of node 0.
Work: input = 14, output = 196 on worker thread 1 of node 2.

Total elapsed time: 4.648 seconds with 4 MPI processes and 2 Julia worker threads per process.

Torcalia: [node 3]: created = 0, executed = 4, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
2026-10-28 15:37:14.493 [runtime.logger INFO] MPI node 3 shut down successfully

Removed MPI process with rank: 3. Total MPI processes: 3.
Work: input = 5, output = 25 on worker thread 2 of node 0.
Work: input = 3, output = 9 on worker thread 2 of node 2.
Work: input = 1, output = 1 on worker thread 1 of node 1.
Work: input = 4, output = 16 on worker thread 1 of node 2.
Work: input = 6, output = 36 on worker thread 1 of node 0.
Work: input = 2, output = 4 on worker thread 2 of node 1.
Work: input = 11, output = 121 on worker thread 2 of node 0.
Work: input = 9, output = 81 on worker thread 2 of node 2.
Work: input = 7, output = 49 on worker thread 1 of node 1.
Work: input = 10, output = 100 on worker thread 1 of node 2.
Work: input = 12, output = 144 on worker thread 1 of node 0.
Work: input = 8, output = 64 on worker thread 2 of node 1.
Work: input = 15, output = 225 on worker thread 2 of node 2.
Work: input = 16, output = 256 on worker thread 1 of node 2.
Work: input = 13, output = 169 on worker thread 1 of node 1.
Work: input = 14, output = 196 on worker thread 2 of node 1.

Total elapsed time: 6.057 seconds with 3 MPI processes and 2 Julia worker threads per process.
Torcalia [node 0]: created = 48, executed = 16, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 18, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 2]: created = 0, executed = 10, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 1.770s, average execution time = 1.913s
```
