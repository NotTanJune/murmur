import Foundation

/// The rows of keys on each page, as the stock iOS English (US) keyboard orders them. Rows hold
/// kinds only; `KeyboardMetrics` turns them into rectangles. The order matters twice: each array
/// is left to right, and the outer array is top to bottom.
public struct KeyboardLayout: Sendable {
    /// The four rows of a page. `showsGlobe` adds the next-keyboard key to the bottom row; iOS
    /// asks a keyboard to show it only when the user has more than one keyboard enabled (or the
    /// device has no hardware globe), so the layout cannot assume it. `field` changes the
    /// letters page's bottom row for an email, web address or web search field, as the stock
    /// keyboard does; the other pages are the same in every field.
    public static func rows(
        for page: Page, showsGlobe: Bool, field: FieldKeyboardKind = .default
    ) -> [[KeyKind]] {
        switch page {
        case .letters:
            return [
                characters("q w e r t y u i o p"),
                characters("a s d f g h j k l"),
                [.shift] + characters("z x c v b n m") + [.delete],
                bottomRow(switching: .numbers, showsGlobe: showsGlobe, field: field),
            ]
        case .numbers:
            return [
                characters("1 2 3 4 5 6 7 8 9 0"),
                characters("- / : ; ( ) $ & @ \""),
                [.pageSwitch(.symbols)] + characters(". , ? ! '") + [.delete],
                bottomRow(switching: .letters, showsGlobe: showsGlobe),
            ]
        case .numberPad:
            return [
                characters("1 2 3"),
                characters("4 5 6"),
                characters("7 8 9"),
                numberPadBottomRow(showsGlobe: showsGlobe, field: field),
            ]
        case .symbols:
            return [
                characters("[ ] { } # % ^ * + ="),
                characters("_ \\ | ~ < > ¥ £ € •"),
                [.pageSwitch(.numbers)] + characters(". , ? ! '") + [.delete],
                bottomRow(switching: .letters, showsGlobe: showsGlobe),
            ]
        }
    }

    /// The pad's bottom row: `.` (decimal fields) or the globe on the left, then `0` and delete.
    /// With neither, the left slot is empty, so the row holds two keys and `KeyboardMetrics`
    /// seats them in the middle and right columns.
    private static func numberPadBottomRow(showsGlobe: Bool, field: FieldKeyboardKind) -> [KeyKind] {
        var row: [KeyKind] = []
        if field == .decimal {
            row.append(.character("."))
        } else if showsGlobe {
            row.append(.globe)
        }
        return row + [.character("0"), .delete]
    }

    /// Character keys from a space separated list, so the rows above read like the keyboard.
    private static func characters(_ list: String) -> [KeyKind] {
        list.split(separator: " ").map { .character(String($0)) }
    }

    /// The bottom row. The first key goes back to letters (`ABC`) on the two other pages and to
    /// numbers (`123`) on letters, which is why the caller names its target. Between the emoji key
    /// and return the stock keyboard puts what the field needs most: the space bar; for an email
    /// address the space bar, `@` and `.`; for a web address `.`, `/` and `.com` with no space
    /// bar, because an address has no spaces; for a web search the space bar and `.`; for a post the
    /// space bar, `@` and `#`.
    private static func bottomRow(
        switching target: Page, showsGlobe: Bool, field: FieldKeyboardKind = .default
    ) -> [KeyKind] {
        var row: [KeyKind] = [.pageSwitch(target)]
        if showsGlobe { row.append(.globe) }
        row.append(.emoji)
        switch field {
        case .email: row.append(contentsOf: [.space] + characters("@ ."))
        case .url: row.append(contentsOf: characters(". / .com"))
        case .webSearch: row.append(contentsOf: [.space] + characters("."))
        case .social: row.append(contentsOf: [.space] + characters("@ #"))
        case .default, .number, .decimal, .phone, .numbersAndPunctuation: row.append(.space)
        }
        row.append(.return)
        return row
    }
}
