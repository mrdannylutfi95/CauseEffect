using BenchmarkTools
using Random
using .NovelApproach

function run_benchmark()
    println("Active Julia threads: ", Threads.nthreads())

    # Construct a realistic stack: 256 intervals of ~32 elements each (~8,192 elements),
    # with periodic 4-element unallocated gaps every 16 intervals
    Random.seed!(42)
    stack = Tuple{Int64, Int64}[]
    cursor = 1
    for i in 1:256
        width = rand(24:40)
        push!(stack, (cursor, cursor + width - 1))
        cursor += width + (i % 16 == 0 ? 4 : 0) # Insert a 4-index gap every 16th interval
    end

    total_len = stack[end][2]
    base_arr = rand(Int64(1):Int64(100_000), total_len)

    println("Array length: $total_len | Stack intervals: $(length(stack))")

    # 1. Verify gap preservation correctness before benchmarking
    gap_test = copy(base_arr)
    gap_idx = stack[16][2] + 1 # First unallocated gap index
    sentinel = gap_test[gap_idx]
    NovelApproach.multithreaded_stack_bubblesort!(gap_test, stack; preserve_gaps=true)
    @assert gap_test[gap_idx] == sentinel "Gap index was unexpectedly modified!"

    # 2. Benchmark Single-Threaded Baseline (force_serial=true)
    print("Serial (force_serial=true):        ")
    @btime NovelApproach.multithreaded_stack_bubblesort!(
        work_arr, $stack; preserve_gaps=true, force_serial=true
    ) setup = (work_arr = copy($base_arr)) evals = 1

    # 3. Benchmark Multithreaded Execution (force_serial=false)
    print("Multithreaded ($(Threads.nthreads()) threads):      ")
    @btime NovelApproach.multithreaded_stack_bubblesort!(
        work_arr, $stack; preserve_gaps=true, force_serial=false
    ) setup = (work_arr = copy($base_arr)) evals = 1
end

run_benchmark()
