#=
 * ==================================================================================
 * Torcalia.jl — An MPI-based Runtime System for Asynchronous Task Parallelism in Julia
 * ==================================================================================
 * This file is part of Torcalia, an MPI-based runtime system for asynchronous
 * many task (AMT) parallelism in Julia across both shared and distributed memory
 * platforms, developed at the High Performance Computing Laboratory (HPCLAB)
 * at the Computer Engineering & Informatics Department (CEID),
 * University of Patras, Greece.
 *
 * Repository: https://github.com/CEID-HPCLAB/Torcalia.jl
 *
 * Authors: Argiris Sofotasios (CEID-HPCLAB)
 * License: MIT License — see the LICENSE file in the repository root.
 * ==================================================================================
=#

"""
Code quality checks of the Torcalia package with Aqua.jl: method ambiguities, unbound type parameters,
undefined exports, stale dependencies, compat bounds, type piracy and persistent tasks.

Executed once, as a single Julia process without `mpiexec`.
"""

using Test
using Aqua

import Torcalia 

@testset "Aqua" begin
    Aqua.test_all(Torcalia)
end