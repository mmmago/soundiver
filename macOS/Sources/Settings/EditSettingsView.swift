import AppKit
import SwiftUI

/// How sounds are changed: the pitch engine and the effects. Also the warnings that can be turned off.
struct EditSettingsView: View {
    @Bindable var model: AppModel
    /// Chosen outside of Soundiver's folder: whether to copy it there is being asked.
    @State private var programElsewhere: URL?
    @State private var isOfferingCopy = false
    @State private var copyError = ""
    @State private var isShowingCopyError = false

    private let folder = PitchProgramFolder()

    var body: some View {
        Form {
            Section {
                Picker(selection: $model.usesPitchProgram) {
                    Text("Apple Time Pitch").tag(false)
                    Text("Custom engine").tag(true)
                } label: {
                    Text("Pitch engine")
                    Text("Changes the pitch when “Keep length” is on. Without it, the sound plays faster or slower, like tape. Also changes the speed without the pitch (⌘ on the pitch slider).")
                }
                .pickerStyle(.radioGroup)
                Text(model.usesPitchProgram
                     ? "A command-line program renders what is heard before it plays, and what is sent to Pro Tools. A change of pitch while playing starts it again from the same place."
                     : "Built in. It works as the sound plays.")
                    .foregroundStyle(.secondary)
            }
            Section("Custom engine") {
                LabeledContent {
                    HStack {
                        Text(model.pitchProgram.executable.isEmpty ? "None" : model.pitchProgram.name)
                            .foregroundStyle(model.pitchProgram.executable.isEmpty ? .secondary : .primary)
                            .help(model.pitchProgram.executable)
                        Button("Choose…", action: chooseProgram)
                    }
                    .disabled(!model.usesPitchProgram)
                } label: {
                    Text("Program")
                    // Never disabled: its links are for those who don't have a program yet.
                    Text("Supports command-line program that changes the pitch of a WAV file, such as [Rubber Band](https://breakfastquay.com/rubberband/) (rubberband), [SoX](https://sourceforge.net/projects/sox/) (sox), or a custom one. No app or VST.")
                }
                Group {
                    if !model.pitchProgram.presets.isEmpty {
                        LabeledContent("Presets") {
                            MenuPicker("Presets", selection: $model.pitchProgram.preset, value: model.pitchProgram.preset?.name ?? "None") {
                                if model.pitchProgram.preset == nil {
                                    Text("None").tag(nil as PitchProgramPreset?)
                                }
                                ForEach(model.pitchProgram.presets) { Text($0.name).tag(Optional($0)) }
                            }
                        }
                        .help(model.pitchProgram.arguments)
                    } else if !model.pitchProgram.executable.isEmpty {
                        LabeledContent("Presets") {
                            Text("None for this program").foregroundStyle(.secondary)
                        }
                        .help("It's run with: \(model.pitchProgram.arguments)")
                    }
                    if !model.pitchProgram.executable.isEmpty {
                        Text("Can't follow the pitch line: a sound that has one goes through Apple Time Pitch.")
                            .foregroundStyle(.secondary)
                    }
                    if !model.pitchProgram.executable.isEmpty, !model.pitchProgram.followsSpeed {
                        Text("Can't change the speed: the speed change goes through Apple Time Pitch.")
                            .foregroundStyle(.secondary)
                    }
                    if !model.pitchProgram.executable.isEmpty, !model.pitchProgram.exists {
                        Label("This program can't be found.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                }
                .disabled(!model.usesPitchProgram)
            }
            if EffectPlugin.Format.offered.count > 1 {
                Section("Effects") {
                    Toggle(isOn: Bindable(model.effectCatalog).hidesDuplicates) {
                        Text("Hide duplicate plug-ins")
                        Text("In “All”, an effect installed both as VST3 and as Audio Unit is only shown as VST3. The Audio Unit is still in “AU”, and at the top of the list when it's pinned.")
                    }
                }
            }
            Section("Warnings") {
                Toggle("Ask before excluding folders from a database", isOn: $model.asksBeforeExcluding)
                Toggle("Ask before removing a database", isOn: $model.asksBeforeRemoving)
            }
        }
        .formStyle(.grouped)
        .alert("Copy “\(programElsewhere?.lastPathComponent ?? "")” to Soundiver's Programs folder?", isPresented: $isOfferingCopy, presenting: programElsewhere) { program in
            Button("Copy") { copyProgram(program) }
            Button("Use It Where It Is") { use(program) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The copy still works if the original is moved or deleted. A program that needs other files next to it has to stay where it is.")
        }
        .alert("The program couldn't be copied", isPresented: $isShowingCopyError) {
        } message: {
            Text(copyError)
        }
    }

    private func chooseProgram() {
        let panel = NSOpenPanel()
        panel.message = "Choose a program that changes the pitch of a WAV file."
        panel.prompt = "Choose"
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = true
        try? folder.create()
        panel.directoryURL = folder.url
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if folder.contains(url) {
            use(url)
        } else {
            programElsewhere = url
            isOfferingCopy = true
        }
    }

    private func copyProgram(_ program: URL) {
        do {
            use(try folder.copy(program))
        } catch {
            copyError = error.localizedDescription
            isShowingCopyError = true
        }
    }

    private func use(_ url: URL) {
        var program = model.pitchProgram
        program.choose(url.path(percentEncoded: false))
        model.pitchProgram = program
    }
}
