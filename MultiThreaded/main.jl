using .NovelApproach

println("Running on $(Threads.nthreads()) threads")

# 1. Multithreaded Spatial Fractal Step
mat = reshape(collect(Int64(1):Int64(64)), 8, 8)
NovelApproach.process_fractal_step_parallel!(
    (1:8, 1:8), mat,
    (r, a, v) -> any(x -> length(x) <= 2, r),
    0, [:sum, :mean]
)

# 2. Multithreaded 3-Way Hybrid Introsort over custom intervals
data = rand(Int64(1):Int64(500), 10_000)
stack = [(1, 2500), (2501, 5000), (5010, 7500), (7501, 10000)]
NovelApproach.multithreaded_stack_introsort!(data, stack; preserve_gaps=false)
@assert issorted(data[1:5000]) && issorted(data[5010:10000])
