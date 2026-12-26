/// The routing of an interface as it was saved when the formats were known by their number of channels: [1, matrix, 6, matrix…].
struct LegacyRouting: Decodable {
    var matrices: [ChannelFormat: RoutingMatrix] = [:]

    init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        while !container.isAtEnd {
            let width = try container.decode(Int.self), matrix = try container.decode(RoutingMatrix.self)
            if let format = ChannelFormat.guess(channels: width) { matrices[format] = matrix }
        }
    }
}
