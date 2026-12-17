import Foundation

public enum Formatting {
    /// `1.2 GB`, using file-size units like Finder.
    public static func bytes<T: BinaryInteger>(_ value: T) -> String {
        let count = Int64(clamping: value)
        if count == 0 { return "Zero KB" }
        return ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    /// `1 GB` for memory sizes, which use binary units.
    public static func memory<T: BinaryInteger>(_ value: T) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .memory)
    }
}
