# SPMD and MPI Interoperability

```julia
spmd(func::Function, args...; return_completed::Bool = true, kwargs...)
```

Dynamically switches the execution model of the `Torcalia` runtime environment from AMT to SPMD mode, allowing MPI code to be executed directly within the calling function.

Executes `func` on all MPI processes in the `Torcalia` runtime environment, passing the specified positional (`args`) and keyword (`kwargs`) arguments to each invocation.

If `return_completed` is `true`, returns the `Future` objects corresponding to the completed tasks.

## Examples

### SPMD Execution Model

In addition to task-based execution, `Torcalia` supports `MPI's SPMD` programming model, allowing both paradigms to coexist within the same application.

This example demonstrates how the `Torcalia.spmd` function enables switching from task-based execution to SPMD execution within `Torcalia`. Each MPI process executes the same `work` function, operating on data determined by its MPI rank. Within `work`, `Torcalia.mapReduce` is used to process the data in parallel, illustrating how SPMD execution and task-based parallelism can be combined within a single application.

```julia
import Torcalia as Torc

function double(x::Int)::Int
  x * 2
end

function work(; multiplier::Int)::Tuple{Int, Int}
  node_id = Torc.node_id()
  num_nodes = Torc.num_nodes()

  A = fill(node_id, multiplier * num_nodes)

  result = Torc.mapReduce(double, +, A)

  result, node_id
end

function main()
  tasks = Torc.spmd(work; multiplier = 100)

  for (i, task) in enumerate(tasks)
      result = Torc.result(task)

      @assert result[1] == 2 * result[2] * 100 * Torc.num_nodes()
      println("MPI Process $(result[2]): sum(A) = $(result[1]).")
  end
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `4` MPI processes and `2` worker threads per process:
```console
$ mpiexecjl -np 4 julia --project=<path/to/julia/environment> --threads 3,0 <path/to/script>.jl
Torcalia: main starts
MPI Process 3: sum(A) = 2400.
MPI Process 2: sum(A) = 1600.
MPI Process 1: sum(A) = 800.
MPI Process 0: sum(A) = 0.
Torcalia [node 0]: created = 20, executed = 17, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 2
Torcalia [node 1]: created = 16, executed = 17, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 2
Torcalia [node 3]: created = 16, executed = 17, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 2
Torcalia [node 2]: created = 16, executed = 17, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 2
Torcalia [tasks]: average pending time = 0.114s, average execution time = 0.136s
```

#### MPI Collective Operations

This example demonstrates how MPI collective operations can be used within `Torcalia` when the runtime switches to SPMD execution.

The master process (`MPI rank 0`) initializes an array `A`, which is broadcast to all MPI processes using `MPI.Bcast!`. Each process then scales its local copy by its MPI rank, and `MPI.Allreduce` computes the element-wise sum of the resulting arrays across all processes.

```julia
import Torcalia as Torc

using MPI

const N = 8
const A = zeros(Int, N)

function bcast_task()
  MPI.Bcast!(A, MPI.COMM_WORLD)
end

function local_computation()
  node_id = Torc.node_id()

  A .*= node_id

  println("Node $node_id (after local computation): A = $A.")
end

function reduce_task()
  node_id = Torc.node_id()

  result = MPI.Allreduce(A, +, MPI.COMM_WORLD)

  println("Node $node_id (after reduction): sum(A) = $result.")
end

function main()
  for i in 1:N
      A[i] = 100 * (i - 1)
  end

  Torc.spmd(bcast_task)
  Torc.spmd(local_computation)
  Torc.spmd(reduce_task)
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `4` MPI processes and `1` worker thread per process:
```console
$ mpiexecjl -np 4 julia --project=<path/to/julia/environment> --threads 2,0 <path/to/script>.jl
Torcalia: main starts
Node 0 (after local computation): A = [0, 0, 0, 0, 0, 0, 0, 0].
Node 1 (after local computation): A = [0, 100, 200, 300, 400, 500, 600, 700].
Node 2 (after local computation): A = [0, 200, 400, 600, 800, 1000, 1200, 1400].
Node 3 (after local computation): A = [0, 300, 600, 900, 1200, 1500, 1800, 2100].
Node 0 (after reduction): sum(A) = [0, 600, 1200, 1800, 2400, 3000, 3600, 4200].
Node 2 (after reduction): sum(A) = [0, 600, 1200, 1800, 2400, 3000, 3600, 4200].
Node 3 (after reduction): sum(A) = [0, 600, 1200, 1800, 2400, 3000, 3600, 4200].
Node 1 (after reduction): sum(A) = [0, 600, 1200, 1800, 2400, 3000, 3600, 4200].
Torcalia [node 0]: created = 12, executed = 3, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 3]: created = 0, executed = 3, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 1]: created = 0, executed = 3, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 2]: created = 0, executed = 3, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.101s, average execution time = 0.027s
```

### MPI Interoperability

Although `Torcalia` is a high-level, AMT runtime system, it supports seamless interoperability with MPI, allowing developers to combine task-based parallelism with direct MPI operations.

This example demonstrates how MPI operations, including collective communication such as `MPI.gather` and `MPI.Allreduce`, can be performed in a `Torcalia` application, both before runtime initialization and from within `Torcalia` tasks.

!!! note
    The example also illustrates how multiple `Torcalia` runtime sessions can be initialized while keeping the MPI environment active by setting `MPI_finalize` to `false`.

```julia
import Torcalia as Torc

using MPI

rank = MPI.Comm_rank(MPI.COMM_WORLD)
size = MPI.Comm_size(MPI.COMM_WORLD)

function mpi_gather_outside()
  local_val = [rank + 1]
  all_vals = MPI.gather(local_val, MPI.COMM_WORLD)

  if rank == 0
      @assert vcat(all_vals...) == collect(1:size)
      println("Outside Torcalia (gather): $(vcat(all_vals...)).\n")
  end
end

function mpi_gather_inside()
  local_val = [rank + 1]
  all_vals = MPI.gather(local_val, MPI.COMM_WORLD)

  if rank == 0
      @assert vcat(all_vals...) == collect(1:size)
      println("Inside Torcalia (gather): $(vcat(all_vals...)).")
  end
end

function torcalia_gather()
  Torc.spmd(mpi_gather_inside)
end

function mpi_allreduce_outside()
  local_val = rank + 1
  total_sum = MPI.Allreduce(local_val, +, MPI.COMM_WORLD)

  if rank == 0
      @assert total_sum == sum(1:size)
      println("\nOutside Torcalia (Allreduce): $total_sum.\n")
  end
end

function mpi_allreduce_inside()
  local_val = rank + 1
  total_sum = MPI.Allreduce(local_val, +, MPI.COMM_WORLD)

  if rank == 0
      @assert total_sum == sum(1:size)
      println("Inside Torcalia (Allreduce): $total_sum.")
  end
end

function torcalia_allreduce()
  Torc.spmd(mpi_allreduce_inside)
end

mpi_gather_outside()

Torc.init(torcalia_gather; MPI_finalize = false)

mpi_allreduce_outside()

Torc.init(torcalia_allreduce)
```

Example output when launching the `Torcalia` runtime with `4` MPI processes and `1` worker thread per process:
```console
$ mpiexecjl -np 4 julia --project=<path/to/julia/environment> --threads 2,0 <path/to/script>.jl
Outside Torcalia (gather): [1, 2, 3, 4].

Torcalia: main starts
Inside Torcalia (gather): [1, 2, 3, 4].
Torcalia [node 0]: created = 4, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 2]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 3]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 1]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.157s, average execution time = 0.037s

Outside Torcalia (Allreduce): 10.

Torcalia: main starts
Inside Torcalia (Allreduce): 10.
Torcalia [node 2]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 3]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 1]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 0]: created = 4, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [tasks]: average pending time = 0.069s, average execution time = 0.021s
```
