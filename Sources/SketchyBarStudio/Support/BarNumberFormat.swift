import Foundation

/// The text of a number of the bar: a whole number without a fraction,
/// otherwise one decimal.
///
/// The preview and the simulation show the same number for the same width
/// or padding, so both read it from here.
func formatBarNumber(_ value: Double) -> String {
    value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
}
