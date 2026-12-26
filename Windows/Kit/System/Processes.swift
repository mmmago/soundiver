import SDPlatform

public let SIGKILL: Int32 = 9
/// Ends a process at once, whatever the signal.
@discardableResult public func kill(_ process: Int32, _ signal: Int32) -> Int32 { sd_kill(process); return 0 }
