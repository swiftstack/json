// `UniqueArray` is `~Copyable` and `Iterable`, not a `Collection`, so
// `Array(uniqueArray)` does not exist. The test models keep plain arrays, so
// they collect the elements one by one.

func collected<T: Copyable>(_ array: borrowing UniqueArray<T>) -> [T] {
    var result: [T] = []
    result.reserveCapacity(array.count)
    for element in array {
        result.append(element)
    }
    return result
}
