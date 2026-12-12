import SwiftUI

struct SpyderMessengerFolderEditor: View {
    @Environment(\.dismiss) private var dismiss
    let contacts: [SpyderChatPerson]
    let onSave: ([SpyderMessengerFolder]) -> Bool
    @State private var folders: [SpyderMessengerFolder]
    @State private var selected: UUID?
    @State private var name = ""
    @State private var peers = Set<String>()
    @State private var failed = false

    init(contacts: [SpyderChatPerson], onSave: @escaping ([SpyderMessengerFolder]) -> Bool, folders: [SpyderMessengerFolder]) {
        self.contacts = contacts; self.onSave = onSave; _folders = State(initialValue: folders)
    }

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(folders) { folder in
                        Button {
                            selected = folder.id; name = folder.name; peers = folder.peers
                        } label: {
                            HStack {
                                Label(folder.name, systemImage: "folder")
                                Spacer()
                                if selected == folder.id { Image(systemName: "checkmark") }
                            }.frame(minHeight: 44)
                        }
                    }.onDelete { offsets in
                        var next = folders
                        next.remove(atOffsets: offsets)
                        if onSave(next) {
                            folders = next
                            if !next.contains(where: { $0.id == selected }) { reset() }
                        } else { failed = true }
                    }
                    Button { reset() } label: { Label("Новая папка", systemImage: "plus") }
                        .frame(minHeight: 44)
                } header: { Text("Папки на этом устройстве") }
                Section {
                    TextField("Название папки", text: $name)
                    ForEach(contacts) { person in
                        Toggle(isOn: Binding(get: { peers.contains(person.id) }, set: { value in
                            if value { peers.insert(person.id) } else { peers.remove(person.id) }
                        })) { Text(person.name) }
                    }
                    Button(selected == nil ? "Создать папку" : "Сохранить папку") { save() }
                        .disabled(cleanName.isEmpty || cleanName.count > 32 || (selected == nil && folders.count >= 20))
                        .frame(minHeight: 44)
                } footer: { Text("До 20 папок, название до 32 символов. Папки не синхронизируются между устройствами и не меняют переписки.") }
            }
            .navigationTitle("Папки чатов")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
            .alert("Не удалось сохранить папки", isPresented: $failed) { Button("Закрыть", role: .cancel) {} }
        }
        .spyderNativeSheetChrome()
    }
    private func reset() { selected = nil; name = ""; peers = [] }
    private func save() {
        var next = folders
        if let selected, let index = next.firstIndex(where: { $0.id == selected }) {
            next[index].name = cleanName; next[index].peers = peers
        } else {
            next.append(SpyderMessengerFolder(name: cleanName, peers: peers))
        }
        if onSave(next) { folders = next; reset() } else { failed = true }
    }
}
