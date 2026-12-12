# 密码本（iOS 原生版）

一个纯本地的私密记事本：首次打开设置主密码，之后每次打开都要输密码解锁。
笔记增删改、分类、置顶、搜索、一键复制、切后台自动上锁、改密码。
笔记里可以插入图片和视频附件（相册多选），解锁后才能查看，图片可全屏缩放，视频可直接播放。

**安全说明**

- 主密码经 PBKDF2-HMAC-SHA256（随机 salt，21 万次迭代）派生密钥；笔记与附件用一把独立的随机数据密钥 AES-GCM 加密，数据密钥被主密码密钥包装后保存。改密码只重新包装数据密钥，附件照常可读。
- 附件文件以密文存在 App 沙盒（文件名只是随机 id），解锁后才解密显示；视频播放用的临时明文文件在退出查看/上锁时删除。
- 密码本身不保存、不上传；没有服务器、没有云同步。
- **忘了主密码，笔记无法恢复**，没有找回功能。卸载 app 会删除全部数据。

---

## 路线 A：GitHub Actions 云端出包 + AltStore 签名安装（推荐，不需要 Mac）

### 1. 把工程放到 GitHub

1. 在 GitHub 新建一个仓库（私有即可），把本文件夹全部文件传上去
   （注意包含隐藏目录 `.github/workflows/build-ipa.yml`）。
2. 打开仓库的 **Actions** 标签页，选 **Build unsigned IPA**，点 **Run workflow**。
3. 等构建完成（几分钟），在该次运行页面底部 **Artifacts** 下载 `MimaBen-unsigned-ipa`，
   解压得到 `MimaBen-unsigned.ipa`。

> 这是**未签名**的 IPA，不能直接装，必须用你自己的 Apple ID 签名后才能装到手机上（下一步）。

### 2. 用 AltStore 以自己的 Apple ID 签名安装

准备：一台电脑（Windows 或 Mac 均可）、数据线、你的 Apple ID。

1. 电脑上安装 AltServer（官网 altstore.io 下载），Windows 还需要先装 iTunes 和 iCloud（官网版，非微软商店版）。
2. 手机用数据线连电脑，信任此电脑；电脑上打开 AltServer，菜单里选 Install AltStore → 你的手机，
   输入你的 Apple ID 和密码（只用于向苹果申请免费开发者证书）。
3. 手机上打开「设置 → 通用 → VPN 与设备管理」，信任你的开发者证书，AltStore 就能打开了。
4. 把 `MimaBen-unsigned.ipa` 传到手机（隔空投送/微信文件/网盘均可），在 AltStore 的
   **My Apps → 左上角 +** 里选中它，AltStore 会用你的 Apple ID 签名并安装。
5. 桌面上出现「密码本」图标，点开设置主密码即可。

**7 天续签说明（免费 Apple ID 的限制）**

- 免费签名有效期 **7 天**，到期 app 打不开（数据不会丢，续签后照常用）。
- 续签方法：手机和装了 AltServer 的电脑在同一 Wi-Fi 下，打开 AltStore → My Apps →
  点密码本旁边的刷新/续签；或在 AltStore 设置里开后台刷新自动续。
- 免费账号同一时间最多装 3 个侧载 app（含 AltStore 本身）。
- 如果觉得续签麻烦，付费开发者账号（99 美元/年）签名有效期为 1 年。

### 备选：Sideloadly

电脑装 Sideloadly，手机连电脑，把 IPA 拖进去，填 Apple ID 点 Start，同样是 7 天有效期，
续签要重新连电脑操作。AltStore 能 Wi-Fi 续签，更省事。

---

## 路线 B：本地 Mac + Xcode 直接装

1. 安装 Xcode 和 XcodeGen（`brew install xcodegen`）。
2. 在本文件夹执行 `xcodegen generate`，生成 `MimaBen.xcodeproj` 并打开。
3. 选中 MimaBen target → **Signing & Capabilities** → Team 选你的 Apple ID
   （Personal Team，免费即可）；如提示 Bundle ID 冲突，把
   `com.example.mimaben` 改成你自己的唯一值（project.yml 里改完重新 generate，或直接在 Xcode 里改）。
4. 手机连 Mac，顶部设备选你的手机，点运行 ▶️，app 直接装到手机上。
5. 免费 Personal Team 同样是 7 天有效期，到期连 Mac 重新运行一次即可续。

---

## 工程结构

```
project.yml                     XcodeGen 工程配置（生成 .xcodeproj）
.github/workflows/build-ipa.yml GitHub Actions 无签名构建 IPA
MimaBen/
  MimaBenApp.swift              入口；切后台自动上锁
  ContentView.swift             首次设密码 / 解锁界面
  NotesView.swift               笔记列表：搜索、分类、置顶、复制、删除、附件缩略图
  NoteEditorView.swift          新建/编辑笔记、插入图片/视频附件
  AttachmentViews.swift         附件缩略图、全屏看图、视频播放
  SettingsView.swift            改密码、上锁、安全说明
  VaultStore.swift              数据层：建本/解锁/上锁/增删改/改密码
  CryptoService.swift           PBKDF2 派生密钥 + AES-GCM 加解密 + 校验块
  Models.swift                  Note / 附件元数据 / 加密记录模型
  Assets.xcassets               图标与主题色
```

- SwiftUI，iOS 16+，零第三方依赖。
- 落盘内容只有：salt、迭代次数、密码提示、加密校验块、包装后的数据密钥、每条笔记的密文（UserDefaults），以及附件密文文件（App 沙盒）。
  明文与密钥只在解锁期间存在于内存，上锁/切后台即清除。
- 旧版本数据兼容：没有附件字段的旧笔记照常打开；旧库首次解锁时自动迁移到数据密钥结构。
