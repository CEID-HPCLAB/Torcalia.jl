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
        size_threshold_ignore = ["examples.md"],
    ),
    pages = [
        "Home" => "index.md",
        "Getting Started" => "getting_started.md",
        "Software Architecture" => "architecture.md",
        "API" => "api.md",
        "Examples" => "examples.md",
        "ArgoDSM" => "argodsm.md",
        "Testing" => "testing.md",
        "Citation" => "citation.md",
    ],
    checkdocs = :none,
)

deploydocs(;
    repo = "github.com/CEID-HPCLAB/Torcalia.jl",
    devbranch = "main",
)