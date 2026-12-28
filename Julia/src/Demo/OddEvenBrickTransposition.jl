using Base.Threads

# 1. In-place 4-element comparator + BubbleSort pass
@inline function compareQuartet!(arr::AbstractVector{T}, i1::Int64, i2::Int64, i3::Int64, i4::Int64) where T
    swapped = false
    @inbounds begin
        # Pass 1
        if arr[i1] > arr[i2]; arr[i1], arr[i2] = arr[i2], arr[i1]; swapped = true; end
        if arr[i2] > arr[i3]; arr[i2], arr[i3] = arr[i3], arr[i2]; swapped = true; end
        if arr[i3] > arr[i4]; arr[i3], arr[i4] = arr[i4], arr[i3]; swapped = true; end
        # Pass 2
        if arr[i1] > arr[i2]; arr[i1], arr[i2] = arr[i2], arr[i1]; swapped = true; end
        if arr[i2] > arr[i3]; arr[i2], arr[i3] = arr[i3], arr[i2]; swapped = true; end
        # Pass 3
        if arr[i1] > arr[i2]; arr[i1], arr[i2] = arr[i2], arr[i1]; swapped = true; end
    end
    return swapped
end

# 2. In-place 3-element comparator + BubbleSort pass
@inline function compareTriad!(arr::AbstractVector{T}, i1::Int64, i2::Int64, i3::Int64) where T
    swapped = false
    @inbounds begin
        if arr[i1] > arr[i2]; arr[i1], arr[i2] = arr[i2], arr[i1]; swapped = true; end
        if arr[i2] > arr[i3]; arr[i2], arr[i3] = arr[i3], arr[i2]; swapped = true; end
        if arr[i1] > arr[i2]; arr[i1], arr[i2] = arr[i2], arr[i1]; swapped = true; end
    end
    return swapped
end

# 3. Helper to run one parallel brick sweep starting at `offset` (1 for Even phase, 3 for Odd phase)
function parallel_block_sweep!(arr::AbstractVector{T}, offset::Int64) where T
    n = length(arr)
    start_idx = offset
    end_idx = n
    span = end_idx - start_idx + 1
    span < 2 && return false

    # Partition span into disjoint quartets (size 4), handling any remainder (2 or 3) via Triad/pair
    num_quartets = span ÷ 4
    rem = span % 4

    # If remainder is 1 (e.g., 5 elements), trade one quartet for two triads (4 + 1 -> 3 + 2, or 8 + 1 -> 4 + 3 + 2)
    if rem == 1 && num_quartets >= 1
        num_quartets -= 1
        rem += 4 # rem becomes 5 -> handled as one Triad (3) + one final pair (2)
    end

    # Track per-thread swaps without atomic contention
    thread_swapped = fill(false, Threads.maxthreadid())

    # All quartets [base, base+1, base+2, base+3] are strictly non-overlapping -> safe for @threads
    @threads :static for q in 1:num_quartets
        base = start_idx + (q - 1) * 4
        if compareQuartet!(arr, base, base + 1, base + 2, base + 3)
            @inbounds thread_swapped[Threads.threadid()] = true
        end
    end

    # Handle trailing elements after the last quartet (disjoint from all quartets above)
    tail_start = start_idx + num_quartets * 4
    local_swapped = any(thread_swapped)

    if rem == 2
        @inbounds if arr[tail_start] > arr[tail_start + 1]
            arr[tail_start], arr[tail_start + 1] = arr[tail_start + 1], arr[tail_start]
            local_swapped = true
        end
    elseif rem == 3
        local_swapped |= compareTriad!(arr, tail_start, tail_start + 1, tail_start + 2)
    elseif rem == 5
        local_swapped |= compareTriad!(arr, tail_start, tail_start + 1, tail_start + 2)
        @inbounds if arr[tail_start + 3] > arr[tail_start + 4]
            arr[tail_start + 3], arr[tail_start + 4] = arr[tail_start + 4], arr[tail_start + 3]
            local_swapped = true
        end
    end

    return local_swapped
end

# 4. Full Multithreaded Odd-Even Block BubbleSort Driver
function multithreaded_block_bubblesort!(arr::AbstractVector{T}; max_passes::Int64 = length(arr)) where T
    n = length(arr)
    n <= 1 && return arr

    # Ensure leading boundary (indices 1:2) is ordered before odd offset sweeps
    for _ in 1:max_passes
        # Phase A (Even): tiles [1:4], [5:8], [9:12], ...
        swapped_even = parallel_block_sweep!(arr, 1)

        # Phase B (Odd): shifts by 2 to bridge boundaries -> tiles [3:6], [7:10], [11:14], ...
        @inbounds begin
            swapped_lead = false
            if n >= 2 && arr[1] > arr[2]
                arr[1], arr[2] = arr[2], arr[1]
                swapped_lead = true
            end
        end
        swapped_odd = parallel_block_sweep!(arr, 3)

        # Early exit once a full Even + Odd cycle produces zero swaps
        if !(swapped_even || swapped_lead || swapped_odd)
            break
        end
    end

    return arr
end
