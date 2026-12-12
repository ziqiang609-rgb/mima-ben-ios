import SwiftUI
import UIKit

struct NotesView: View {
    @EnvironmentObject private var store: VaultStore
    @State private var searchText = ""
    @State private var selectedCategory: String? // nil = 全部
    @State private var editingNote: Note?
    @State private var showingSettings = false
    @State private var copiedNoteID: UUID?

    private var visibleNotes: [Note] {
        store.sortedNotes.filter { note in
            let categoryOK = selectedCategory == nil || note.category == selectedCategory
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let searchOK = query.isEmpty
                || note.title.localizedCaseInsensitiveContains(query)
                || note.body.localizedCaseInsensitiveContains(query)
                || note.category.localizedCaseInsensitiveContains(query)
            return categoryOK && searchOK
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !store.categories.isEmpty {
                    categoryBar
                }
                list
            }
            .navigationTitle("密码本")
            .searchable(text: $searchText, prompt: "搜索笔记")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        store.lock()
                    } label: {
                        Label("上锁", systemImage: "lock.fill")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showingSettings = true
                    } label: {
                        Label("设置", systemImage: "gearshape")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        editingNote = Note(category: selectedCategory ?? "未分类")
                    } label: {
                        Label("新建", systemImage: "square.and.pencil")
                    }
                }
            }
            .sheet(item: $editingNote) { note in
                NoteEditorView(note: note, isNew: !store.notes.contains { $0.id == note.id })
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
        }
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryChip(title: "全部", isSelected: selectedCategory == nil) {
                    selectedCategory = nil
                }
                ForEach(store.categories, id: \.self) { category in
                    categoryChip(title: category, isSelected: selectedCategory == category) {
                        selectedCategory = category
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    private func categoryChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isSelected ? Color.accentColor : Color(.secondarySystemBackground))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var list: some View {
        if visibleNotes.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: store.notes.isEmpty ? "note.text" : "magnifyingglass")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                Text(store.notes.isEmpty ? "还没有笔记，点右上角新建" : "没有找到匹配的笔记")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(visibleNotes) { note in
                    Button {
                        editingNote = note
                    } label: {
                        noteRow(note)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        Button {
                            store.togglePin(id: note.id)
                        } label: {
                            Label(note.pinned ? "取消置顶" : "置顶",
                                  systemImage: note.pinned ? "pin.slash" : "pin")
                        }
                        .tint(.orange)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            store.delete(id: note.id)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                        Button {
                            copy(note)
                        } label: {
                            Label("复制", systemImage: "doc.on.doc")
                        }
                        .tint(.blue)
                    }
                    .contextMenu {
                        Button {
                            copy(note)
                        } label: {
                            Label("复制内容", systemImage: "doc.on.doc")
                        }
                        Button {
                            store.togglePin(id: note.id)
                        } label: {
                            Label(note.pinned ? "取消置顶" : "置顶",
                                  systemImage: note.pinned ? "pin.slash" : "pin")
                        }
                        Button(role: .destructive) {
                            store.delete(id: note.id)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    private func noteRow(_ note: Note) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if let first = note.attachments.first {
                AttachmentThumbnailView(attachment: first, size: 52)
            }
            VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if note.pinned {
                    Image(systemName: "pin.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Text(note.displayTitle)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                if copiedNoteID == note.id {
                    Text("已复制")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }
            if !note.body.isEmpty {
                Text(note.body)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            HStack(spacing: 8) {
                Text(note.category)
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color(.tertiarySystemBackground))
                    .clipShape(Capsule())
                Text(note.updatedAt, style: .date)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !note.attachments.isEmpty {
                    Label("\(note.attachments.count)", systemImage: "paperclip")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private func copy(_ note: Note) {
        UIPasteboard.general.string = note.body.isEmpty ? note.title : note.body
        copiedNoteID = note.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if copiedNoteID == note.id {
                copiedNoteID = nil
            }
        }
    }
}
