module NovelApproach

using Base.Threads

# 1. Core 4-element and 3-element sorting network kernels (used for leaf sorting & pivot selection)
@inline function compareQuartet!(arr::AbstractVector{T}, i1::Int64, i2::Int64, i3::Int64, i4::Int64) where T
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
    @inbounds begin
        if arr[i1] > arr[i2]; arr[i1], arr[i2] = arr[i2], arr[i1]; end
        if arr[i2] > arr[i3]; arr[i2], arr[i3] = arr[i3], arr[i2]; end
        if arr[i1] > arr[i2]; arr[i1], arr[i2] = arr[i2], arr[i1]; end
    end
    return nothing
end

# 2. Disjointness Validator & Normalizer (reused from your interval stack pipeline)
function is_strictly_disjoint_sorted(interval_stack::Vector{Tuple{Int64, Int64}})::Bool
    n = length(interval_stack)
    n == 0 && return true
    @inbounds begin
        a1, b1 = interval_stack[1]
        a1 > b1 && return false
        for i in 2:n
            a2, b2 = interval_stack[i]
            (a2 > b2 || a2 <= b1) && return false
            b1 = b2
        end
    end
    return true
end

function normalize_intervals(interval_stack::Vector{Tuple{Int64, Int64}})
    isempty(interval_stack) && return Tuple{Int64, Int64}[]
    sorted = sort(interval_stack; by = first)
    merged = Tuple{Int64, Int64}[sorted[1]]

    @inbounds for i in 2:length(sorted)
        curr_a, curr_b = sorted[i]
        curr_a > curr_b && continue
        prev_a, prev_b = merged[end]

        if curr_a <= prev_b
            merged[end] = (prev_a, max(prev_b, curr_b))
        else
            push!(merged, (curr_a, curr_b))
        end
    end
    return merged
end

# 3. Hoare/Lomuto hybrid partition using compareTriad! / compareQuartet! for pivot selection
@inline function partition_with_kernels!(arr::AbstractVector{T}, lo::Int64, hi::Int64) where T
    span = hi - lo + 1
    mid = lo + (span >> 1)

    @inbounds begin
        if span >= 64
            # Median-of-4 sample across quartiles via compareQuartet!
            q1 = lo + (span >> 2)
            q3 = hi - (span >> 2)
            compareQuartet!(arr, lo, q1, q3, hi)
            # q1 holds the lower-median of the 4 samples; move it to hi as pivot
            arr[q1], arr[hi] = arr[hi], arr[q1]
        else
            # Median-of-3 across (lo, mid, hi) via compareTriad!
            compareTriad!(arr, lo, mid, hi)
            # mid holds the exact median; move it to hi as pivot
            arr[mid], arr[hi] = arr[hi], arr[mid]
        end

        pivot = arr[hi]
        i = lo - 1
        for j in lo:(hi - 1)
            if arr[j] <= pivot
                i += 1
                arr[i], arr[j] = arr[j], arr[i]
            end
        end
        p = i + 1
        arr[p], arr[hi] = arr[hi], arr[p]
        return p
    end
end

# 4. Serial QuickSort with base-case leaf resolution via compareQuartet! & compareTriad!
function serial_quicksort!(arr::AbstractVector{T}, lo::Int64, hi::Int64) where T
    while lo < hi
        span = hi - lo + 1

        # Base cases: resolve tiny partitions directly with sorting networks (zero recursion)
        if span == 2
            @inbounds if arr[lo] > arr[hi]
                arr[lo], arr[hi] = arr[hi], arr[lo]
            end
            return nothing
        elseif span == 3
            compareTriad!(arr, lo, lo + 1, hi)
            return nothing
        elseif span == 4
            compareQuartet!(arr, lo, lo + 1, lo + 2, hi)
            return nothing
        end

        p = partition_with_kernels!(arr, lo, hi)

        # Tail-call optimization: recurse on smaller half, loop on larger half (O(log n) stack depth)
        if (p - lo) < (hi - p)
            serial_quicksort!(arr, lo, p - 1)
            lo = p + 1
        else
            serial_quicksort!(arr, p + 1, hi)
            hi = p - 1
        end
    end
    return nothing
end

# 5. Multithreaded Divide-and-Conquer QuickSort for a single wide range [lo, hi]
function parallel_quicksort_range!(
    arr::AbstractVector{T},
    lo::Int64,
    hi::Int64;
    min_parallel_span::Int64 = 2048,
    depth::Int64 = 0,
    max_spawn_depth::Int64 = 4
) where T
    span = hi - lo + 1
    if span < min_parallel_span || depth >= max_spawn_depth || Threads.nthreads() <= 1
        serial_quicksort!(arr, lo, hi)
        return nothing
    end

    p = partition_with_kernels!(arr, lo, hi)

    # Left [lo, p-1] and right [p+1, hi] are strictly disjoint -> safe to spawn concurrently
    left_task = Threads.@spawn parallel_quicksort_range!(
        arr, lo, p - 1;
        min_parallel_span=min_parallel_span, depth=depth + 1, max_spawn_depth=max_spawn_depth
    )
    parallel_quicksort_range!(
        arr, p + 1, hi;
        min_parallel_span=min_parallel_span, depth=depth + 1, max_spawn_depth=max_spawn_depth
    )
    wait(left_task)
    return nothing
end

# 6. Stack-Driven Driver: sorts custom interval_stack (and optionally merges contiguous intervals)
function multithreaded_stack_quicksort!(
    arr::AbstractVector{T},
    interval_stack::Vector{Tuple{Int64, Int64}};
    preserve_gaps::Bool = true,
    min_parallel_span::Int64 = 2048,
    force_serial::Bool = false
) where T
    isempty(interval_stack) && return arr

    # Normalize overlapping intervals first
    safe_stack = is_strictly_disjoint_sorted(interval_stack) ? interval_stack : normalize_intervals(interval_stack)

    # If preserve_gaps == false, merge contiguous intervals [(1,3), (4,7), (8,9)] into [(1,9)]
    # so QuickSort sorts across contiguous boundaries in one O(n log n) pass instead of needing seam sweeps
    work_stack = if preserve_gaps
        safe_stack
    else
        merged_contiguous = Tuple{Int64, Int64}[safe_stack[1]]
        @inbounds for i in 2:length(safe_stack)
            a, b = safe_stack[i]
            pa, pb = merged_contiguous[end]
            if pb + 1 == a
                merged_contiguous[end] = (pa, b)
            else
                push!(merged_contiguous, (a, b))
            end
        end
        merged_contiguous
    end

    total_elements = sum(iv -> iv[2] - iv[1] + 1, work_stack; init=0)
    use_threads = !force_serial && Threads.nthreads() > 1 && total_elements >= min_parallel_span

    if use_threads
        # Dynamic task scheduling handles both many small intervals and a few huge intervals
        @threads for idx in eachindex(work_stack)
            @inbounds a, b = work_stack[idx]
            parallel_quicksort_range!(arr, a, b; min_parallel_span=min_parallel_span)
        end
    else
        @inbounds for idx in eachindex(work_stack)
            a, b = work_stack[idx]
            serial_quicksort!(arr, a, b)
        end
    end

    return arr
end

end # module
