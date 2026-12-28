module NovelApproach

using Base.Threads

# 1. Core 4-element and 3-element BubbleSort kernels
@inline function compareQuartet!(arr::AbstractVector{T}, i1::Int64, i2::Int64, i3::Int64, i4::Int64) where T
    swapped = false
    @inbounds begin
        if arr[i1] > arr[i2]; arr[i1], arr[i2] = arr[i2], arr[i1]; swapped = true; end
        if arr[i2] > arr[i3]; arr[i2], arr[i3] = arr[i3], arr[i2]; swapped = true; end
        if arr[i3] > arr[i4]; arr[i3], arr[i4] = arr[i4], arr[i3]; swapped = true; end
        if arr[i1] > arr[i2]; arr[i1], arr[i2] = arr[i2], arr[i1]; swapped = true; end
        if arr[i2] > arr[i3]; arr[i2], arr[i3] = arr[i3], arr[i2]; swapped = true; end
        if arr[i1] > arr[i2]; arr[i1], arr[i2] = arr[i2], arr[i1]; swapped = true; end
    end
    return swapped
end

@inline function compareTriad!(arr::AbstractVector{T}, i1::Int64, i2::Int64, i3::Int64) where T
    swapped = false
    @inbounds begin
        if arr[i1] > arr[i2]; arr[i1], arr[i2] = arr[i2], arr[i1]; swapped = true; end
        if arr[i2] > arr[i3]; arr[i2], arr[i3] = arr[i3], arr[i2]; swapped = true; end
        if arr[i1] > arr[i2]; arr[i1], arr[i2] = arr[i2], arr[i1]; swapped = true; end
    end
    return swapped
end

# 2. O(k) Disjointness Validator & Optional Normalizer
function is_strictly_disjoint_sorted(interval_stack::Vector{Tuple{Int64, Int64}})::Bool
    n = length(interval_stack)
    n == 0 && return true
    @inbounds begin
        a1, b1 = interval_stack[1]
        a1 > b1 && return false
        for i in 2:n
            a2, b2 = interval_stack[i]
            # Requires strictly increasing, non-overlapping intervals (gaps are allowed)
            (a2 > b2 || a2 <= b1) && return false
            b1 = b2
        end
    end
    return true
end

"""
Merges any overlapping or unsorted intervals into strictly disjoint, sorted intervals.
Preserves non-contiguous gaps (e.g., [(1, 4), (3, 6), (10, 12)] -> [(1, 6), (10, 12)]).
"""
function normalize_intervals(interval_stack::Vector{Tuple{Int64, Int64}})
    isempty(interval_stack) && return Tuple{Int64, Int64}[]
    sorted = sort(interval_stack; by = first)
    merged = Tuple{Int64, Int64}[sorted[1]]

    @inbounds for i in 2:length(sorted)
        curr_a, curr_b = sorted[i]
        curr_a > curr_b && continue
        prev_a, prev_b = merged[end]

        if curr_a <= prev_b
            # Overlapping: merge into single disjoint span
            merged[end] = (prev_a, max(prev_b, curr_b))
        else
            # Disjoint (contiguous or separated by a gap): keep distinct
            push!(merged, (curr_a, curr_b))
        end
    end
    return merged
end

# 3. Single-interval sweep kernel
@inline function sweep_single_interval!(arr::AbstractVector{T}, start_idx::Int64, end_idx::Int64) where T
    span = end_idx - start_idx + 1
    span < 2 && return false

    num_quartets = span ÷ 4
    rem = span % 4
    if rem == 1 && num_quartets >= 1
        num_quartets -= 1
        rem += 4
    end

    swapped = false
    @inbounds for q in 1:num_quartets
        base = start_idx + (q - 1) * 4
        swapped |= compareQuartet!(arr, base, base + 1, base + 2, base + 3)
    end

    tail_start = start_idx + num_quartets * 4
    @inbounds if rem == 2
        if arr[tail_start] > arr[tail_start + 1]
            arr[tail_start], arr[tail_start + 1] = arr[tail_start + 1], arr[tail_start]
            swapped = true
        end
    elseif rem == 3
        swapped |= compareTriad!(arr, tail_start, tail_start + 1, tail_start + 2)
    elseif rem == 5
        swapped |= compareTriad!(arr, tail_start, tail_start + 1, tail_start + 2)
        if arr[tail_start + 3] > arr[tail_start + 4]
            arr[tail_start + 3], arr[tail_start + 4] = arr[tail_start + 4], arr[tail_start + 3]
            swapped = true
        end
    end
    return swapped
end

# 4. Parallel internal sweep across disjoint intervals (contiguous or with gaps)
function parallel_block_sweep!(
    arr::AbstractVector{T},
    interval_stack::Vector{Tuple{Int64, Int64}};
    offset::Int64 = 0,
    min_parallel_elements::Int64 = 2048,
    min_parallel_intervals::Int64 = 8,
    verify_disjoint::Bool = true
) where T
    isempty(interval_stack) && return false

    safe_stack = if verify_disjoint && !is_strictly_disjoint_sorted(interval_stack)
        normalize_intervals(interval_stack)
    else
        interval_stack
    end

    total_elements = sum(iv -> max(0, iv[2] - (iv[1] + offset) + 1), safe_stack; init=0)
    use_threads = Threads.nthreads() > 1 &&
                  (total_elements >= min_parallel_elements || length(safe_stack) >= min_parallel_intervals)

    if use_threads
        thread_swapped = fill(false, Threads.maxthreadid())
        @threads for idx in eachindex(safe_stack)
            @inbounds a, b = safe_stack[idx]
            if sweep_single_interval!(arr, a + offset, b)
                @inbounds thread_swapped[Threads.threadid()] = true
            end
        end
        return any(thread_swapped)
    else
        swapped = false
        @inbounds for idx in eachindex(safe_stack)
            a, b = safe_stack[idx]
            swapped |= sweep_single_interval!(arr, a + offset, b)
        end
        return swapped
    end
end

# 5. Helper to bridge a single seam between interval `i` and `i + 1`
@inline function bridge_single_seam!(arr::AbstractVector{T}, iv1::Tuple{Int64, Int64}, iv2::Tuple{Int64, Int64}) where T
    a1, b1 = iv1
    a2, b2 = iv2
    len1 = b1 - a1 + 1
    len2 = b2 - a2 + 1

    @inbounds begin
        if len1 >= 2 && len2 >= 2
            return compareQuartet!(arr, b1 - 1, b1, a2, a2 + 1)
        elseif len1 >= 2 && len2 == 1
            return compareTriad!(arr, b1 - 1, b1, a2)
        elseif len1 == 1 && len2 >= 2
            return compareTriad!(arr, b1, a2, a2 + 1)
        elseif len1 == 1 && len2 == 1
            if arr[b1] > arr[a2]
                arr[b1], arr[a2] = arr[a2], arr[b1]
                return true
            end
        end
    end
    return false
end

# 6. Multithreaded Even/Odd Seam Bridger (safe for stacks with thousands of intervals)
function parallel_bridge_seams!(
    arr::AbstractVector{T},
    interval_stack::Vector{Tuple{Int64, Int64}};
    min_parallel_seams::Int64 = 64
) where T
    n_seams = length(interval_stack) - 1
    n_seams < 1 && return false

    if Threads.nthreads() > 1 && n_seams >= min_parallel_seams
        thread_swapped = fill(false, Threads.maxthreadid())

        # Pass A: Even seams (1, 3, 5, ...) — pairs (1,2), (3,4), (5,6) are strictly disjoint
        @threads :static for i in 1:2:n_seams
            @inbounds if bridge_single_seam!(arr, interval_stack[i], interval_stack[i + 1])
                @inbounds thread_swapped[Threads.threadid()] = true
            end
        end

        # Pass B: Odd seams (2, 4, 6, ...) — pairs (2,3), (4,5), (6,7) are strictly disjoint
        @threads :static for i in 2:2:n_seams
            @inbounds if bridge_single_seam!(arr, interval_stack[i], interval_stack[i + 1])
                @inbounds thread_swapped[Threads.threadid()] = true
            end
        end

        return any(thread_swapped)
    else
        swapped = false
        @inbounds for i in 1:n_seams
            swapped |= bridge_single_seam!(arr, interval_stack[i], interval_stack[i + 1])
        end
        return swapped
    end
end

# 7. Complete Stack-Driven Driver (handles overlapping, gapped, or large stacks safely)
function multithreaded_stack_bubblesort!(
    arr::AbstractVector{T},
    interval_stack::Vector{Tuple{Int64, Int64}};
    max_passes::Int64 = length(arr),
    min_parallel_elements::Int64 = 2048,
    min_parallel_seams::Int64 = 64
) where T
    isempty(interval_stack) && return arr

    # Validate/merge overlapping intervals once upfront so every pass is 100% race-free
    safe_stack = is_strictly_disjoint_sorted(interval_stack) ? interval_stack : normalize_intervals(interval_stack)

    for _ in 1:max_passes
        swapped_even = parallel_block_sweep!(
            arr, safe_stack;
            offset=0, min_parallel_elements=min_parallel_elements, verify_disjoint=false
        )

        swapped_odd = parallel_block_sweep!(
            arr, safe_stack;
            offset=2, min_parallel_elements=min_parallel_elements, verify_disjoint=false
        )

        swapped_seams = parallel_bridge_seams!(
            arr, safe_stack;
            min_parallel_seams=min_parallel_seams
        )

        if !(swapped_even || swapped_odd || swapped_seams)
            break
        end
    end

    return arr
end

end # module
