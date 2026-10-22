import SwiftUI

/// Minimal settings until milestone 4 (Settings board): the accent color.
struct SettingsView: View {
    @AppStorage(AccentOption.storageKey) private var accent: AccentOption = .green

    var body: some View {
        Form {
            Picker("强调色", selection: $accent) {
                ForEach(AccentOption.allCases) { option in
                    Label {
                        Text(option.label)
                    } icon: {
                        Image(systemName: "circle.fill").foregroundStyle(option.color)
                    }
                    .tag(option)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize()
    }
}
