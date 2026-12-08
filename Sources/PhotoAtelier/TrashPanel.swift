import SwiftUI
import PhotoCore

/// Standalone trash sheet. It only reads AppModel state; no extra storage lives
/// on the model for this panel.
struct TrashPanel: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingEmpty = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "trash")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(AtelierPalette.accent)
                Text("回收站")
                    .font(.system(size: 13, weight: .semibold))
                Text("\(model.trashRecordCount) 条记录")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(AtelierPalette.muted)
                Spacer()
                Button("全部恢复") {
                    model.restoreFromTrash(relativePaths: model.trashedPhotos.map(\.relativePath))
                }
                .font(.system(size: 10))
                .buttonStyle(.plain)
                .foregroundColor(AtelierPalette.accent)
                .disabled(model.trashedPhotos.isEmpty)
                Button("清空") {
                    confirmingEmpty = true
                }
                .font(.system(size: 10))
                .buttonStyle(.plain)
                .foregroundColor(.red.opacity(0.9))
                .disabled(model.trashRecordCount == 0)
                Button("完成") { dismiss() }
                    .font(.system(size: 10, weight: .medium))
                    .buttonStyle(.plain)
                    .foregroundColor(AtelierPalette.muted)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Divider().background(AtelierPalette.line)

            Text("仅从资料库隐藏，原图完全保留在原目录；30 天后自动清除记录并保持隐藏。")
                .font(.system(size: 9))
                .foregroundColor(AtelierPalette.muted)
                .lineSpacing(3)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)

            if model.trashedPhotos.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "trash.slash")
                        .font(.system(size: 26, weight: .ultraLight))
                    Text("回收站是空的")
                        .font(.system(size: 11))
                    Text("在照片右键菜单中选择“移到回收站”。")
                        .font(.system(size: 9))
                }
                .foregroundColor(AtelierPalette.muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(model.trashedPhotos) { photo in
                            trashRow(photo)
                        }
                    }
                    .padding(12)
                }
            }
        }
        .frame(width: 430, height: 420)
        .background(AtelierPalette.panel)
        .onAppear { model.purgeExpiredTrashIfNeeded() }
        .alert("清空回收站？", isPresented: $confirmingEmpty) {
            Button("取消", role: .cancel) {}
            Button("清空记录", role: .destructive) { model.emptyTrash() }
        } message: {
            Text("照片将从资料库中永久隐藏，但原图仍保留在原目录，不会被删除。")
        }
    }

    private func trashRow(_ photo: PhotoItem) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.3))
                if let image = model.thumbnails[photo.id] {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 42, height: 42)
                        .clipped()
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 12))
                        .foregroundColor(AtelierPalette.muted)
                }
            }
            .frame(width: 42, height: 42)
            .clipShape(RoundedRectangle(cornerRadius: 4))

            VStack(alignment: .leading, spacing: 3) {
                Text(photo.url.deletingPathExtension().lastPathComponent)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                Text(photo.relativePath)
                    .font(.system(size: 8.5, design: .monospaced))
                    .foregroundColor(AtelierPalette.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let days = model.trashRemainingDays(for: photo) {
                Text(days <= 0 ? "即将清除" : "剩余 \(days) 天")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(days <= 2 ? .orange.opacity(0.9) : AtelierPalette.muted)
            }
            Button("恢复") {
                model.restoreFromTrash(relativePaths: [photo.relativePath])
            }
            .font(.system(size: 10))
            .buttonStyle(.bordered)
        }
        .padding(7)
        .background(AtelierPalette.raised.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .onAppear { model.loadThumbnail(photo) }
    }
}
