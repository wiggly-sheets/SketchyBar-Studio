import Foundation

/// The last component of a dotted key path, folded to lower case, or the
/// whole key when the path has no dot. This lives in Support so the
/// Support readers (boolean keys, font keys) do not depend on Models.
/// SketchyBarValueRules delegates here.
enum KeyPathLeaf {
    static func leaf(of keyPath: String) -> String {
        let key = keyPath.lowercased()
        return key.split(separator: ".").last.map(String.init) ?? key
    }
}
