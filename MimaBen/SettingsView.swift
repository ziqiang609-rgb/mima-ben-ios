import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss

    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var message: String?
    @State private var messageIsError = false

    private var canChange: Bool {
        !currentPassword.isEmpty && newPassword.count >= 6 && newPassword == confirmPassword
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("密码本") {
                    LabeledContent("笔记数量", value: "\(store.notes.count) 条")
                    if !store.hint.isEmpty {
                        LabeledContent("密码提示", value: store.hint)
                    }
                    Button {
                        dismiss()
                        store.lock()
                    } label: {
                        Label("立即上锁", systemImage: "lock.fill")
                    }
                }

                Section("修改主密码") {
                    SecureField("当前主密码", text: $currentPassword)
                        .textContentType(.password)
                    SecureField("新主密码（至少 6 位）", text: $newPassword)
                        .textContentType(.newPassword)
                    SecureField("再输一次新密码", text: $confirmPassword)
                        .textContentType(.newPassword)
                    if let message {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(messageIsError ? Color.red : Color.green)
                    }
                    Button("修改密码") {
                        changePassword()
                    }
                    .disabled(!canChange)
                }

                Section {
                    Text("笔记和图片/视频附件都在本地加密（AES-GCM）保存，密码本身不保存、不上传。切到后台会自动上锁，视频临时文件随之清除。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("忘了主密码将无法恢复笔记，也没有找回功能。卸载 app 会删除全部数据。")
                        .font(.footnote)
                        .foregroundStyle(.red)
                } header: {
                    Text("关于安全")
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func changePassword() {
        do {
            try store.changePassword(current: currentPassword, new: newPassword)
            currentPassword = ""
            newPassword = ""
            confirmPassword = ""
            message = "密码已修改，笔记和附件照常可读。"
            messageIsError = false
        } catch VaultStore.ChangePasswordError.wrongCurrentPassword {
            message = "当前主密码不对。"
            messageIsError = true
        } catch {
            message = "修改失败，请重试。"
            messageIsError = true
        }
    }
}
