using Test
using InteractiveUtils
using Random
using NovelApproach

@testset "NovelApproach Package Test Suite" begin

    @testset "1. Core Sorting Network Kernels (Triad & Quartet)" begin
        for p in ([1, 2, 3], [1, 3, 2], [2, 1, 3], [2, 3, 1], [3, 1, 2], [3, 2, 1])
            v = copy(p)
            @inferred NovelApproach.compareTriad!(v, 1, 2, 3)
            @test issorted(v)
        end

        for a in 1:4, b in 1:4, c in 1:4, d in 1:4
            length(unique((a, b, c, d))) == 4 || continue
            v = [a, b, c, d]
            @inferred NovelApproach.compareQuartet!(v, 1, 2, 3, 4)
            @test issorted(v)
        end
    end

    @testset "2. Edge-Case Interval Stacks & @inferred Type Stability" begin
        arr_empty = [5, 3, 1, 4, 2]
        @inferred NovelApproach.multithreaded_stack_sort!(arr_empty, Tuple{Int64, Int64}[])
        @test arr_empty == [5, 3, 1, 4, 2]

        arr_single = [9, 8, 7, 6, 5]
        @inferred NovelApproach.multithreaded_stack_sort!(arr_single, [(1, 1), (3, 3), (5, 5)]; preserve_gaps=true)
        @test arr_single == [9, 8, 7, 6, 5]

        arr_rev = collect(Int64(500):-1:Int64(1))
        stack_rev = [(1, 12), (13, 250), (251, 500)]
        @inferred NovelApproach.multithreaded_stack_sort!(arr_rev, stack_rev; preserve_gaps=false)
        @test issorted(arr_rev)
    end

    @testset "3. Gap Preservation, Coalescing & Overlapping Normalization" begin
        base = [90, 10, 50, 999, 888, 40, 20, 80, 60]
        gapped_stack = [(1, 3), (6, 9)]

        arr_gapped = copy(base)
        NovelApproach.multithreaded_stack_sort!(arr_gapped, gapped_stack; preserve_gaps=true)
        @test arr_gapped[1:3] == [10, 50, 90]
        @test arr_gapped[4:5] == [999, 888]
        @test arr_gapped[6:9] == [20, 40, 60, 80]

        arr_overlap = [8, 7, 6, 5, 4, 3, 2, 1]
        overlapping_stack = [(5, 8), (1, 6)]
        NovelApproach.multithreaded_stack_sort!(arr_overlap, overlapping_stack; preserve_gaps=true)
        @test issorted(arr_overlap)
    end

    @testset "4. High Duplicates & Worst-Case HeapSort Fallback" begin
        Random.seed!(123)
        dup_arr = rand(Int64(1):Int64(5), 4_000)
        dup_stack = [(1, 2000), (2001, 4000)]
        NovelApproach.multithreaded_stack_sort!(dup_arr, dup_stack; preserve_gaps=false)
        @test issorted(dup_arr)

        heap_arr = rand(Int64(1):Int64(10_000), 257)
        @inferred NovelApproach.serial_introsort_3way!(heap_arr, 1, 257, 0)
        @test issorted(heap_arr)
    end

    @testset "5. Odd & Even N-Dimensional Spatial Splits & Type Stability" begin
        odd_mat = reshape(collect(Int64(1):Int64(35)), 5, 7)
        @test (@inferred NovelApproach.swapContent_spatial(@view(odd_mat[1:5, 1:7]))) == true

        subs_odd = @inferred NovelApproach.generate_subdomains((1:5, 1:5), (3, 3), (3, 3))
        @test length(subs_odd) == 4
        @test all(b -> length(b[1]) == 3 && length(b[2]) == 3, subs_odd)

        # Concrete SpatialLogEntry{2} vector verifies zero-boxing inside process_fractal_step_parallel!
        typed_log = NovelApproach.SpatialLogEntry{2}[]
        mat_8x8 = reshape(collect(Int64(1):Int64(64)), 8, 8)
        stop_fn = (r, a, v) -> any(x -> length(x) <= 1, r)

        coords = @inferred NovelApproach.process_fractal_step_parallel!(
            (1:8, 1:8), mat_8x8, stop_fn, 0, [:sum, :mean, :min, :max, :std];
            metric_log=typed_log
        )
        @test coords == ((4, 4), (5, 5))
        @test length(typed_log) == 21
    end

end
