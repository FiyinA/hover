import Foundation

/// Words with their looks. Foundation has this class too, but outside of a Mac it never frees the looks of a text that is gone
/// (`CFRunArrayCreate` without a release): Hover, which draws words at each frame, took gigabytes when left open.
open class NSAttributedString {
    public typealias Key = Foundation.NSAttributedString.Key
    fileprivate struct Run { var end: Int, looks: [Key: Any] }

    public fileprivate(set) var string: String
    /// In UTF-16 units, as all the ranges.
    public fileprivate(set) var length: Int
    fileprivate var runs: [Run]

    public init(string: String = "", attributes: [Key: Any]? = nil) {
        (self.string, length) = (string, string.utf16.count)
        runs = length == 0 ? [] : [Run(end: length, looks: attributes ?? [:])]
    }
    public init(attributedString other: NSAttributedString) { (string, length, runs) = (other.string, other.length, other.runs) }
    private init(_ other: NSAttributedString, _ range: NSRange) {
        string = (other.string as NSString).substring(with: range)
        (length, runs) = (range.length, other.cut(range, to: 0))
    }
    /// The looks of a part of it, for a text where that part begins at `start`.
    fileprivate func cut(_ range: NSRange, to start: Int) -> [Run] {
        var out: [Run] = [], from = 0
        for run in runs {
            let a = max(from, range.location), b = min(run.end, range.upperBound)
            if a < b { out.append(Run(end: start + b - range.location, looks: run.looks)) }
            from = run.end
        }
        return out
    }

    public func attributes(at place: Int, effectiveRange: UnsafeMutablePointer<NSRange>?) -> [Key: Any] {
        guard let i = runs.firstIndex(where: { place < $0.end }) else { preconditionFailure("\(place) is past the end of the text") }
        let from = i == 0 ? 0 : runs[i - 1].end
        effectiveRange?.pointee = NSRange(location: from, length: runs[i].end - from)
        return runs[i].looks
    }
    public func attribute(_ name: Key, at place: Int, effectiveRange: UnsafeMutablePointer<NSRange>?) -> Any? {
        attributes(at: place, effectiveRange: effectiveRange)[name]
    }
    public func attributedSubstring(from range: NSRange) -> NSAttributedString { NSAttributedString(self, range) }
}

public final class NSMutableAttributedString: NSAttributedString {
    public func append(_ other: NSAttributedString) { replaceCharacters(in: NSRange(location: length, length: 0), with: other) }
    public func replaceCharacters(in range: NSRange, with other: NSAttributedString) {
        let end = range.location + other.length, rest = NSRange(location: range.upperBound, length: length - range.upperBound)
        let new = other.cut(NSRange(location: 0, length: other.length), to: range.location)
        runs = cut(NSRange(location: 0, length: range.location), to: 0) + new + cut(rest, to: end)
        string = (string as NSString).replacingCharacters(in: range, with: other.string)
        length = end + rest.length
    }
    public func addAttribute(_ name: Key, value: Any, range: NSRange) {
        let rest = NSRange(location: range.upperBound, length: length - range.upperBound)
        var part = cut(range, to: range.location)
        for i in part.indices { part[i].looks[name] = value }
        runs = cut(NSRange(location: 0, length: range.location), to: 0) + part + cut(rest, to: range.upperBound)
    }
}
