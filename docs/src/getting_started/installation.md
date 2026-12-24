# Installation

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

## Dependencies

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

## Running the Examples

The code snippets throughout this documentation showcase key features and mechanisms of the `Torcalia` AMT runtime system, including work stealing, nested parallelism, and algorithmic skeletons. Additional examples, with detailed documentation, are available in the [`examples/`](https://github.com/CEID-HPCLAB/Torcalia.jl/tree/main/examples) directory.

The examples require `Torcalia` along with the packages listed in [`examples/Project.toml`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/Project.toml). You can either add these packages to an existing Julia environment or use the environment provided in `examples/`. For the latter, launch the `Julia REPL` from the repository root and run:
```julia
julia> using Pkg
julia> Pkg.activate("./examples")
julia> Pkg.develop(path = "./Torcalia")
julia> Pkg.instantiate()
```

!!! note
    The `examples/` environment already declares the local `Torcalia` package via the `[sources]` section of its `Project.toml`. On Julia `version 1.11` or later, running `Pkg.activate("./examples")` followed by `Pkg.instantiate()` from the repository root is therefore sufficient. On earlier versions, `[sources]` is ignored, so also run `Pkg.develop(path = "./Torcalia")` after activating the environment.

!!! note
    In the examples of this documentation, `Torcalia` is imported as `Torc`, reflecting its origins in the [TORC](https://ieeexplore.ieee.org/document/6169554) runtime system.

!!! warning
    The `Torcalia` launch commands in the examples of this documentation assume Julia `version 1.12` or later. For earlier versions, adjust the command-line option for specifying the number of threads per MPI process (`-t` / `--threads`) accordingly.
