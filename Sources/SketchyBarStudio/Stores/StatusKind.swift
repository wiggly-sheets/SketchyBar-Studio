/// How a status message should be shown.
enum StatusKind: Equatable {
    case info
    case success
    case warning
    case error
}

/// The one status the store shows: the message and how to show it.
///
/// The kind travels with the message from the place that knows what
/// happened, so no reader has to guess the severity from the words.
struct Status: Equatable {
    var message: String
    var kind: StatusKind
}
