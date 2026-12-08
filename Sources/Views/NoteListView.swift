import SwiftUI

struct NoteListView: View {
    @EnvironmentObject private var store: NoteStore

    var body: some View {
        List(selection: $store.selectedNoteId) {
            if store.filteredNotes.isEmpty {
                ContentUnavailableView(
                    store.searchText.isEmpty ? "暂无笔记" : "未找到匹配笔记",
                    systemImage: store.searchText.isEmpty ? "note.text" : "magnifyingglass",
                    description: Text(store.searchText.isEmpty ? "点击右上角 + 创建你的第一篇笔记" : "试试换个关键词搜索")
                )
            } else {
                ForEach(store.filteredNotes) { note in
                    NoteRowView(note: note)
                        .tag(note.id)
                        .swipeActions(edge: .leading) {
                            Button {
                                store.togglePin(noteId: note.id)
                            } label: {
                                Label(
                                    note.isPinned ? "取消置顶" : "置顶",
                                    systemImage: note.isPinned ? "pin.slash" : "pin"
                                )
                            }
                            .tint(.orange)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                store.deleteNote(noteId: note.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                        .contextMenu {
                            Button {
                                store.togglePin(noteId: note.id)
                            } label: {
                                Label(
                                    note.isPinned ? "取消置顶" : "置顶",
                                    systemImage: note.isPinned ? "pin.slash" : "pin"
                                )
                            }

                            Menu("移动到笔记本") {
                                Button("未分类") {
                                    store.moveNote(noteId: note.id, toFolder: nil)
                                }
                                ForEach(store.folders) { folder in
                                    Button(folder.name) {
                                        store.moveNote(noteId: note.id, toFolder: folder.id)
                                    }
                                }
                            }

                            Divider()

                            Button(role: .destructive) {
                                store.deleteNote(noteId: note.id)
                            } label: {
                                Label("删除笔记", systemImage: "trash")
                            }
                        }
                }
            }
        }
        .navigationTitle(store.currentFolderTitle)
        .searchable(text: $store.searchText, prompt: "搜索标题或正文")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    store.createNote()
                } label: {
                    Label("新建笔记", systemImage: "square.and.pencil")
                }
            }
        }
    }
}

private struct NoteRowView: View {
    let note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if note.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Text(note.displayTitle)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Image(systemName: note.paperStyle.systemImage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(note.previewSnippet)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            Text(note.updatedAt, style: .relative)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }
}
