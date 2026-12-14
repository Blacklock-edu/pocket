import Foundation

struct Video: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var channel: String = ""
    var channelId: String?
    var length: String = ""
    var meta: String = ""
    var published: Date?

    var thumb: URL { URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")! }
    var bigThumb: URL { URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")! }
    var watchURL: URL { URL(string: "https://www.youtube.com/watch?v=\(id)")! }
}

struct Channel: Codable, Hashable, Identifiable {
    var id: String
    var name: String
}

struct Chapter: Hashable {
    var title: String
    var start: Double
}

struct Comment: Identifiable, Hashable {
    let id = UUID()
    var author: String
    var text: String
    var when: String
    var likes: String
    var replies: String
    var avatar: URL?
}

struct WatchInfo {
    var title = ""
    var views = ""
    var date = ""
    var channel = ""
    var channelId: String?
    var avatar: URL?
    var subscribers = ""
    var description = ""
    var chapters: [Chapter] = []
    var related: [Video] = []
    var commentsToken: String?
    var commentCount = ""
}

struct Page {
    var videos: [Video]
    var token: String?
}

struct Stream {
    var hls: URL
    var title: String
    var author: String
    var channelId: String?
    var length: Double
    var isLive: Bool
}
