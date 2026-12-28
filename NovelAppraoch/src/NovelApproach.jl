module NovelApproach

using Base.Threads
using Statistics

export compareQuartet!, compareTriad!,
       SpatialLogEntry, FRACTAL_METRIC_LOG,
       swapContent_spatial, generate_subdomains, process_fractal_step_parallel!,
       multithreaded_stack_introsort!, multithreaded_stack_bubblesort!,
       multithreaded_stack_sort!

# ==============================================================================
# 1. Core Sorting Network Kernels (compareQuartet! & compareTriad!)
# ==============================================================================
@inline function compareQuartet!(arr::AbstractVector{T}, i1::Int64, i2::Int64, i3::Int64, i4::Int64)::Bool where T
    swapped = false
    @inbounds begin
        if arr[i1] > arr[i2]; arr[i1], arr[i2] = arr[i2], arr[i1]; swapped = true; end
        if arr[i3] > arr[i4]; arr[i3], arr[i4] = arr[i4], arr[i3]; swapped = true; end
        if arr[i1] > arr[i3]; arr[i1], arr[i3] = arr[i3], arr[i1]; swapped = true; end
        if arr[i2] > arr[i4]; arr[i2], arr[i4] = arr[i4], arr[i2]; swapped = true; end
        if arr[i2] > arr[i3]; arr[i2], arr[i3] = arr[i3], arr[i2]; swapped = true; end
    end
    return swapped
end

@inline function compareTriad!(arr::AbstractVector{T}, i1::Int64, i2::Int64, i3::Int64)::Bool where T
    swapped = false
    @inbounds begin
        if arr[i1] > arr[i2]; arr[i1], arr[i2] = arr[i2], arr[i1]; swapped = true; end
        if arr[i2] > arr[i3]; arr[i2], arr[i3] = arr[i3], arr[i2]; swapped = true; end
        if arr[i1] > arr[i2]; arr[i1], arr[i2] = arr[i2], arr[i1]; swapped = true; end
    end
    return swapped
end

# ==============================================================================
# 2. Type-Stable Spatial Fractal Decomposition (N-Dimensional)
# ==============================================================================
struct SpatialLogEntry{N}
    dims::Int
    ranges::NTuple{N, UnitRange{Int}}
    metrics::Dict{Symbol, Float64}
    is_whole::Bool
end

const FRACTAL_METRIC_LOG = SpatialLogEntry[]
const FRACTAL_LOG_LOCK = ReentrantLock()

@inline function clamp_spatial_bounds(
    ranges::NTuple{N, UnitRange{Int}},
    arr::AbstractArray{T, N}
)::NTuple{N, UnitRange{Int}} where {T, N}
    return ntuple(Val(N)) do d
        ax = axes(arr, d)
        max(first(ax), first(ranges[d])):min(last(ax), last(ranges[d]))
    end
end

@inline function swapBlocks!(v1::SubArray{T, N}, v2::SubArray{T, N})::Bool where {T, N}
    size(v1) != size(v2) && return false
    @inbounds for idx in eachindex(v1, v2)
        v1[idx], v2[idx] = v2[idx], v1[idx]
    end
    return true
end

function swapContent_spatial(sub_view::SubArray{T, N})::Bool where {T, N}
    dims = size(sub_view)
    any(d -> d <= 1, dims) && return false

    m_coords = ntuple(d -> dims[d] ÷ 2, Val(N))
    lower_box = ntuple(d -> 1:m_coords[d], Val(N))
    upper_box = ntuple(d -> (dims[d] - m_coords[d] + 1):dims[d], Val(N))

    return swapBlocks!(@view(sub_view[lower_box...]), @view(sub_view[upper_box...]))
end

function generate_subdomains(
    ranges::NTuple{N, UnitRange{Int}},
    m1::NTuple{N, Int},
    m2::NTuple{N, Int}
)::Vector{NTuple{N, UnitRange{Int}}} where N
    subdomains = NTuple{0, UnitRange{Int}}[()]
    for d in 1:N
        a, b = first(ranges[d]), last(ranges[d])
        next_subdomains = NTuple{d, UnitRange{Int}}[]
        sizehint!(next_subdomains, length(subdomains) * 2)

        for sub in subdomains
            if a <= m1[d]
                push!(next_subdomains, (sub..., a:min(m1[d], b)))
            end
            if m2[d] <= b
                push!(next_subdomains, (sub..., max(a, m2[d]):b))
            end
        end
        subdomains = next_subdomains
    end
    return subdomains::Vector{NTuple{N, UnitRange{Int}}}
end

function process_fractal_step_parallel!(
    ranges::NTuple{N, UnitRange{Int}},
    arr::AbstractArray{T, N},
    stop_func::F,
    currentValue::V,
    metrics_to_compute::Vector{Symbol};
    metric_log::AbstractVector = FRACTAL_METRIC_LOG,
    log_lock::ReentrantLock = FRACTAL_LOG_LOCK,
    spawn_depth::Int = 0,
    max_fractal_spawn_depth::Int = 3
)::Tuple{NTuple{N, Int}, NTuple{N, Int}} where {T, N, F, V}
    zero_coords = ntuple(_ -> 0, Val(N))
    if stop_func(ranges, arr, currentValue)
        return (zero_coords, zero_coords)
    end

    safe_ranges = clamp_spatial_bounds(ranges, arr)
    spatial_view = @view arr[safe_ranges...]

    calculated_metrics = Dict{Symbol, Float64}()
    if !isempty(spatial_view)
        for metric in metrics_to_compute
            if metric == :sum
                calculated_metrics[:sum] = Float64(sum(spatial_view))
            elseif metric == :mean
                calculated_metrics[:mean] = Float64(mean(spatial_view))
            elseif metric == :max
                calculated_metrics[:max] = Float64(maximum(spatial_view))
            elseif metric == :min
                calculated_metrics[:min] = Float64(minimum(spatial_view))
            elseif metric == :std
                calculated_metrics[:std] = length(spatial_view) > 1 ? Float64(std(spatial_view)) : 0.0
            end
        end
    end

    isWhole = all(d -> iseven(length(ranges[d])), 1:N)

    lock(log_lock) do
        push!(metric_log, SpatialLogEntry{N}(N, ranges, calculated_metrics, isWhole))
    end

    m1_coords = ntuple(d -> (first(ranges[d]) + last(ranges[d])) ÷ 2, Val(N))
    m2_coords = ntuple(d -> iseven(length(ranges[d])) ? m1_coords[d] + 1 : m1_coords[d], Val(N))

    if any(d -> m1_coords[d] < m2_coords[d], 1:N)
        mid_box = ntuple(d -> m1_coords[d]:m2_coords[d], Val(N))
        safe_mid = clamp_spatial_bounds(mid_box, arr)
        swapContent_spatial(@view(arr[safe_mid...]))
    end

    sub_blocks = generate_subdomains(ranges, m1_coords, m2_coords)
    valid_blocks = NTuple{N, UnitRange{Int}}[]
    sizehint!(valid_blocks, length(sub_blocks))
    for b in sub_blocks
        if b != ranges && all(r -> !isempty(r), b)
            push!(valid_blocks, b)
        end
    end

    if Threads.nthreads() > 1 && spawn_depth < max_fractal_spawn_depth && length(valid_blocks) > 1
        tasks = Vector{Task}(undef, length(valid_blocks))
        @inbounds for idx in eachindex(valid_blocks)
            block = valid_blocks[idx]
            tasks[idx] = Threads.@spawn process_fractal_step_parallel!(
                block, arr, stop_func, currentValue, metrics_to_compute;
                metric_log=metric_log, log_lock=log_lock,
                spawn_depth=spawn_depth + 1, max_fractal_spawn_depth=max_fractal_spawn_depth
            )
        end
        foreach(wait, tasks)
    else
        for block in valid_blocks
            process_fractal_step_parallel!(
                block, arr, stop_func, currentValue, metrics_to_compute;
                metric_log=metric_log, log_lock=log_lock,
                spawn_depth=spawn_depth + 1, max_fractal_spawn_depth=max_fractal_spawn_depth
            )
        end
    end

    return (m1_coords, m2_coords)
end

# ==============================================================================
# 3. Multithreaded Interval Stack Validation & Normalization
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

function merge_sorted_intervals(sorted::Vector{Tuple{Int64, Int64}})::Vector{Tuple{Int64, Int64}}
    isempty(sorted) && return Tuple{Int64, Int64}[]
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

function parallel_normalize_intervals(interval_stack::Vector{Tuple{Int64, Int64}})::Vector{Tuple{Int64, Int64}}
    n = length(interval_stack)
    n == 0 && return Tuple{Int64, Int64}[]
    if Threads.nthreads() <= 1 || n < 1024
        return merge_sorted_intervals(sort(interval_stack; by = first))
    end

    nt = Threads.nthreads()
    chunk_size = cld(n, nt)
    tasks = Vector{Task}(undef, nt)
    for t in 1:nt
        lo = (t - 1) * chunk_size + 1
        hi = min(t * chunk_size, n)
        tasks[t] = Threads.@spawn begin
            lo > hi ? Tuple{Int64, Int64}[] : merge_sorted_intervals(sort(interval_stack[lo:hi]; by = first))
        end
    end

    combined = Tuple{Int64, Int64}[]
    for t in 1:nt
        append!(combined, fetch(tasks[t])::Vector{Tuple{Int64, Int64}})
    end
    return merge_sorted_intervals(sort(combined; by = first))
end

function coalesce_contiguous(safe_stack::Vector{Tuple{Int64, Int64}})::Vector{Tuple{Int64, Int64}}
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
# 4. Multithreaded 3-Way Hybrid Introsort (compareTriad! + compareQuartet!)
# ==============================================================================
@inline function sift_down!(arr::AbstractVector{T}, lo::Int64, start_rel::Int64, count::Int64)::Nothing where T
    root = start_rel
    @inbounds while (root << 1) <= count
        child = root << 1
        swap_idx = root
        if arr[lo + swap_idx - 1] < arr[lo + child - 1]
            swap_idx = child
        end
        if (child + 1 <= count) && (arr[lo + swap_idx - 1] < arr[lo + child])
            swap_idx = child + 1
        end
        swap_idx == root && break
        arr[lo + root - 1], arr[lo + swap_idx - 1] = arr[lo + swap_idx - 1], arr[lo + root - 1]
        root = swap_idx
    end
    return nothing
end

function heapsort_range!(arr::AbstractVector{T}, lo::Int64, hi::Int64)::Nothing where T
    count = hi - lo + 1
    count <= 1 && return nothing
    for start_rel in (count >> 1):-1:1
        sift_down!(arr, lo, start_rel, count)
    end
    @inbounds for end_rel in count:-1:2
        arr[lo], arr[lo + end_rel - 1] = arr[lo + end_rel - 1], arr[lo]
        sift_down!(arr, lo, 1, end_rel - 1)
    end
    return nothing
end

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

function serial_introsort_3way!(arr::AbstractVector{T}, lo::Int64, hi::Int64, depth_limit::Int64)::Nothing where T
    while lo < hi
        span = hi - lo + 1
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
    min_parallel_span::Int64 = 1024,
    spawn_depth::Int64 = 0,
    max_spawn_depth::Int64 = 4
)::Nothing where T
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
    min_parallel_span::Int64 = 1024,
    max_spawn_depth::Int64 = 4
)::AbstractVector{T} where T
    isempty(interval_stack) && return arr

    safe_stack = is_strictly_disjoint_sorted(interval_stack) ? interval_stack : parallel_normalize_intervals(interval_stack)
    work_stack = preserve_gaps ? safe_stack : coalesce_contiguous(safe_stack)

    @threads for idx in eachindex(work_stack)
        @inbounds a, b = work_stack[idx]
        span = b - a + 1
        if span > 1
            depth_limit = 2 * (63 - leading_zeros(span))
            parallel_introsort_3way_range!(
                arr, a, b, depth_limit;
                min_parallel_span=min_parallel_span, max_spawn_depth=max_spawn_depth
            )
        end
    end

    return arr
end

# ==============================================================================
# 5. Multithreaded Odd-Even Block BubbleSort (Zero Per-Pass Heap Allocations)
# ==============================================================================
@inline function sweep_single_interval!(arr::AbstractVector{T}, start_idx::Int64, end_idx::Int64)::Bool where T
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

@inline function bridge_single_seam!(
    arr::AbstractVector{T},
    iv1::Tuple{Int64, Int64},
    iv2::Tuple{Int64, Int64};
    preserve_gaps::Bool = true
)::Bool where T
    a1, b1 = iv1
    a2, b2 = iv2
    (preserve_gaps && (b1 + 1 < a2)) && return false

    len1 = b1 - a1 + 1
    len2 = b2 - a2 + 1

    @inbounds begin
        if len1 >= 2 && len2 >= 2
            return compareQuartet!(arr, b1 - 1, b1, a2, a2 + 1)
        elseif len1 >= 2 && len2 == 1
            return compareTriad!(arr, b1 - 1, b1, a2)
        elseif len1 == 1 && len2 >= 2
            return compareTriad!(arr, b1, a2, a2 + 1)
        elseif len1 == 1 && len2 == 1 && arr[b1] > arr[a2]
            arr[b1], arr[a2] = arr[a2], arr[b1]
            return true
        end
    end
    return false
end

function multithreaded_stack_bubblesort!(
    arr::AbstractVector{T},
    interval_stack::Vector{Tuple{Int64, Int64}};
    max_passes::Int64 = length(arr),
    preserve_gaps::Bool = true
)::AbstractVector{T} where T
    isempty(interval_stack) && return arr
    safe_stack = is_strictly_disjoint_sorted(interval_stack) ? interval_stack : parallel_normalize_intervals(interval_stack)
    thread_swapped = fill(false, Threads.maxthreadid())
    n_seams = length(safe_stack) - 1

    for _ in 1:max_passes
        swapped = false

        for offset in (0, 2)
            fill!(thread_swapped, false)
            @threads for idx in eachindex(safe_stack)
                @inbounds a, b = safe_stack[idx]
                if sweep_single_interval!(arr, a + offset, b)
                    @inbounds thread_swapped[Threads.threadid()] = true
                end
            end
            swapped |= any(thread_swapped)
        end

        if n_seams >= 1
            fill!(thread_swapped, false)
            @threads :static for i in 1:2:n_seams
                @inbounds if bridge_single_seam!(arr, safe_stack[i], safe_stack[i + 1]; preserve_gaps=preserve_gaps)
                    @inbounds thread_swapped[Threads.threadid()] = true
                end
            end
            @threads :static for i in 2:2:n_seams
                @inbounds if bridge_single_seam!(arr, safe_stack[i], safe_stack[i + 1]; preserve_gaps=preserve_gaps)
                    @inbounds thread_swapped[Threads.threadid()] = true
                end
            end
            swapped |= any(thread_swapped)
        end

        !swapped && break
    end

    return arr
end

# ==============================================================================
# 6. Unified Auto-Selector (Block BubbleSort vs. 3-Way Hybrid Introsort)
# ==============================================================================
@inline function is_nearly_sorted(arr::AbstractVector{T}, lo::Int64, hi::Int64; max_inversions::Int64 = 2)::Bool where T
    span = hi - lo + 1
    span <= 1 && return true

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

function multithreaded_stack_sort!(
    arr::AbstractVector{T},
    interval_stack::Vector{Tuple{Int64, Int64}};
    preserve_gaps::Bool = true,
    small_span_cutoff::Int64 = 16,
    min_parallel_span::Int64 = 1024,
    max_spawn_depth::Int64 = 4
)::AbstractVector{T} where T
    isempty(interval_stack) && return arr

    safe_stack = is_strictly_disjoint_sorted(interval_stack) ? interval_stack : parallel_normalize_intervals(interval_stack)
    work_stack = preserve_gaps ? safe_stack : coalesce_contiguous(safe_stack)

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

end # module NovelApproach
