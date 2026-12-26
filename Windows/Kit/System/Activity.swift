import Foundation
import WinSDK

extension ProcessInfo {
    public struct ActivityOptions: OptionSet, Sendable { public let rawValue: UInt64; public init(rawValue: UInt64) { self.rawValue = rawValue }
        public static let userInitiated = Self(rawValue: 1), idleSystemSleepDisabled = Self(rawValue: 2), background = Self(rawValue: 4)
    }
    /// The PC doesn't fall asleep until it's ended.
    public func beginActivity(options: ActivityOptions = [], reason: String) -> any NSObjectProtocol { Activity(reason) }
    public func endActivity(_ activity: any NSObjectProtocol) { (activity as? Activity)?.end() }

    private final class Activity: NSObject {
        private var request: HANDLE?
        init(_ reason: String) {
            super.init()
            var text = Array(reason.utf16) + [0]
            text.withUnsafeMutableBufferPointer { text in
                var context = REASON_CONTEXT()
                context.Version = DWORD(POWER_REQUEST_CONTEXT_VERSION)
                context.Flags = DWORD(POWER_REQUEST_CONTEXT_SIMPLE_STRING)
                context.Reason.SimpleReasonString = text.baseAddress
                request = PowerCreateRequest(&context)
            }
            if let request { _ = PowerSetRequest(request, PowerRequestSystemRequired) }
        }
        func end() {
            guard let request else { return }
            _ = PowerClearRequest(request, PowerRequestSystemRequired)
            CloseHandle(request)
            self.request = nil
        }
        deinit { end() }
    }
}
