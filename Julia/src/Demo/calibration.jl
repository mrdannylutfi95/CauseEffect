using BenchmarkTools
using InteractiveUtils
using Random
using .NovelApproach

function calibrate_thresholds()
    println("=== System & Thread Info ===")
    println("CPU Threads (Sys.CPU_THREADS):     ", Sys.CPU_THREADS)
    println("Active Julia Threads (nthreads()): ", Threads.nthreads())
    println("Max Thread ID (maxthreadid()):     ", Threads.maxthreadid())
    println()

    Random.seed!(42)

    # Test 3 workload tiers to pinpoint the serial-vs-parallel crossover
    configs = [
        (label = "Small  (16 ivs, ~512 elems)",   n_ivs = 16,  w_range = 24:40),
        (label = "Medium (64 ivs, ~2,048 elems)",  n_ivs = 64,  w_range = 24:40),
        (label = "Large  (256 ivs, ~8,192 elems)", n_ivs = 256, w_range = 24:40),
    ]

    for cfg in configs
        stack = Tuple{Int64, Int64}[]
        cursor = 1
        for i in 1:cfg.n_ivs
            width = rand(cfg.w_range)
            push!(stack, (cursor, cursor + width - 1))
            cursor += width + (i % 16 == 0 ? 4 : 0)
        end
        base_arr = rand(Int64(1):Int64(100_000), stack[end][2])

        println("--- $(cfg.label) ---")
        print("  Serial:        ")
        @btime NovelApproach.multithreaded_stack_bubblesort!(
            work_arr, $stack; preserve_gaps=true, force_serial=true
        ) setup = (work_arr = copy($base_arr)) evals = 1

        print("  Multithreaded: ")
        @btime NovelApproach.multithreaded_stack_bubblesort!(
            work_arr, $stack;
            min_parallel_elements=1, min_parallel_intervals=1, min_parallel_seams=1,
            preserve_gaps=true, force_serial=false
        ) setup = (work_arr = copy($base_arr)) evals = 1
        println()
    end
end

calibrate_thresholds()
