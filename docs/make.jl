using Documenter
using Torcalia

makedocs(;
    modules = [Torcalia],
    sitename = "Torcalia.jl",
    authors = "Argiris Sofotasios, Dimitris Metaxakis, Chrysostomos Stylios, Panagiotis Hadjidoukas",
    repo = Remotes.GitHub("CEID-HPCLAB", "Torcalia.jl"),
    format = Documenter.HTML(;
        canonical = "https://ceid-hpclab.github.io/Torcalia.jl",
        edit_link = "main",
        prettyurls = get(ENV, "CI", nothing) == "true",
        assets = ["assets/torcalia.css"],
        inventory_version = string(pkgversion(Torcalia)),
    ),
    pages = [
        "Home" => "index.md",
        "Getting Started" => [
            "Installation" => "getting_started/installation.md",
            "First Steps" => "getting_started/first_steps.md",
        ],
        "Manual" => [
            "Runtime Engine" => "manual/runtime.md",
            "Tasks and Futures" => "manual/tasks.md",
            "Task Scheduling" => "manual/scheduling.md",
            "Nested Parallelism" => "manual/nested.md",
            "Algorithmic Skeletons" => "manual/skeletons.md",
            "SPMD and MPI Interoperability" => "manual/spmd.md",
            "MPI Shared-Memory Windows" => "manual/shared_memory.md",
            "Distributed Shared Memory" => "manual/argodsm.md",
            "Dynamic Worker Management" => "manual/workers.md",
            "Configuration" => "manual/configuration.md",
        ],
        "Explanation" => [
            "Software Architecture" => "explanation/architecture.md",
        ],
        "Developer Guide" => [
            "Testing" => "developer/testing.md",
        ],
        "Citation" => "citation.md",
    ],
    checkdocs = :none,
)

deploydocs(;
    repo = "github.com/CEID-HPCLAB/Torcalia.jl",
    devbranch = "main",
)
