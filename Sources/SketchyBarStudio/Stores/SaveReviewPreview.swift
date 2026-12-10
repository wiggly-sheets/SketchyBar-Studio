/// What a save would write, with the text it is compared against.
struct SaveReviewPreview {
    /// The text the app holds, which is the base of the write.
    let base: String
    /// The text the save would write.
    let contents: String
    /// The notice when the file changed on disk since it was loaded.
    let notice: String?
}
