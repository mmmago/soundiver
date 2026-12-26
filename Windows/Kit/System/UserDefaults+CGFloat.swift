import Foundation

/// Windows' Foundation crashes when it's given these: it only knows Double.
extension UserDefaults {
    public func set(_ value: CGFloat, forKey key: String) { set(Double(value), forKey: key) }
    public func set(_ value: CGFloat?, forKey key: String) { if let value { set(Double(value), forKey: key) } else { removeObject(forKey: key) } }
    public func set(_ values: [CGFloat], forKey key: String) { set(values.map(Double.init), forKey: key) }
}
