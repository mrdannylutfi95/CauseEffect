module NovelApproach
#=
Key Additions

• Dual Serial-vs-Parallel Guard: parallel_block_sweep! checks both total_elements >= 2048 and length(interval_stack) >= 8. A small stack of 3 wide intervals ([(1, 1000), (1001, 2000), (2001, 3000)]) still triggers @threads because total_elements >= 2048, whereas [(1, 3), (4, 7), (8, 9)] executes serially with zero task-spawning overhead.
• Cross-Interval Seam Bridging (bridge_interval_seams!): Because custom intervals isolate sorting inside [a, b], bridge_interval_seams! runs compareQuartet! (or compareTriad! for single-element boundary intervals) across (b1 - 1, b1, a2, a2 + 1) after each internal sweep so elements migrate cleanly across interval boundaries.

=#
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

# 2. Sweep a single disjoint sub-range [start_idx, end_idx] using Quartets + Triad tail
@inline function sweep_single_interval!(arr::AbstractVector{T}, start_idx::Int64, end_idx::Int64) where T
    span = end_idx - start_idx + 1
    span < 2 && return false

    num_quartets = span ÷ 4
    rem = span % 4

    # Trade 1 quartet for a Triad (3) + pair (2) when remainder is 1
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

# 3. Custom-stack parallel sweep with adaptive serial fallback
function parallel_block_sweep!(
    arr::AbstractVector{T},
    interval_stack::Vector{Tuple{Int64, Int64}};
    offset::Int64 = 0,
    min_parallel_elements::Int64 = 2048,
    min_parallel_intervals::Int64 = 8
) where T
    isempty(interval_stack) && return false

    # Compute total element work across all custom intervals
    total_elements = sum(iv -> max(0, iv[2] - (iv[1] + offset) + 1), interval_stack; init=0)
    use_threads = Threads.nthreads() > 1 &&
                  (total_elements >= min_parallel_elements || length(interval_stack) >= min_parallel_intervals)

    if use_threads
        thread_swapped = fill(false, Threads.maxthreadid())

        # Dynamic scheduling handles unevenly sized intervals in interval_stack
        @threads for idx in eachindex(interval_stack)
            @inbounds a, b = interval_stack[idx]
            if sweep_single_interval!(arr, a + offset, b)
                @inbounds thread_swapped[Threads.threadid()] = true
            end
        end

        return any(thread_swapped)
    else
        swapped = false
        @inbounds for idx in eachindex(interval_stack)
            a, b = interval_stack[idx]
            swapped |= sweep_single_interval!(arr, a + offset, b)
        end
        return swapped
    end
end

# 4. Bridge adjacent interval seams [(a1, b1), (a2, b2)] using compareQuartet! / compareTriad!
function bridge_interval_seams!(arr::AbstractVector{T}, interval_stack::Vector{Tuple{Int64, Int64}}) where T
    n_iv = length(interval_stack)
    n_iv < 2 && return false
    swapped = false

    @inbounds for i in 1:(n_iv - 1)
        a1, b1 = interval_stack[i]
        a2, b2 = interval_stack[i + 1]

        # Build a 4-point Quartet (2 from end of interval i, 2 from start of interval i+1)
        # or a 3-point Triad when one interval has length 1
        len1 = b1 - a1 + 1
        len2 = b2 - a2 + 1

        if len1 >= 2 && len2 >= 2
            swapped |= compareQuartet!(arr, b1 - 1, b1, a2, a2 + 1)
        elseif len1 >= 2 && len2 == 1
            swapped |= compareTriad!(arr, b1 - 1, b1, a2)
        elseif len1 == 1 && len2 >= 2
            swapped |= compareTriad!(arr, b1, a2, a2 + 1)
        elseif len1 == 1 && len2 == 1
            if arr[b1] > arr[a2]
                arr[b1], arr[a2] = arr[a2], arr[b1]
                swapped = true
            end
        end
    end

    return swapped
end

# 5. Complete Stack-Driven Odd-Even Block BubbleSort Driver
function multithreaded_stack_bubblesort!(
    arr::AbstractVector{T},
    interval_stack::Vector{Tuple{Int64, Int64}};
    max_passes::Int64 = length(arr),
    min_parallel_elements::Int64 = 2048
) where T
    isempty(interval_stack) && return arr

    for _ in 1:max_passes
        # Phase 1: Even internal sweep across all custom intervals
        swapped_even = parallel_block_sweep!(
            arr, interval_stack;
            offset=0, min_parallel_elements=min_parallel_elements
        )

        # Phase 2: Odd internal sweep (shifts start by +2 inside each interval)
        swapped_odd = parallel_block_sweep!(
            arr, interval_stack;
            offset=2, min_parallel_elements=min_parallel_elements
        )

        # Phase 3: Bridge boundary seams between adjacent stack intervals
        swapped_seams = bridge_interval_seams!(arr, interval_stack)

        if !(swapped_even || swapped_odd || swapped_seams)
            break
        end
    end

    return arr
end

end # module
