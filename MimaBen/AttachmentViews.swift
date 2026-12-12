import SwiftUI
import UIKit
import AVKit

/// 附件缩略图（解锁状态下解密显示）。
/// 图片显示解密后的缩略图；视频显示占位图 + 播放图标，不解密整段视频。
struct AttachmentThumbnailView: View {
    @EnvironmentObject private var store: VaultStore
    let attachment: NoteAttachment
    var size: CGFloat = 72

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(.secondarySystemBackground))
            if attachment.kind == .image, let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: attachment.kind == .video ? "play.circle.fill" : "photo")
                    .font(.system(size: size * 0.38))
                    .foregroundStyle(.secondary)
            }
            if attachment.kind == .video {
                VStack {
                    Spacer()
                    HStack {
                        Image(systemName: "video.fill")
                            .font(.caption2)
                        Text(attachment.sizeText)
                            .font(.caption2)
                        Spacer()
                    }
                    .foregroundStyle(.white)
                    .padding(4)
                    .background(Color.black.opacity(0.45))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .task(id: attachment.id) {
            guard attachment.kind == .image, image == nil else { return }
            if let data = try? store.attachmentData(attachment) {
                image = UIImage(data: data)
            }
        }
    }
}

/// 全屏查看附件：图片可缩放看，视频用 VideoPlayer 播放。
/// 视频明文只存在于临时文件，退出查看器即删除（上锁时 store 也会兜底清理）。
struct AttachmentViewer: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let attachment: NoteAttachment

    @State private var image: UIImage?
    @State private var player: AVPlayer?
    @State private var temporaryURL: URL?
    @State private var loadFailed = false
    @State private var scale: CGFloat = 1

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if loadFailed {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.largeTitle)
                        Text("附件打开失败，可能文件已损坏")
                    }
                    .foregroundStyle(.white)
                } else if attachment.kind == .image {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .scaleEffect(scale)
                            .gesture(
                                MagnificationGesture()
                                    .onChanged { value in
                                        scale = max(1, min(value, 5))
                                    }
                                    .onEnded { _ in
                                        if scale < 1.05 { scale = 1 }
                                    }
                            )
                            .onTapGesture(count: 2) {
                                scale = scale > 1 ? 1 : 2
                            }
                    } else {
                        ProgressView().tint(.white)
                    }
                } else {
                    if let player {
                        VideoPlayer(player: player)
                            .ignoresSafeArea(edges: .bottom)
                    } else {
                        ProgressView().tint(.white)
                    }
                }
            }
            .navigationTitle(attachment.kind == .video ? "视频" : "图片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .task {
            load()
        }
        .onDisappear {
            player?.pause()
            player = nil
            if let temporaryURL {
                store.removeTemporaryPreview(temporaryURL)
            }
            temporaryURL = nil
            image = nil
        }
    }

    private func load() {
        switch attachment.kind {
        case .image:
            if let data = try? store.attachmentData(attachment),
               let decoded = UIImage(data: data) {
                image = decoded
            } else {
                loadFailed = true
            }
        case .video:
            do {
                let url = try store.makeTemporaryPreviewURL(for: attachment)
                temporaryURL = url
                let avPlayer = AVPlayer(url: url)
                player = avPlayer
                avPlayer.play()
            } catch {
                loadFailed = true
            }
        }
    }
}
