module NovelApproach

using Base.Threads

# Type aliases for clarity and zero-allocation tuple storage
const Interval = Tuple{Int64, Int64}
const QuartetRange = Tuple{Interval, Interval}          # ((i1, i2), (i3, i4))
const TriadRange = Tuple{Interval, Interval, Interval}  # ((i1, i2), (i3, i4), (i5, i6))

# 1. Pre-compute disjoint sub-range batches
function build_range_batches(interval_stack::Vector{Vector{Int64}})
    n = length(interval_stack)
    num_quartets = n ÷ 2
    quartets = Vector{QuartetRange}(undef, num_quartets)

    @inbounds for q in 1:num_quartets
        iv1 = interval_stack[2q - 1]
        iv2 = interval_stack[2q]
        quartets[q] = ((iv1[1], iv1[2]), (iv2[1], iv2[2]))
    end

    has_triad = isodd(n) && n >= 1
    triad::TriadRange = ((0, 0), (0, 0), (0, 0))

    if has_triad
        orphan = interval_stack[end]
        if num_quartets > 0
            # Borrow the trailing sub-range from the last Quartet as the 3rd sub-range
            last_subrange = quartets[end][2]
            # Split the orphan [o1, o2] into two sub-ranges if possible, or pair last_subrange + orphan
            mid = (orphan[1] + orphan[2]) ÷ 2
            if orphan[1] <= mid < orphan[2]
                triad = (last_subrange, (orphan[1], mid), (mid + 1, orphan[2]))
            else
                # Fallback if orphan is a single element [8, 8]: borrow both sub-ranges from last Quartet
                triad = (quartets[end][1], last_subrange, (orphan[1], orphan[2]))
            end
        elseif orphan[1] < orphan[2]
            # Stack only had 1 interval total: split into 3 sub-ranges
            step = max(1, (orphan[2] - orphan[1] + 1) ÷ 3)
            m1 = min(orphan[1] + step - 1, orphan[2] - 2)
            m2 = min(m1 + step, orphan[2] - 1)
            if orphan[1] <= m1 < m2 < orphan[2]
                triad = ((orphan[1], m1), (m1 + 1, m2), (m2 + 1, orphan[2]))
            else
                has_triad = false
            end
        else
            has_triad = false
        end
    end

    return quartets, triad, has_triad
end

# 2. Sub-range comparators using zero-copy @view slices (replace bodies with Utils.jl calls)
function compareQuartet!(arr::AbstractVector, r1::UnitRange{Int64}, r2::UnitRange{Int64})
    v1 = @view arr[r1]
    v2 = @view arr[r2]
    # Your in-place Utils.jl sub-range mutation logic here
    return nothing
end

function compareTriad!(arr::AbstractVector, r1::UnitRange{Int64}, r2::UnitRange{Int64}, r3::UnitRange{Int64})
    v1 = @view arr[r1]
    v2 = @view arr[r2]
    v3 = @view arr[r3]
    # Your in-place Utils.jl sub-range mutation logic here
    return nothing
end

# 3. Adaptive serial-vs-parallel driver
function process_ranges_parallel!(
    arr::AbstractVector,
    interval_stack::Vector{Vector{Int64}};
    min_parallel_quartets::Int64 = 16
)
    quartets, triad, has_triad = build_range_batches(interval_stack)

    # Calculate total work (number of elements) alongside quartet count
    total_elements = sum(q -> (q[1][2] - q[1][1] + 1) + (q[2][2] - q[2][1] + 1), quartets; init=0)

    # Phase 1: Parallelize only if stack count OR total slice width justifies thread overhead
    if Threads.nthreads() > 1 && (length(quartets) >= min_parallel_quartets || total_elements >= 4096)
        @threads for q in eachindex(quartets)
            (a1, b1), (a2, b2) = quartets[q]
            compareQuartet!(arr, a1:b1, a2:b2)
        end
    else
        @inbounds for q in eachindex(quartets)
            (a1, b1), (a2, b2) = quartets[q]
            compareQuartet!(arr, a1:b1, a2:b2)
        end
    end

    # Phase 2: Implicit barrier guarantees Phase 1 sub-ranges are settled before Triad borrows one
    if has_triad
        (a1, b1), (a2, b2), (a3, b3) = triad
        compareTriad!(arr, a1:b1, a2:b2, a3:b3)
    end

    return arr
end

end # module
