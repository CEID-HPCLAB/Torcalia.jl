# Torcalia.jl

[![CI](https://github.com/CEID-HPCLAB/Torcalia.jl/actions/workflows/CI.yml/badge.svg?branch=main)](https://github.com/CEID-HPCLAB/Torcalia.jl/actions/workflows/CI.yml)
[![codecov](https://codecov.io/gh/CEID-HPCLAB/Torcalia.jl/branch/main/graph/badge.svg)](https://codecov.io/gh/CEID-HPCLAB/Torcalia.jl)
[![Aqua QA](https://raw.githubusercontent.com/JuliaTesting/Aqua.jl/master/badge.svg)](https://github.com/JuliaTesting/Aqua.jl)<br>
[![Docs: stable](https://img.shields.io/badge/docs-stable-blue.svg)](https://ceid-hpclab.github.io/Torcalia.jl/stable/)
[![Docs: dev](https://img.shields.io/badge/docs-dev-D9532B.svg)](https://ceid-hpclab.github.io/Torcalia.jl/dev/)
[![arXiv](https://img.shields.io/badge/arXiv-2611.30776-b31b1b.svg)](https://arxiv.org/abs/2611.30776)
[![License](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

`Torcalia` is an asynchronous many-task (AMT) runtime system for Julia, designed for distributed-memory platforms. It combines MPI processes with Julia threads (MPI+X): an application submits tasks, which are scheduled across the worker threads of all MPI processes, and retrieves their results through futures. `Torcalia` supports task dependencies, nested parallelism, configurable scheduling policies, task priorities, work stealing, parallel algorithmic skeletons (e.g., `map` and `reduce`), the SPMD execution model, and the dynamic addition and removal of MPI processes.

## Relation to the Repository

This directory contains the `Torcalia` package, which is the part of the [Torcalia.jl](https://github.com/CEID-HPCLAB/Torcalia.jl) repository that is registered and distributed. The repository also contains:

- documented examples of every feature (`examples/`);
- the experiments and the scripts that reproduce the results of the accompanying paper (`experiments/`, `scripts/`);
- the [`ArgoDSM`](https://github.com/CEID-HPCLAB/Torcalia.jl/tree/ArgoDSM) branch, which extends `Torcalia` with distributed shared memory based on [ArgoDSM](https://github.com/etascale/argodsm).

## Installation

`Torcalia` supports Julia `1.11` and later, and it is tested with Julia `1.11`, `1.12`, and `1.13`, and with the `1.14` pre-release:

```julia
julia> using Pkg
julia> Pkg.add("Torcalia")
```

MPI is provided by [MPI.jl](https://github.com/JuliaParallel/MPI.jl), which uses `MPICH_jll` on Linux and macOS by default, so no separate MPI installation is required. To launch applications, install the `mpiexecjl` wrapper of `MPI.jl`, which selects the `mpiexec` launcher that matches the MPI library of your Julia project:

```julia
julia> Pkg.add("MPI")
julia> using MPI
julia> MPI.install_mpiexecjl()
```

and add its installation directory (by default, `~/.julia/bin`) to your `PATH`.

## Quick Start

The following program submits eight tasks, waits for them to complete, and prints their results:

```julia
import Torcalia as Torc

function work(x::Int)::Int
  sleep(1)
  x^2
end

function main()
  tasks = [Torc.submit(work, x) for x in 1:8]
  Torc.wait(tasks)

  println("Results: ", Torc.result.(tasks))
end

Torc.init(main)
```

Launch it with two MPI processes and three threads per process, i.e., two worker threads and one manager thread:

```console
$ mpiexecjl -np 2 julia --project=<path/to/julia/environment> --threads 3,0 script.jl
Torcalia: main starts
Results: [1, 4, 9, 16, 25, 36, 49, 64]
Torcalia [node 0]: created = 8, executed = 4, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 4, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.596s, average execution time = 1.006s
```

The last three lines are the runtime statistics, which every `Torcalia` application prints when it shuts down. The `,0` in `--threads 3,0` starts no interactive thread, which `Torcalia` requires.

## Documentation

The [documentation](https://ceid-hpclab.github.io/Torcalia.jl/stable/) covers the installation, a step-by-step introduction, a manual for every feature, performance tips, troubleshooting, and the API reference.

## Citation

If you use `Torcalia` in your research, please cite it as described in the [documentation](https://ceid-hpclab.github.io/Torcalia.jl/stable/citation/).

## License

`Torcalia` is released under the [MIT License](LICENSE).
