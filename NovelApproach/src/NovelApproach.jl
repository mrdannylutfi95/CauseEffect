module NovelApproach

using Base.Threads
using Statistics

export compareQuartet!, compareTriad!,
       SpatialLogEntry, FRACTAL_METRIC_LOG,
       swapContent_spatial, generate_subdomains, process_fractal_step_parallel!,
       multithreaded_stack_introsort!, multithreaded_stack_bubblesort!,
       multithreaded_stack_sort!

# ==============================================================================
# 1. Core Sorting Network Kernels
# ==============================================================================

"""
    compareQuartet!(arr::AbstractVector{T}, i1::Int64, i2::Int64, i3::Int64, i4::Int64)::Bool

Sort four elements of `arr` at indices `i1`, `i2`, `i3`, and `i4` in place using a
5-comparator sorting network. Returns `true` if any swap occurred.

# Examples
```jldoctest
julia> v = [40, 10, 30, 20];

julia> compareQuartet!(v, 1, 2, 3, 4)
true

julia> v
4-element Vector{Int64}:
 10
 20
 30
 40
