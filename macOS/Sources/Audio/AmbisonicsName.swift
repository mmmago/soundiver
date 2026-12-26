import Foundation

/// Ambisonics files don't say what they are, except in their name: "Forest_AmbiX.wav", "Rain FOA.wav", "Crowd_3OA.wav", "B-Format".
enum AmbisonicsName {
    /// The order, when the name says Ambisonics and the number of channels is that of a full order (4, 9, 16…).
    static func order(in name: String, channels: Int) -> Int? {
        let order = Int(Double(channels).squareRoot()) - 1
        guard order >= 1, order <= 6, (order + 1) * (order + 1) == channels else { return nil }
        let stem = (name as NSString).deletingPathExtension.lowercased()
        let words = stem.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let named = stem.contains("ambisonic") || stem.contains("ambix") || stem.contains("b-format") || stem.contains("bformat")
            || words.contains { $0 == "foa" || $0 == "hoa" || $0 == "\(order)oa" }
        return named ? order : nil
    }
}
