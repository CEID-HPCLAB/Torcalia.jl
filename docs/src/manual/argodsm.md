# ArgoDSM

## Installation

!!! warning
    The `main` branch of the `Torcalia.jl` repository does not include [ArgoDSM](https://github.com/etascale/argodsm) integration. To use `Torcalia` with DSM support provided by `ArgoDSM`, clone the [*`ArgoDSM`*](https://github.com/CEID-HPCLAB/Torcalia.jl/tree/ArgoDSM) branch instead (`git clone -b ArgoDSM https://github.com/CEID-HPCLAB/Torcalia.jl.git`) and install the dependencies as described in [Dependencies](../getting_started/installation.md#Dependencies).

Building `ArgoDSM` requires `git`, `CMake`, a C/C++ compiler and the `libnuma` development files. On Debian/Ubuntu, they can be installed with:
```bash
sudo apt-get install git cmake g++ libnuma-dev
```

To enable DSM support in the `Torcalia` runtime environment, after activating the project environment and installing the required dependencies, execute the following commands to build and configure `ArgoDSM`:
```bash
cd ArgoDSM
bash build.sh
```

!!! note
    The compiled libraries are placed in `Torcalia/src/argodsm/lib`.

!!! note
    To disable `ArgoDSM` runtime statistics, set the `ARGO_PRINT_STATISTICS` environment variable to `0` before launching the application.

## API

```julia
argo_init(memory::Int, cache::Int)
```

Initializes the `ArgoDSM` system. The `memory` argument specifies the amount of memory allocated to `ArgoDSM`, while `cache` determines the amount of memory allocated to its cache. Both arguments are specified in bytes.

!!! warning
    The `argo_init` function must be called before initializing the `Torcalia` runtime to enable DSM support in the `Torcalia` environment. If DSM functionality is not required, this initialization step can be omitted.

```julia
pdsm_alloc(size::Int, T::Type)
```

Allocates a distributed shared-memory array of type `T` across the MPI processes using `ArgoDSM` and returns the allocated array.

The `size` argument specifies the number of elements to allocate, not the allocation size in bytes.

```julia
argo_barrier(tag::Int)
```

Wrapper for the `argo_barrier` function provided by `ArgoDSM`.

## Example

The following example illustrates how the DSM abstraction can be used in `Torcalia` through the `ArgoDSM` system.

The primary application task allocates and initializes the shared memory region `A`, which is accessible to tasks running on different MPI nodes. Then, `N` tasks are created, where `N` is the number of MPI nodes used to launch `Torcalia`.

Each task is explicitly scheduled to a different MPI node and executes the `work` function, which writes the MPI rank of its assigned node to the corresponding position in `A`.

```julia
import Torcalia as Torc

function work(A::Vector{Int})
  rank = Torc.node_id()

  A[rank + 1] = rank

  println("[MPI Rank: $rank] Worker thread \
          $(Torc.worker_local_id()) set A[$(rank + 1)] = $rank.")

  Torc.argo_barrier(1)
end

function main()
  N = Torc.num_nodes()
  A = Torc.pdsm_alloc(N, Int)

  for i in 1:N
      A[i] = 0
  end

  println("[MPI Rank: $(Torc.node_id())] Initial values of A: $A.")

  tasks = Vector{Torc.Future}(undef, N)

  for i in 0:N-1
      tasks[i+1] = Torc.submit(work, A; node = i)
  end

  Torc.wait(tasks)

  println("[MPI Rank: $(Torc.node_id())] Final values of A after all tasks completed: $A.")

  @assert A == collect(Int, 0:N-1)
end

# Configure the ArgoDSM memory and cache capacities
Torc.argo_init(1024*1024, 1024*4)
Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `4` MPI processes and `1` worker thread per process:
```console
$ mpiexecjl -np 4 julia --project=<path/to/julia/environment> --threads 2,0 <path/to/script>.jl
Torcalia: main starts
[MPI Rank: 0] Initial values of A: [0, 0, 0, 0].
[MPI Rank: 0] Worker thread 1 set A[1] = 0.
[MPI Rank: 1] Worker thread 1 set A[2] = 1.
[MPI Rank: 2] Worker thread 1 set A[3] = 2.
[MPI Rank: 3] Worker thread 1 set A[4] = 3.
[MPI Rank: 0] Final values of A after all tasks completed: [0, 1, 2, 3].
Torcalia [node 0]: created = 4, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 3]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 2]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.147s, average execution time = 0.061s
```
