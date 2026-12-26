import Foundation

extension String {
    /// As a file can be named on this system.
    var asFileName: String { replacing("/", with: "-").replacing(":", with: "-") }
}
