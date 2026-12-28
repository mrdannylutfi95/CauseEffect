module NovelApproach

using Base.Threads

# ==============================================================================
# 1. Core Sorting Network Kernels (compareQuartet! & compareTriad!)
# ==============================================================================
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

# ==============================================================================
# 2. Interval Stack Validation & Normalization Helpers
# ==============================================================================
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

function coalesce_contiguous(safe_stack::Vector{Tuple{Int64, Int64}})
    isempty(safe_stack) && return Tuple{Int64, Int64}[]
    merged = Tuple{Int64, Int64}[safe_stack[1]]
    @inbounds for i in 2:length(safe_stack)
        a, b = safe_stack[i]
        pa, pb = merged[end]
        if pb + 1 == a
            merged[end] = (pa, b)
        else
            push!(merged, (a, b))
        end
    end
    return merged
end

# ==============================================================================
# 3. Zero-Allocation In-Place HeapSort Fallback (Worst-Case O(n log n) Guard)
# ==============================================================================
@inline function sift_down!(arr::AbstractVector{T}, lo::Int64, start_rel::Int64, count::Int64) where T
    root = start_rel
    @inbounds while (root << 1) <= count
        child = root << 1
        swap_idx = root

        if arr[lo + swap_idx - 1] < arr[lo + child - 1]
            swap_idx = child
        end
        if (child + 1 <= count) && (arr[lo + swap_idx - 1] < arr[lo + child] )
            swap_idx = child + 1
        end
        swap_idx == root && break

        arr[lo + root - 1], arr[lo + swap_idx - 1] = arr[lo + swap_idx - 1], arr[lo + root - 1]
        root = swap_idx
    end
    return nothing
end

function heapsort_range!(arr::AbstractVector{T}, lo::Int64, hi::Int64) where T
    count = hi - lo + 1
    count <= 1 && return nothing

    # Build max-heap in place over [lo, hi]
    for start_rel in (count >> 1):-1:1
        sift_down!(arr, lo, start_rel, count)
    end

    # Extract elements from max-heap
    @inbounds for end_rel in count:-1:2
        arr[lo], arr[lo + end_rel - 1] = arr[lo + end_rel - 1], arr[lo]
        sift_down!(arr, lo, 1, end_rel - 1)
    end
    return nothing
end

# ==============================================================================
# 4. 3-Way Dutch National Flag Partition + Hybrid Introsort
# ==============================================================================
@inline function partition_3way!(arr::AbstractVector{T}, lo::Int64, hi::Int64)::Tuple{Int64, Int64} where T
    span = hi - lo + 1
    mid = lo + (span >> 1)

    @inbounds begin
        if span >= 64
            q1 = lo + (span >> 2)
            q3 = hi - (span >> 2)
            compareQuartet!(arr, lo, q1, q3, hi)
            arr[lo], arr[q1] = arr[q1], arr[lo]
        else
            compareTriad!(arr, lo, mid, hi)
            arr[lo], arr[mid] = arr[mid], arr[lo]
        end

        pivot = arr[lo]
        lt = lo
        i  = lo + 1
        gt = hi

        while i <= gt
            val = arr[i]
            if val < pivot
                arr[lt], arr[i] = arr[i], arr[lt]
                lt += 1
                i += 1
            elseif val > pivot
                arr[i], arr[gt] = arr[gt], arr[i]
                gt -= 1
            else
                i += 1
            end
        end
        return (lt, gt)
    end
end

function serial_introsort_3way!(arr::AbstractVector{T}, lo::Int64, hi::Int64, depth_limit::Int64) where T
    while lo < hi
        span = hi - lo + 1

        # Leaf sorting networks (zero recursion)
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

        # Introsort worst-case fallback when recursion budget is exhausted
        if depth_limit <= 0
            heapsort_range!(arr, lo, hi)
            return nothing
        end
        depth_limit -= 1

        lt, gt = partition_3way!(arr, lo, hi)

        if (lt - lo) < (hi - gt)
            serial_introsort_3way!(arr, lo, lt - 1, depth_limit)
            lo = gt + 1
        else
            serial_introsort_3way!(arr, gt + 1, hi, depth_limit)
            hi = lt - 1
        end
    end
    return nothing
end

function parallel_introsort_3way_range!(
    arr::AbstractVector{T},
    lo::Int64,
    hi::Int64,
    depth_limit::Int64;
    min_parallel_span::Int64 = 2048,
    spawn_depth::Int64 = 0,
    max_spawn_depth::Int64 = 4
) where T
    span = hi - lo + 1
    if span < min_parallel_span || spawn_depth >= max_spawn_depth || depth_limit <= 0 || Threads.nthreads() <= 1
        serial_introsort_3way!(arr, lo, hi, depth_limit)
        return nothing
    end

    lt, gt = partition_3way!(arr, lo, hi)
    next_limit = depth_limit - 1

    left_task = Threads.@spawn parallel_introsort_3way_range!(
        arr, lo, lt - 1, next_limit;
        min_parallel_span=min_parallel_span, spawn_depth=spawn_depth + 1, max_spawn_depth=max_spawn_depth
    )
    parallel_introsort_3way_range!(
        arr, gt + 1, hi, next_limit;
        min_parallel_span=min_parallel_span, spawn_depth=spawn_depth + 1, max_spawn_depth=max_spawn_depth
    )
    wait(left_task)
    return nothing
end

function multithreaded_stack_introsort!(
    arr::AbstractVector{T},
    interval_stack::Vector{Tuple{Int64, Int64}};
    preserve_gaps::Bool = true,
    min_parallel_span::Int64 = 2048,
    max_spawn_depth::Int64 = 4,
    force_serial::Bool = false
) where T
    isempty(interval_stack) && return arr

    safe_stack = is_strictly_disjoint_sorted(interval_stack) ? interval_stack : normalize_intervals(interval_stack)
    work_stack = preserve_gaps ? safe_stack : coalesce_contiguous(safe_stack)

    total_elements = sum(iv -> iv[2] - iv[1] + 1, work_stack; init=0)
    use_threads = !force_serial && Threads.nthreads() > 1 && total_elements >= min_parallel_span

    if use_threads
        @threads for idx in eachindex(work_stack)
            @inbounds a, b = work_stack[idx]
            span = b - a + 1
            if span > 1
                # 2 * floor(log2(span)) via bit-width intrinsics
                depth_limit = 2 * (63 - leading_zeros(span))
                parallel_introsort_3way_range!(
                    arr, a, b, depth_limit;
                    min_parallel_span=min_parallel_span, max_spawn_depth=max_spawn_depth
                )
            end
        end
    else
        @inbounds for idx in eachindex(work_stack)
            a, b = work_stack[idx]
            span = b - a + 1
            if span > 1
                depth_limit = 2 * (63 - leading_zeros(span))
                serial_introsort_3way!(arr, a, b, depth_limit)
            end
        end
    end

    return arr
end

end # module
