import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

struct NoteEditorView: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft: Note
    @State private var showingDeleteConfirm = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var isImporting = false
    @State private var importError: String?
    @State private var viewingAttachment: NoteAttachment?
    /// 本次编辑中新加入的附件 id：取消编辑时要清理其加密文件；
    /// 原有附件被移除则等保存时由 store 清理（取消则不删）。
    @State private var sessionAddedIDs: Set<UUID> = []
    private let isNew: Bool

    private let presetCategories = ["未分类", "账号", "银行卡", "证件", "日常", "工作", "其他"]
    private let attachmentColumns = [
        GridItem(.adaptive(minimum: 76), spacing: 10)
    ]

    init(note: Note, isNew: Bool) {
        _draft = State(initialValue: note)
        self.isNew = isNew
    }

    private var canSave: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !draft.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !draft.attachments.isEmpty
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
                    if !draft.attachments.isEmpty {
                        LazyVGrid(columns: attachmentColumns, spacing: 10) {
                            ForEach(draft.attachments) { attachment in
                                attachmentCell(attachment)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    PhotosPicker(
                        selection: $pickerItems,
                        maxSelectionCount: 10,
                        matching: .any(of: [.images, .videos])
                    ) {
                        if isImporting {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("正在加密导入…")
                            }
                        } else {
                            Label("插入图片 / 视频", systemImage: "photo.on.rectangle.angled")
                        }
                    }
                    .disabled(isImporting)
                    if let importError {
                        Text(importError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("附件")
                } footer: {
                    Text("附件加密后存在本机，解锁才能查看。原图/原视频不会被删除。")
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
                    Button("取消") {
                        discardSessionAttachments()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        store.upsert(draft)
                        sessionAddedIDs.removeAll()
                        dismiss()
                    }
                    .disabled(!canSave || isImporting)
                }
            }
            .confirmationDialog(
                "删除这条笔记？删除后无法恢复，附件也会一并删除。",
                isPresented: $showingDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("删除", role: .destructive) {
                    discardSessionAttachments()
                    store.delete(id: draft.id)
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            }
            .onChange(of: pickerItems) { items in
                guard !items.isEmpty else { return }
                Task { await importItems(items) }
            }
            .fullScreenCover(item: $viewingAttachment) { attachment in
                AttachmentViewer(attachment: attachment)
            }
        }
    }

    private func attachmentCell(_ attachment: NoteAttachment) -> some View {
        ZStack(alignment: .topTrailing) {
            Button {
                viewingAttachment = attachment
            } label: {
                AttachmentThumbnailView(attachment: attachment, size: 76)
            }
            .buttonStyle(.plain)

            Button {
                removeAttachment(attachment)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.white, Color.black.opacity(0.55))
            }
            .buttonStyle(.plain)
            .offset(x: 6, y: -6)
            .accessibilityLabel("删除附件")
        }
    }

    private func removeAttachment(_ attachment: NoteAttachment) {
        draft.attachments.removeAll { $0.id == attachment.id }
        if sessionAddedIDs.contains(attachment.id) {
            // 本次新加又删掉的，立即清理文件；原有附件等保存时再清理
            store.deleteAttachmentFile(id: attachment.id)
            sessionAddedIDs.remove(attachment.id)
        }
    }

    private func discardSessionAttachments() {
        for id in sessionAddedIDs {
            store.deleteAttachmentFile(id: id)
        }
        sessionAddedIDs.removeAll()
    }

    @MainActor
    private func importItems(_ items: [PhotosPickerItem]) async {
        isImporting = true
        importError = nil
        var failed = 0
        for item in items {
            let isVideo = item.supportedContentTypes.contains {
                $0.conforms(to: .movie) || $0.conforms(to: .video)
            }
            let kind: AttachmentKind = isVideo ? .video : .image
            let ext = item.supportedContentTypes.first?.preferredFilenameExtension
                ?? (isVideo ? "mov" : "jpg")
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    failed += 1
                    continue
                }
                let attachment = try store.addAttachment(
                    data: data, kind: kind, fileExtension: ext)
                draft.attachments.append(attachment)
                sessionAddedIDs.insert(attachment.id)
            } catch {
                failed += 1
            }
        }
        pickerItems = []
        isImporting = false
        if failed > 0 {
            importError = "有 \(failed) 个文件导入失败，其余已加入。"
        }
    }
}
