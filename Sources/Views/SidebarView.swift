import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var store: NoteStore
    let onExportBackup: () -> Void
    let onImportBackup: () -> Void

    @State private var isShowingNewFolderAlert = false
    @State private var newFolderName = ""

    var body: some View {
        List(selection: $store.selectedSidebarItem) {
            Section("快捷视图") {
                NavigationLink(value: SidebarItem.allNotes) {
                    Label {
                        HStack {
                            Text("全部笔记")
                            Spacer()
                            Text("\(store.notes.count)")
                                .foregroundStyle(.secondary)
                                .font(.callout)
                        }
                    } icon: {
                        Image(systemName: "tray.full")
                    }
                }

                NavigationLink(value: SidebarItem.pinned) {
                    Label {
                        HStack {
                            Text("已置顶")
                            Spacer()
                            Text("\(store.pinnedCount)")
                                .foregroundStyle(.secondary)
                                .font(.callout)
                        }
                    } icon: {
                        Image(systemName: "pin")
                            .foregroundStyle(.orange)
                    }
                }
            }

            Section("笔记本") {
                ForEach(store.folders) { folder in
                    NavigationLink(value: SidebarItem.folder(folder.id)) {
                        Label {
                            HStack {
                                Text(folder.name)
                                Spacer()
                                Text("\(store.noteCount(in: folder.id))")
                                    .foregroundStyle(.secondary)
                                    .font(.callout)
                            }
                        } icon: {
                            Image(systemName: folder.icon)
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            store.deleteFolder(folder)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("InkNote")
        .toolbar {
            ToolbarItem(placement: .bottomBar) {
                HStack {
                    Button {
                        newFolderName = ""
                        isShowingNewFolderAlert = true
                    } label: {
                        Label("新建笔记本", systemImage: "folder.badge.plus")
                    }

                    Spacer()

                    Menu {
                        Button {
                            onExportBackup()
                        } label: {
                            Label("导出全量备份 (JSON)", systemImage: "square.and.arrow.up")
                        }

                        Button {
                            onImportBackup()
                        } label: {
                            Label("从备份恢复 (JSON)", systemImage: "square.and.arrow.down")
                        }
                    } label: {
                        Image(systemName: "externaldrive.badge.icloud")
                            .help("备份与恢复")
                    }
                }
            }
        }
        .alert("新建笔记本", isPresented: $isShowingNewFolderAlert) {
            TextField("输入笔记本名称", text: $newFolderName)
            Button("取消", role: .cancel) {}
            Button("创建") {
                let folder = store.createFolder(name: newFolderName)
                store.selectedSidebarItem = .folder(folder.id)
            }
        }
    }
}
