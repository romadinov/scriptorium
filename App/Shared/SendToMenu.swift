import ReaderCore
import SwiftUI

/// "Send to ›" a menu of the reader's other devices; choosing one asks which folder it goes to there.
struct SendToMenu: View {
    let book: URL
    @Environment(DeviceTransfers.self) private var transfers
    @Environment(LibraryStore.self) private var library
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    var body: some View {
        Menu("Send to", systemImage: "paperplane") {
            if transfers.devices.isEmpty {
                Text("Open Scriptorium on your other devices (signed in to the same iCloud) to see them here.")
            }
            ForEach(transfers.devices) { device in
                Button(device.name, systemImage: device.systemImage) {
                    let parent = book.deletingLastPathComponent().standardizedFileURL
                    let folder = parent == library.root.standardizedFileURL ? "" : library.relativePath(parent)
                    Task {
                        await transfers.prepareSend(book, folder: folder, to: device)
                        #if os(macOS)
                        openWindow(id: "send-book")
                        #endif
                    }
                }
            }
            if KindleSender.supports(book) {
                Divider()
                SendToKindleButton(book: book)
            }
        }
    }
}

/// Where on the other device: nothing is chosen until the reader picks one of its library folders (as it last
/// reported them) or makes a new one with New Folder (inside the selected folder).
struct SendBookView: View {
    @Environment(DeviceTransfers.self) private var transfers
    @Environment(\.dismiss) private var dismiss
    @State private var selection: String?
    @State private var newFolders: [String] = []
    @State private var naming = false
    @State private var newName = ""

    var body: some View {
        if let pending = transfers.pending {
            content(pending)
        } else {
            ContentUnavailableView("Nothing to Send", systemImage: "paperplane")
        }
    }

    /// The device's folders plus the ones made here, each under its parent.
    private func allFolders(_ pending: DeviceTransfers.PendingSend) -> [String] {
        let all = Set((pending.folders ?? []) + newFolders)
        return all.sorted { a, b in
            let x = a.split(separator: "/"), y = b.split(separator: "/")
            for (p, q) in zip(x, y) where p != q { return String(p).localizedStandardCompare(String(q)) == .orderedAscending }
            return x.count < y.count
        }
    }

    private func content(_ pending: DeviceTransfers.PendingSend) -> some View {
        NavigationStack {
            List(selection: $selection) {
                Section {
                    Label("Library", systemImage: "books.vertical").tag(String?.some(""))
                    ForEach(allFolders(pending), id: \.self) { folder in
                        HStack {
                            Label((folder as NSString).lastPathComponent, systemImage: "folder")
                            if newFolders.contains(folder) {
                                Text("New").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.leading, CGFloat(folder.split(separator: "/").count - 1) * 18)
                        .tag(String?.some(folder))
                    }
                } header: {
                    Text(pending.inbox == nil ? "Folder on \(pending.device.name)" : "Folder in the iCloud Inbox")
                } footer: {
                    if selection == nil {
                        Text("Choose a folder, or make a new one with New Folder.")
                    } else if pending.inbox != nil {
                        Text("The Inbox mirrors \(pending.device.name)'s library; it imports from here into the same folder.")
                    } else if pending.folders == nil {
                        Text("\(pending.device.name) hasn't shared its folders yet — open Scriptorium there once to see them.")
                    }
                }
            }
            #if os(iOS)
            .environment(\.editMode, .constant(.active))
            #endif
            .navigationTitle("Send “\(pending.book.deletingPathExtension().lastPathComponent)”")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { transfers.pending = nil; dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("New Folder", systemImage: "folder.badge.plus") { newName = ""; naming = true }
                        .help("New folder on \(pending.device.name), inside the selected one")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") { send(pending) }.keyboardShortcut(.defaultAction)
                        .disabled(selection == nil)
                }
            }
            .alert("New Folder", isPresented: $naming) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Create") { addFolder() }
            } message: {
                Text((selection ?? "").isEmpty ? "In the library on \(pending.device.name)."
                     : "Inside “\(((selection ?? "") as NSString).lastPathComponent)” on \(pending.device.name).")
            }
        }
    }

    /// Adds the typed folder inside the selected one and selects it.
    private func addFolder() {
        let name = newName.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "-")
        guard !name.isEmpty else { return }
        let parent = selection ?? ""
        let path = parent.isEmpty ? name : parent + "/" + name
        if !newFolders.contains(path) { newFolders.append(path) }
        selection = path
    }

    private func send(_ pending: DeviceTransfers.PendingSend) {
        guard let selection else { return }
        transfers.send(pending.book, folder: selection, to: pending.device, inbox: pending.inbox)
        transfers.pending = nil
        dismiss()
    }
}
