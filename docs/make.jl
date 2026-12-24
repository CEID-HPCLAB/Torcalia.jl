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
            "Runtime Statistics" => "manual/statistics.md",
        ],
        "Example Gallery" => "examples.md",
        "Performance Tips" => "performance.md",
        "Troubleshooting" => "troubleshooting.md",
        "Explanation" => [
            "Software Architecture" => "explanation/architecture.md",
        ],
        "API Reference" => "reference.md",
        "Developer Guide" => [
            "Testing" => "developer/testing.md",
        ],
        "Release Notes" => "release_notes.md",
        "Citation" => "citation.md",
    ],
    checkdocs = :exports,
)

# The public API is defined in the internal submodules `Torcalia.runtime` and `Torcalia.runtime.logger`, and it is
# imported into `Torcalia`, so Documenter shows it under the internal names. Show it under the names that users call.
for (root, _, files) in walkdir(joinpath(@__DIR__, "build")), file in files
    endswith(file, ".html") || file == "search_index.js" || continue
    path = joinpath(root, file)
    text = read(path, String)
    text = replace(text, "Torcalia.runtime.logger." => "Torcalia.", "Torcalia.runtime." => "Torcalia.")
    write(path, text)
end

deploydocs(;
    repo = "github.com/CEID-HPCLAB/Torcalia.jl",
    devbranch = "main",
)
