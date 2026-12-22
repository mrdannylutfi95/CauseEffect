import Base: copy

msg = "ERROR: Unexpected Error Occured"
UnexpectedError = "UnexpectedError"
# set exception exceptionParameter to `UnexpectedError`
exceptionParameter = UnexpectedError
""" Catch an error on the `backtrace` with specified error, and display elaboration message, by default """
function writeError( msg :: String; _error= UnexpectedError :: String, elaboration :: String = ": please check then try again " )

    @error msg + elaboration + exception = (UnexpectedError, catch_backtrace())
end


""" Catch an error on the `backtrace` with specified error, and display elaboration message, by default """
function writeError(msg; _error= UnexpectedError)
    @error msg + exception = (UnexpectedError, catch_backtrace())
    #@error "Unexpected error" exception = (UnexpectedError, catch_backtrace())
end

#lvl 1
""" handleNullCount """
function handleNullCount( count :: Int64 )

    #0. Init variables
    _isNothing  = handleNull(count) #isNothing(count)
    #correctAnswer = true
    #condition = Nothing(count)
    #1. Check if condition is `Nullable`
    if _isNothing == false
        _isNothing = false #
    elseif _isNothing == true
        println("count is Nothing,setting count = 1 ...")
        #2. Set `count` to 1
        count = 1
        # turn off `_isNothing` flag
        _isNothing = false # set nulla flag to `false`
        #return count = 0
    end
    #3. Return count with _isNothing (whatever value of `count` is)
    #count, false
    count, _isNothing #  flag (`_isNothing` isa `false`) is returned with the count
end

# lvl 2
""" handles a nullable object & its count (number of occurences) """
# Helper: Accepts Int64 or Nothing and returns a concrete (Int64, Bool) tuple
@inline function handleNullCount(count::Union{Int64, Nothing}, defaultvalue::Int64 = 1)::Tuple{Int64, Bool}
    if isnothing(count)
        return defaultvalue, true
    else
        return count, false
    end
end

@inline incrementCounter(count::Int64)::Int64 = count + 1

function handleNullObject(
    count::Union{Int64, Nothing}; 
    defaultvalue::Int64 = 1, 
    exceptionParameter::Exception = ErrorException("UnexpectedError")
)::Tuple{Int64, Bool}
    
    val, _isNothing = handleNullCount(count, defaultvalue)

    if !_isNothing
        println("count has a defined value, incrementing count...")
        val = incrementCounter(val)
    elseif _isNothing
        println("count is Nothing, setting count = $defaultvalue...")
        val = defaultvalue
        _isNothing = false # Reset flag once resolved to default
    else
        throw(exceptionParameter)
    end

    return val, _isNothing
end

@inline function setCondition(_condition::Bool)::Tuple{Bool, Bool}
    condition::Bool = _condition
    correctAnswer::Bool = true
    return condition, correctAnswer
end

# Type-stable replacement: Avoids returning `nothing` in the 3rd slot so the return type is always Tuple{Int64, Int64, Bool}
@inline function isSame(lowerBound::Int64, upperBound::Int64, _length::Int64)::Tuple{Int64, Int64, Bool}
    if lowerBound == _length || upperBound == _length
        return lowerBound, upperBound, true # `true` signals boundary reached / halt
    end
    return lowerBound, upperBound, false
end

