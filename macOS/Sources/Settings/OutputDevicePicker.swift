import SwiftUI

/// The interface sounds are heard on: macOS's output, or one of the app's own, whatever macOS's is.
struct OutputDevicePicker: View {
    let routing: OutputRouting

    private var systemTitle: String {
        routing.systemDevice.map { "macOS Output (\($0.name))" } ?? "macOS Output"
    }

    private var chosenTitle: String { routing.chosenName ?? "Unknown Output" }

    private var isConnected: Bool { routing.devices.contains { $0.uid == routing.chosenUID } }

    var body: some View {
        MenuPicker("Output", selection: Binding { routing.chosenUID } set: { routing.choose($0) },
                   value: routing.chosenUID == nil ? systemTitle : chosenTitle) {
            Text(systemTitle).tag(String?.none)
            Divider()
            ForEach(routing.devices, id: \.uid) { device in
                Text(device.name).tag(String?.some(device.uid))
            }
            if let uid = routing.chosenUID, !isConnected {
                Text("\(chosenTitle) (not connected)").tag(String?.some(uid))
            }
        }
        .help("Where sounds are heard. “macOS Output” follows the macOS sound settings; another one is kept whatever is chosen there.")
    }
}
