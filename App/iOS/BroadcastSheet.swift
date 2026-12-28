import ReplayKit
import SwiftUI

/// iOS only lets the user start a full-screen broadcast, through Apple's own button.
/// The broadcast extension reads the chosen device from the shared keychain.
struct BroadcastSheet: View {
    let device: Device
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                BroadcastButton()
                    .frame(width: 88, height: 88)
                    .background(.tint, in: .circle)
                Text("Tap the button, then Start Broadcast")
                    .font(.headline)
                Text("\(device.name) will be asked to accept. Everything on your screen is shared, including notifications.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .navigationTitle("Share to \(device.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.height(340)])
        .onAppear { BroadcastTarget(ip: device.ip, name: device.name).save() }
    }
}

private struct BroadcastButton: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 88, height: 88))
        picker.preferredExtension = Bundle.main.bundleIdentifier! + ".broadcast"
        picker.showsMicrophoneButton = false
        picker.tintColor = .white
        return picker
    }

    func updateUIView(_ view: RPSystemBroadcastPickerView, context: Context) {}
}
