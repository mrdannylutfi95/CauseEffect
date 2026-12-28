# Fast sampled disorder probe: checks if an interval is already or nearly sorted
@inline function is_nearly_sorted(arr::AbstractVector{T}, lo::Int64, hi::Int64; max_inversions::Int64 = 2)::Bool where T
    span = hi - lo + 1
    span <= 1 && return true

    # For small ranges (<= 64), scan every adjacent pair directly in L1 cache
    if span <= 64
        inversions = 0
        @inbounds for i in lo:(hi - 1)
            if arr[i] > arr[i + 1]
                inversions += 1
                inversions > max_inversions && return false
            end
        end
        return true
    end

    # For wider ranges, sample 32 evenly spaced adjacent pairs
    step = max(1, (span - 1) ÷ 32)
    inversions = 0
    @inbounds for i in lo:step:(hi - 1)
        if arr[i] > arr[i + 1]
            inversions += 1
            inversions > max_inversions && return false
        end
    end
    return true
end

"""
Unified multithreaded interval sorter:
- Normalizes overlapping intervals and optionally coalesces contiguous intervals (`preserve_gaps=false`).
- Dispatches tiny (`span <= small_span_cutoff`) or nearly-sorted intervals to Block BubbleSort.
- Dispatches wider, unsorted intervals to 3-Way Hybrid Introsort (`compareTriad!` + `compareQuartet!` + HeapSort).
"""
function multithreaded_stack_sort!(
    arr::AbstractVector{T},
    interval_stack::Vector{Tuple{Int64, Int64}};
    preserve_gaps::Bool = true,
    small_span_cutoff::Int64 = 16,
    min_parallel_span::Int64 = 1024,
    max_spawn_depth::Int64 = 4
) where T
    isempty(interval_stack) && return arr

    safe_stack = is_strictly_disjoint_sorted(interval_stack) ? interval_stack : parallel_normalize_intervals(interval_stack)
    work_stack = preserve_gaps ? safe_stack : coalesce_contiguous(safe_stack)

    # Partition intervals into BubbleSort candidates vs. Introsort candidates
    bubble_intervals = Tuple{Int64, Int64}[]
    intro_intervals  = Tuple{Int64, Int64}[]

    @inbounds for iv in work_stack
        a, b = iv
        span = b - a + 1
        span <= 1 && continue

        if span <= small_span_cutoff || is_nearly_sorted(arr, a, b)
            push!(bubble_intervals, iv)
        else
            push!(intro_intervals, iv)
        end
    end

    # Both subsets are mutually disjoint -> safe to execute concurrently via @sync
    @sync begin
        if !isempty(bubble_intervals)
            Threads.@spawn multithreaded_stack_bubblesort!(
                arr, bubble_intervals; preserve_gaps=true
            )
        end
        if !isempty(intro_intervals)
            Threads.@spawn multithreaded_stack_introsort!(
                arr, intro_intervals;
                preserve_gaps=true,
                min_parallel_span=min_parallel_span,
                max_spawn_depth=max_spawn_depth
            )
        end
    end

    return arr
end
