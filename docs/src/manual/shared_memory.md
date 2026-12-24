# MPI Shared-Memory Windows

```julia
shw_alloc(dim::Tuple{Vararg{Int}}, T::Type)
```

Allocates an `MPI shared-memory window` of the specified dimensions (`dim`) and element type (`T`) and returns the allocated array.

!!! tip
    The returned array can be passed as an argument to subsequently submitted tasks, allowing tasks executing on MPI processes within the same shared memory island to access the data directly, without explicitly copying the array contents between processes.

## Example

This example demonstrates how *MPI shared-memory windows* can be used on top of `Torcalia`, enabling MPI processes within a shared memory island to directly map memory regions into a global shared address space.

A shared array `A` is allocated using `Torcalia.shw_alloc`, with one element per MPI process, and initialized by the master process. Each process then doubles the value of its corresponding element. Once all tasks have completed, the master process's main thread prints the updated array.

```julia
import Torcalia as Torc

function work(idx::Int; A::Vector{Int})
  old_value = A[idx]

  A[idx] = 2 * A[idx]

  new_value = A[idx]

  println("[MPI Rank: $(Torc.node_id())] Worker thread \
           $(Torc.worker_local_id()) of node $(Torc.node_id()) updated A[$idx] from \
           $old_value to $new_value.")
end

function main()
  N = Torc.num_nodes()

  A = Torc.shw_alloc((N,), Int)

  println("[MPI Rank: $(Torc.node_id())] Allocated MPI shared-memory array A ($N integer elements).")

  if Torc.node_id() == 0
      for i in 1:N
          A[i] = 100 * (i - 1)
      end
  end

  println("[MPI Rank: $(Torc.node_id())] Initial values of A: $A.")

  tasks = [Torc.submit(work, i; A = A, node = i-1) for i in 1:Int(N)]

  Torc.wait(tasks)

  println("[MPI Rank: $(Torc.node_id())] Final values of A after all tasks completed: $A.")

  @assert A == [(100 * (i - 1)) * 2 for i in 1:Int(N)]
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `4` MPI processes and `1` worker thread per process:
```console
$ mpiexecjl -np 4 julia --project=<path/to/julia/environment> --threads 2,0 <path/to/script>.jl
Torcalia: main starts
[MPI Rank: 0] Allocated MPI shared-memory array A (4 integer elements).
[MPI Rank: 0] Initial values of A: [0, 100, 200, 300].
[MPI Rank: 3] Worker thread 1 of node 3 updated A[4] from 300 to 600.
[MPI Rank: 2] Worker thread 1 of node 2 updated A[3] from 200 to 400.
[MPI Rank: 0] Worker thread 1 of node 0 updated A[1] from 0 to 0.
[MPI Rank: 1] Worker thread 1 of node 1 updated A[2] from 100 to 200.
[MPI Rank: 0] Final values of A after all tasks completed: [0, 200, 400, 600].
Torcalia [node 0]: created = 4, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 3]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 2]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 1]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.191s, average execution time = 0.099s
```

!!! note
    For a practical demonstration of *MPI shared-memory windows* in `Torcalia`, see the [radio-source detection and flux measurement example](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/flux_measurement/pipeline.jl). The application combines *MPI shared-memory windows* with *multi-level parallelism* to process **FITS** images extracted from a `tar` archive. It detects radio sources using kappa-sigma clipping and connected-component labeling, and calculates their integrated fluxes and intensity-weighted centers of mass.
