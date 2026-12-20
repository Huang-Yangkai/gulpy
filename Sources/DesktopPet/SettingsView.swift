import SwiftUI
import AppKit

struct SettingsView: View {
    /// Owned by `AppDelegate`, which also forwards the habit engine's state into it.
    @Bindable var viewModel: SettingsViewModel
    var onMoodChanged: ((PetState.Mood) -> Void)?
    var onPetGenerated: ((PetCharacter) -> Void)?

    init(
        viewModel: SettingsViewModel,
        onMoodChanged: ((PetState.Mood) -> Void)? = nil,
        onPetGenerated: ((PetCharacter) -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.onMoodChanged = onMoodChanged
        self.onPetGenerated = onPetGenerated
    }

    var body: some View {
        Form {
            Section("宠物资料") {
                TextField("名字", text: $viewModel.petName)
                Picker("物种", selection: $viewModel.selectedSpecies) {
                    ForEach(Species.allCases) { species in
                        Text(species.displayName).tag(species)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("生成设置") {
                Picker("卡通化模式", selection: $viewModel.cartoonizerMode) {
                    ForEach(CartoonizerMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                if viewModel.cartoonizerMode != .local {
                    TextField("云端 API Endpoint", text: $viewModel.cloudEndpointURL)
                        .textFieldStyle(.roundedBorder)
                }

                MediaPicker { url in
                    Task {
                        await viewModel.generatePet(from: url)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let image = viewModel.previewImage {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(height: 120)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                if !viewModel.statusMessage.isEmpty {
                    Text(viewModel.statusMessage)
                        .font(.caption)
                        .foregroundColor(viewModel.statusMessage.hasPrefix("生成失败") ? .red : .secondary)
                }
            }

            Section("当前心情") {
                Picker("心情", selection: $viewModel.selectedMood) {
                    ForEach(PetState.Mood.allCases) { mood in
                        Text(mood.displayName).tag(mood)
                    }
                }
                .pickerStyle(.segmented)

                Text("显示的是宠物的实时心情。手动选择只是预览，下一次状态更新时会恢复。")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section("窗口") {
                Toggle("始终置顶", isOn: $viewModel.isAlwaysOnTop)
            }
        }
        .formStyle(.grouped)
        .padding()
        .frame(minWidth: 360, minHeight: 320)
        .onAppear {
            viewModel.onMoodChanged = onMoodChanged
            viewModel.onPetGenerated = onPetGenerated
        }
        .disabled(viewModel.isProcessing)
    }
}
