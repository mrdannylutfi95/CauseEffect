module NovelApproach

using Base.Threads

# 1. Pre-compute disjoint Quartet batches and any trailing Triad
function build_comparison_batches(interval_stack::Vector{Vector{Int64}})
    n = length(interval_stack)
    num_quartets = n ÷ 2
    quartets = Vector{NTuple{4, Int64}}(undef, num_quartets)

    @inbounds for q in 1:num_quartets
        iv1 = interval_stack[2q - 1]
        iv2 = interval_stack[2q]
        quartets[q] = (iv1[1], iv1[2], iv2[1], iv2[2])
    end

    # Check for an orphaned trailing interval
    has_triad = isodd(n) && n >= 1
    triad = (0, 0, 0)

    if has_triad
        orphan = interval_stack[end]
        if num_quartets > 0
            last_anchor = quartets[end][4]
            triad = (last_anchor, orphan[1], orphan[2])
        elseif orphan[1] < orphan[2]
            mid = (orphan[1] + orphan[2]) ÷ 2
            if mid != orphan[1] && mid != orphan[2]
                triad = (orphan[1], mid, orphan[2])
            else
                has_triad = false
            end
        else
            has_triad = false
        end
    end

    return quartets, triad, has_triad
end

# 2. Thread-safe in-place comparators (avoid println inside hot threaded loops)
@inline function compareQuartet!(arr::AbstractVector{T}, i1::Int64, i2::Int64, i3::Int64, i4::Int64) where T
    # Example in-place 4-element sorting network (5 comparisons, zero allocations)
    @inbounds begin
        if arr[i1] > arr[i2]; arr[i1], arr[i2] = arr[i2], arr[i1]; end
        if arr[i3] > arr[i4]; arr[i3], arr[i4] = arr[i4], arr[i3]; end
        if arr[i1] > arr[i3]; arr[i1], arr[i3] = arr[i3], arr[i1]; end
        if arr[i2] > arr[i4]; arr[i2], arr[i4] = arr[i4], arr[i2]; end
        if arr[i2] > arr[i3]; arr[i2], arr[i3] = arr[i3], arr[i2]; end
    end
    return nothing
end

@inline function compareTriad!(arr::AbstractVector{T}, i1::Int64, i2::Int64, i3::Int64) where T
    # Example in-place 3-element sorting network (3 comparisons, zero allocations)
    @inbounds begin
        if arr[i1] > arr[i2]; arr[i1], arr[i2] = arr[i2], arr[i1]; end
        if arr[i2] > arr[i3]; arr[i2], arr[i3] = arr[i3], arr[i2]; end
        if arr[i1] > arr[i2]; arr[i1], arr[i2] = arr[i2], arr[i1]; end
    end
    return nothing
end

# 3. Parallel execution driver
function process_interval_stack_parallel!(arr::AbstractVector, interval_stack::Vector{Vector{Int64}})
    quartets, triad, has_triad = build_comparison_batches(interval_stack)

    # Phase 1: All quartets operate on strictly disjoint indices -> safe to parallelize
    @threads :static for q in eachindex(quartets)
        i1, i2, i3, i4 = quartets[q]
        compareQuartet!(arr, i1, i2, i3, i4)
    end

    # Phase 2: Implicit barrier above ensures Phase 1 completes before touching the shared anchor
    if has_triad
        compareTriad!(arr, triad[1], triad[2], triad[3])
    end

    return arr
end

end # module
