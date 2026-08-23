import SwiftUI

/// First-run pairing: the user copies the code from the Mac helper's menu bar.
///
/// A shared secret rather than an open service, so that simply being on the same network is not
/// enough to move this phone's location.
struct PairingSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onSubmit: (String) async -> Void

    @State private var code = ""
    @State private var isSubmitting = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Pairing code", text: $code)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.system(.body, design: .monospaced))
                } header: {
                    Text("Pairing code")
                } footer: {
                    Text("Open the Location Simulator helper in your Mac's menu bar, tap Show under Pairing code, and enter it here. You only need to do this once.")
                }

                Section {
                    Button {
                        Task {
                            isSubmitting = true
                            await onSubmit(code)
                            isSubmitting = false
                            dismiss()
                        }
                    } label: {
                        HStack {
                            Text("Pair")
                            if isSubmitting {
                                Spacer()
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty || isSubmitting)
                }
            }
            .navigationTitle("Connect to Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

/// Names a place before saving it.
struct SaveLocationSheet: View {
    @Environment(\.dismiss) private var dismiss
    let suggestedName: String
    let onSave: (String) -> Void

    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                    .autocorrectionDisabled()
            }
            .navigationTitle("Save Location")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(name)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { if name.isEmpty { name = suggestedName } }
        }
    }
}
