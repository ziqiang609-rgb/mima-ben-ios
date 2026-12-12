import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: VaultStore

    var body: some View {
        Group {
            if !store.hasVault {
                SetupView()
            } else if store.isUnlocked {
                NotesView()
            } else {
                UnlockView()
            }
        }
        .animation(.easeInOut(duration: 0.2), value: store.isUnlocked)
        .animation(.easeInOut(duration: 0.2), value: store.hasVault)
    }
}

// MARK: - 首次设置主密码

struct SetupView: View {
    @EnvironmentObject private var store: VaultStore
    @State private var password = ""
    @State private var confirm = ""
    @State private var hint = ""
    @State private var acknowledged = false
    @State private var errorMessage: String?

    private var canCreate: Bool {
        password.count >= 6 && password == confirm && acknowledged
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 48))
                            .foregroundStyle(.tint)
                        Text("设置主密码")
                            .font(.title2.bold())
                        Text("笔记只保存在这台手机上，并用主密码加密。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }

                Section("主密码") {
                    SecureField("设置主密码（至少 6 位）", text: $password)
                        .textContentType(.newPassword)
                    SecureField("再输一次确认", text: $confirm)
                        .textContentType(.newPassword)
                    TextField("密码提示（可选，不要写密码本身）", text: $hint)
                }

                Section {
                    Toggle("我知道：忘了主密码，笔记无法恢复", isOn: $acknowledged)
                    if let errorMessage {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                    Button("创建密码本") {
                        do {
                            try store.createVault(
                                password: password,
                                hint: hint.trimmingCharacters(in: .whitespacesAndNewlines)
                            )
                        } catch {
                            errorMessage = "创建失败，请重试。"
                        }
                    }
                    .disabled(!canCreate)
                } footer: {
                    Text("没有找回功能，也没有云端备份。密码丢了，数据就找不回来了，请务必记住。")
                }
            }
            .navigationTitle("密码本")
        }
    }
}

// MARK: - 解锁

struct UnlockView: View {
    @EnvironmentObject private var store: VaultStore
    @State private var password = ""
    @State private var errorMessage: String?
    @State private var isWorking = false
    @FocusState private var passwordFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Spacer()
                Image(systemName: "lock.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(.tint)
                Text("密码本已上锁")
                    .font(.title2.bold())

                if !store.hint.isEmpty {
                    Text("提示：\(store.hint)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                SecureField("输入主密码", text: $password)
                    .textContentType(.password)
                    .focused($passwordFocused)
                    .padding()
                    .background(Color(.secondarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .onSubmit { attemptUnlock() }

                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                        .font(.footnote)
                }

                Button {
                    attemptUnlock()
                } label: {
                    if isWorking {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else {
                        Text("解锁")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(password.isEmpty || isWorking)

                Spacer()
                Text("忘了密码将无法恢复笔记。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding()
            .navigationTitle("密码本")
            .onAppear { passwordFocused = true }
        }
    }

    private func attemptUnlock() {
        guard !password.isEmpty, !isWorking else { return }
        isWorking = true
        errorMessage = nil
        let candidate = password
        Task {
            let ok = await store.unlock(password: candidate)
            isWorking = false
            password = ""
            if !ok {
                errorMessage = "密码不对，再试一次。"
                passwordFocused = true
            }
        }
    }
}
