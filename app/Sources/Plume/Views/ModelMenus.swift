import SwiftUI

/// Model choices for the panel and menu bar menus: each working provider with its current models.
struct ModelMenuItems: View {
    let provider: ProviderID
    let model: String
    let choose: (ProviderID, String) -> Void
    private let store = ProviderStore.shared

    var body: some View {
        ForEach(store.menuProviders(including: provider)) { id in
            let ready = store.status(id).isReady
            Section(id.name + (ready ? "" : " · \(store.status(id).label.lowercased())")) {
                ForEach(store.menuOptions(for: id, including: id == provider ? model : nil)) { option in
                    ModelMenuItem(option: option, selected: id == provider && option.id == model) { choose(id, option.id) }
                        .disabled(!ready)
                }
            }
        }
    }
}

/// One model with a checkmark when it's in use.
struct ModelMenuItem: View {
    let option: ModelOption
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Toggle(option.menuTitle, isOn: Binding(get: { selected }, set: { _ in choose() }))
            .help(option.note)
    }
}

/// "Default · Medium", then the effort levels the model supports.
struct EffortMenuItems: View {
    let provider: ProviderID
    let model: String
    let effort: Effort?
    let choose: (Effort?) -> Void
    private let store = ProviderStore.shared

    var body: some View {
        item(nil, store.effortTitle(nil, for: provider, model: model))
        Divider()
        ForEach(store.effortLevels(for: provider, model: model)) { item($0, $0.name) }
    }

    private func item(_ value: Effort?, _ title: String) -> some View {
        Toggle(title, isOn: Binding(get: { effort == value }, set: { _ in choose(value) }))
    }
}
