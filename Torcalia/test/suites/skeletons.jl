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
Tests for the parallel algorithmic skeletons (`map`, `starmap`, `reduce`, `mapReduce`,
`filter`, `mapPairs`, `mapPairsReduce`, `scan`) and their asynchronous variants.

Each result is compared against the corresponding sequential computation.
"""

include("common.jl")

using Random

mul(a, b) = a * b
add3(a::Int, b::Int, c::Int)::Int = a + b + c
plus(a, b) = a + b
iseven_int(x::Int)::Bool = iseven(x)
divisible(x::Int, k::Int)::Bool = x % k == 0
scale(x::Int, k::Int; offset::Int = 0)::Int = k * x + offset
scan_op(x::Int, y::Int)::Int = x + y
pair_sum(a::Int, b::Int)::Float64 = a + b

const ASYNC_CB_RESULT = Ref{Any}(nothing)

run_torcalia_tests("skeletons") do
    Random.seed!(1234)

    @testset "map" begin
        @test Torc.map(plus, 1:4, 1:3) == [2, 4, 6]

        @test Torc.map(square, Int[]) isa Vector{Int}
        @test Torc.map(square, zeros(Int, 0, 3)) isa Matrix{Int}

        data = 1:1_000
        
        @test Torc.map(square, data) == data .^ 2
        @test Torc.map(square, data; chunksize = 100) == data .^ 2

        @test Torc.map(square, 1:17; chunksize = 1) == (1:17) .^ 2
        
        @test Torc.map(square, 1:10; chunksize = 3) == (1:10) .^ 2

        a = range(0, 2π, length = 500); b = range(π, 3π, length = 500)
        @test Torc.map(mul, a, b; chunksize = 50) == a .* b

        @test Torc.map(scale, 1:100; args = (3,), offset = 1) == 3 .* (1:100) .+ 1

        m = reshape(1:24, 4, 6)
        @test Torc.map(square, m; chunksize = 5) == m .^ 2
    end

    @testset "starmap" begin
        pairs = [(i, i + 1) for i in 1:200]
        
        @test Torc.starmap(mul, pairs; chunksize = 16) == [x * y for (x, y) in pairs]
        @test Torc.starmap(mul, pairs[1:9]; chunksize = 1) == [x * y for (x, y) in pairs[1:9]]
        @test Torc.starmap(add3, [(i, 2i) for i in 1:50]; args = (7,)) == [3i + 7 for i in 1:50]
    end

    @testset "reduce" begin
        v = rand(1:100, 5_000)
        
        @test Torc.reduce(add3, v; args = (10,), chunksize = 250) == Base.reduce((a, b) -> add3(a, b, 10), v)
        @test Torc.reduce(plus, v) == sum(v)

        mat = rand(1:15, 200, 30)
        
        @test Torc.reduce(plus, mat; chunksize = 50, direction = :column) == vec(sum(mat; dims = 1))
        @test Torc.reduce(plus, mat; chunksize = 7, direction = :row) == vec(sum(mat; dims = 2))
        @test Torc.reduce(plus, mat; chunksize = 50, mode = "2d") == sum(mat)
        @test Torc.reduce(max, mat; mode = "2d") == maximum(mat)

        strs = [string(c) for c in 'a':'z']
        
        @test Torc.reduce(*, strs; chunksize = 4) == join(strs)
    end

    @testset "mapReduce" begin
        data = 1:2_000
        
        @test Torc.mapReduce(square, plus, data; chunksize = 100) == sum(data .^ 2)
        @test Torc.mapReduce(square, plus, data) == sum(data .^ 2)
    end

    @testset "filter" begin
        @test Torc.filter(iseven_int, (1, 2, 3, 4)) == (2, 4)
        
        data = 1:1_000
        
        @test Torc.filter(iseven_int, data; chunksize = 64) == collect(2:2:1_000)
        @test Torc.filter(iseven_int, collect(1:31); chunksize = 1) == collect(2:2:30)
        @test Torc.filter(divisible, data; args = (7,)) == [x for x in data if x % 7 == 0]
        
        @test isempty(Torc.filter(divisible, 1:50; args = (100,)))
    end

    @testset "mapPairs" begin
        a = 1:60; b = 40:-1:1
        
        @test Torc.mapPairs(mul, a, b; chunksize = 100) == [x * y for x in a, y in b]
        @test Torc.mapPairs(plus, [1, 2, 6], [10, 20, 12]) == [11 21 13; 12 22 14; 16 26 18]
    end

    @testset "large task payloads" begin
        a = 1:1_000; b = 1_000:-1:1
        
        @test Torc.mapPairs(mul, a, b; chunksize = 5_000) == [x * y for x in a, y in b]
        @test Torc.map(square, 1:200_000; chunksize = 10_000) == (1:200_000) .^ 2
    end

    @testset "mapPairsReduce" begin
        a = 1:120; b = 30:-1:1
        full = [pair_sum(x, y) for x in a, y in b]
        
        @test Torc.mapPairsReduce(pair_sum, max, a, b; mode = "1d", direction = :row) == vec(maximum(full; dims = 2))
        @test Torc.mapPairsReduce(pair_sum, max, a, b; mode = "1d", direction = :column) == vec(maximum(full; dims = 1))
        @test Torc.mapPairsReduce(pair_sum, max, a, b; mode = "2d") == maximum(full)
    end

    @testset "scan" begin
        data = collect(Int64, 1:100)
        
        @test Torc.scan(scan_op, data; chunksize = 10) == cumsum(data)
        @test Torc.scan(scan_op, data; chunksize = 10, mode = "inclusive") == cumsum(data)
        @test Torc.scan(scan_op, data; chunksize = 10, mode = "exclusive") == [0; cumsum(data[1:end-1])]
        
        @test Torc.scan(scan_op, data; chunksize = 7) == cumsum(data)
        @test Torc.scan(scan_op, data) == cumsum(data)

        @test Torc.scan(max, [-5, -3, -4, -1]; chunksize = 2) == [-5, -3, -3, -1]
        @test Torc.scan(mul, collect(1:8); chunksize = 3) == cumprod(1:8)

        @test Torc.scan(mul, collect(1:8); chunksize = 3, mode = "exclusive", identity = 1) == [1; cumprod(1:7)]
        @test Torc.scan(mul, ["a", "b", "c", "d", "e"]; chunksize = 2) == ["a", "ab", "abc", "abcd", "abcde"]
    end

    @testset "map_async / starmap_async" begin
        ar = Torc.map_async(square, 1:100; chunksize = 10)
        
        @test Torc.get(ar) == (1:100) .^ 2
        @test Torc.ready(ar)

        ar = Torc.map_async(square, 1:12; chunksize = 1)
        Torc.wait(ar)
        
        @test Torc.ready(ar)
        @test Torc.get(ar) == (1:12) .^ 2

        ASYNC_CB_RESULT[] = nothing
        ar = Torc.map_async(square, 1:40; chunksize = 8, callback = r -> (ASYNC_CB_RESULT[] = copy(r)))
        
        @test Torc.get(ar) == (1:40) .^ 2
        
        Torc.wait()
        
        @test ASYNC_CB_RESULT[] == (1:40) .^ 2

        pairs = [(i, 2i) for i in 1:30]
        ar = Torc.starmap_async(mul, pairs; chunksize = 4)
        
        @test Torc.get(ar) == [x * y for (x, y) in pairs]
    end
end