import Foundation

// Measurement, the same in every language harness: warm up, then time rounds
// of a fixed iteration count until the deadline, and report the fastest round.
//
// The fastest round rather than the mean: a scheduler hiccup inflates a mean
// but cannot make a round faster than the code is, so the minimum is what the
// code is capable of. Fixed rounds rather than "as many as fit" so a single
// slow call cannot be averaged away.

/// Rounds of the timed loop, and the deadline for the whole measurement.
///
/// The same 20 rounds and 500 ms as the C++ and Rust harnesses, so the three
/// can be compared with each other rather than only within themselves.
let roundIterations = 20
let measureDuration = Duration.milliseconds(500)

/// Seconds per iteration of the fastest round.
private func best(_ body: () -> Void) -> Double {
    // Warm the caches and let the branch predictors settle before timing.
    for _ in 0..<100 { body() }

    let deadline = ContinuousClock.now.advanced(by: measureDuration)
    var best = Double.infinity

    while ContinuousClock.now < deadline {
        let start = ContinuousClock.now
        for _ in 0..<roundIterations {
            body()
            blackHole(0)
        }
        let elapsed = start.duration(to: .now)
        let seconds = Double(elapsed.components.seconds)
            + Double(elapsed.components.attoseconds) / 1e18
        let perIteration = seconds / Double(roundIterations)
        if perIteration < best { best = perIteration }
    }
    return best
}

func measure(name: String, _ task: () -> Void) {
    let perIteration = best(task)
    print("\(name): \(Int(1.0 / perIteration)) ops/s")
}

/// A measurement that also states throughput per input byte.
///
/// Documents of different sizes cannot be compared in documents per second:
/// the index and the validation passes are paid per byte, the walk per field.
/// Megabytes per second is the figure that survives a change of document.
func measureThroughput(name: String, bytes: Int, _ task: () -> Void) {
    let perIteration = best(task)
    let megabytes = Double(bytes) / perIteration / 1_048_576
    print("\(name): \(Int(1.0 / perIteration)) ops/s, \(Int(megabytes)) MB/s")
}

@inline(never)
func blackHole<T: Copyable>(_ value: T) {
    _ = value
}

@inline(never)
func blackHole<T: ~Copyable>(_ value: consuming T) {
    _ = value
}

/// A section heading, so the output reads as a report rather than a list.
func report(_ title: String) {
    print("")
    print("—— \(title)")
}
