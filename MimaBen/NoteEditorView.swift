import SwiftUI
import UIKit

struct NoteEditorView: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft: Note
    @State private var showingDeleteConfirm = false
    private let isNew: Bool

    private let presetCategories = ["未分类", "账号", "银行卡", "证件", "日常", "工作", "其他"]

    init(note: Note, isNew: Bool) {
        _draft = State(initialValue: note)
        self.isNew = isNew
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("标题") {
                    TextField("标题", text: $draft.title)
                }

                Section("分类") {
                    TextField("分类名称", text: $draft.category)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(presetCategories, id: \.self) { category in
                                Button(category) {
                                    draft.category = category
                                }
                                .font(.subheadline)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    draft.category == category
                                        ? Color.accentColor
                                        : Color(.secondarySystemBackground)
                                )
                                .foregroundStyle(draft.category == category ? Color.white : Color.primary)
                                .clipShape(Capsule())
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section("内容") {
                    TextEditor(text: $draft.body)
                        .frame(minHeight: 180)
                    Button {
                        UIPasteboard.general.string = draft.body
                    } label: {
                        Label("复制内容", systemImage: "doc.on.doc")
                    }
                    .disabled(draft.body.isEmpty)
                }

                Section {
                    Toggle("置顶", isOn: $draft.pinned)
                }

                if !isNew {
                    Section {
                        Button(role: .destructive) {
                            showingDeleteConfirm = true
                        } label: {
                            Label("删除这条笔记", systemImage: "trash")
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "新建笔记" : "编辑笔记")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        store.upsert(draft)
                        dismiss()
                    }
                    .disabled(
                        draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            && draft.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
            }
            .confirmationDialog(
                "删除这条笔记？删除后无法恢复。",
                isPresented: $showingDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("删除", role: .destructive) {
                    store.delete(id: draft.id)
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            }
        }
    }
}
