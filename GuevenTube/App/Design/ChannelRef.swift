import Foundation

struct ChannelRef: Identifiable, Hashable {
    var id: String { channelId }
    let channelId: String
    var name: String
    var avatarUrl: String?
}
