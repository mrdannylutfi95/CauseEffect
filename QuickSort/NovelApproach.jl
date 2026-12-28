using BenchmarkTools
using Random
using .NovelApproach

function benchmark_quicksort_vs_bubblesort()
    println("Active Julia threads: ", Threads.nthreads())
    Random.seed!(42)

    # Build a 256-interval stack (~8,192 elements) with periodic 4-index gaps every 16 intervals
    stack = Tuple{Int64, Int64}[]
    cursor = 1
    for i in 1:256
        width = rand(24:40)
        push!(stack, (cursor, cursor + width - 1))
        cursor += width + (i % 16 == 0 ? 4 : 0)
    end
    total_len = stack[end][2]

    datasets = [
        (name = "Distinct Values (1:100_000)", data = rand(Int64(1):Int64(100_000), total_len)),
        (name = "High Duplicates (1:10)",      data = rand(Int64(1):Int64(10), total_len))
    ]

    for ds in datasets
        println("\n=======================================================")
        println("Dataset: $(ds.name) | Length: $total_len | Intervals: $(length(stack))")
        println("=======================================================")

        # Verify both algorithms produce identical sorted output
        ref = NovelApproach.multithreaded_stack_bubblesort!(copy(ds.data), stack; preserve_gaps=true)
        out = NovelApproach.multithreaded_stack_quicksort!(copy(ds.data), stack; preserve_gaps=true)
        @assert ref == out "Mismatch between Block BubbleSort and 3-Way QuickSort!"

        print("  1. Block BubbleSort (Serial):          ")
        @btime NovelApproach.multithreaded_stack_bubblesort!(
            work, $stack; preserve_gaps=true, force_serial=true
        ) setup = (work = copy($(ds.data))) evals = 1

        print("  2. Block BubbleSort (Multithreaded):   ")
        @btime NovelApproach.multithreaded_stack_bubblesort!(
            work, $stack; preserve_gaps=true, force_serial=false
        ) setup = (work = copy($(ds.data))) evals = 1

        print("  3. 3-Way QuickSort  (Serial):          ")
        @btime NovelApproach.multithreaded_stack_quicksort!(
            work, $stack; preserve_gaps=true, force_serial=true
        ) setup = (work = copy($(ds.data))) evals = 1

        print("  4. 3-Way QuickSort  (Multithreaded):   ")
        @btime NovelApproach.multithreaded_stack_quicksort!(
            work, $stack; preserve_gaps=true, force_serial=false
        ) setup = (work = copy($(ds.data))) evals = 1
    end
end

benchmark_quicksort_vs_bubblesort()
