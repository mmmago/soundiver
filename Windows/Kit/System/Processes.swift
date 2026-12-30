import SDPlatform
import WinSDK

public let SIGKILL: Int32 = 9
/// Ends a process at once, whatever the signal.
@discardableResult public func kill(_ process: Int32, _ signal: Int32) -> Int32 { sd_kill(process); return 0 }

/// A program that was just started gives way to all that the user waits for.
public func lowerPriority(of process: Int32) {
    guard let handle = OpenProcess(DWORD(PROCESS_SET_INFORMATION), false, DWORD(process)) else { return }
    SetPriorityClass(handle, DWORD(BELOW_NORMAL_PRIORITY_CLASS))
    CloseHandle(handle)
}
