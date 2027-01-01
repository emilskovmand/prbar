#if !canImport(ObjectiveC)
/// On macOS, what Foundation reads from a file or decodes from JSON can stay in memory until the
/// surrounding autorelease pool ends, so long loops need their own. Elsewhere it's freed right away.
func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result {
    try body()
}
#endif
