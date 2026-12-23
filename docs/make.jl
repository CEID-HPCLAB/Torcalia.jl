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
    ),
    pages = [
        "Home" => "index.md",
    ],
    checkdocs = :none,
)

deploydocs(;
    repo = "github.com/CEID-HPCLAB/Torcalia.jl",
    devbranch = "main",
)