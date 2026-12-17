/// Compare with the last kept frame, not the last candidate. An unresolved hash breaks
/// the comparison chain; a resolved dHash of zero is valid.
nonisolated struct ExportFrameFilter {
    private static let similarityThreshold = 4
    private var previousHash: UInt64?

    mutating func shouldKeep(_ hash: UInt64?) -> Bool {
        if let hash, let previousHash, PerceptualHash.distance(previousHash, hash) <= Self.similarityThreshold {
            return false
        }
        previousHash = hash
        return true
    }
}
