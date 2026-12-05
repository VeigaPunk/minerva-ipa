/// Port of `com.minervaapk.data.Work`: one downloadable catalog result.
public struct Work: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let creator: String
    public let detail: String
    public let downloadUrl: String
    /// "epub" or "pdf".
    public let fileExtension: String

    public init(id: String, title: String, creator: String, detail: String, downloadUrl: String, fileExtension: String) {
        self.id = id
        self.title = title
        self.creator = creator
        self.detail = detail
        self.downloadUrl = downloadUrl
        self.fileExtension = fileExtension
    }
}
