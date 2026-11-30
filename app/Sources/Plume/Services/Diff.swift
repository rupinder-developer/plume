import Foundation

enum Diff {
    /// True when the rewrite only differs in whitespace, i.e. the text was already fine.
    static func isUnchanged(_ old: String, _ new: String) -> Bool {
        old.split(whereSeparator: \.isWhitespace) == new.split(whereSeparator: \.isWhitespace)
    }
}
