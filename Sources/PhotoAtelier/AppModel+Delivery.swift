import AppKit
import PhotoCore

/// Batch export, the client page and its preview server.
extension AppModel {
    func chooseOutput() {
        let panel = NSOpenPanel()
        panel.title = "选择导出文件夹（与原图目录分开）"
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.prompt = "选择导出位置"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        outputRoot = url
    }

    func startBatch() {
        guard !batchRunning, !lutLibraryBusy, let input = inputRoot, !photos.isEmpty else { return }
        guard lutContractReady else { status = "请先确认自定义 LUT 的输入／输出空间，再开始批处理。"; return }
        if outputRoot == nil { chooseOutput() }
        guard let output = outputRoot else { return }
        closeNativeInspection()
        showStyleBrowser = false; stylePreviews.cancel()
        cancelMaskInteraction()
        // Freeze the recipe and the session culling selection before moving work
        // off the UI thread; neither ratings nor skip options are recipe data.
        let snapshot = recipe; let items = photos; let cube = selectedOption?.cube
        let selection = exportSelectionOptions
        let concurrency = ParallelBatch.effectiveConcurrency(batchConcurrency)
        let token = CancellationToken(); batchToken = token
        batchRunning = true; processed = 0; succeeded = 0; failed = 0; skipped = 0; lastManifest = nil
        batchMessages = []; currentFile = "准备导出…"; status = "批量处理中 · 使用当前统一配方"
        previewQueue.async { [weak self] in
            do {
                let summary = try BatchProcessor().run(items: items, inputRoot: input, outputRoot: output,
                                                      recipe: snapshot, lut: cube,
                                                      selection: selection,
                                                      maxConcurrency: concurrency,
                                                      cancellation: token) { event in
                    DispatchQueue.main.async { self?.consume(event) }
                }
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.batchRunning = false; self.lastManifest = summary.manifestURL
                    self.succeeded = summary.succeeded; self.failed = summary.failed
                    self.skipped = summary.skipped
                    self.status = "\(summary.cancelled ? "已取消" : "导出完成") · 成功 \(summary.succeeded) 张，跳过 \(summary.skipped) 张，失败 \(summary.failed) 张"
                    self.currentFile = ""
                }
            } catch {
                DispatchQueue.main.async { self?.batchRunning = false; self?.present(error) }
            }
        }
    }

    private func consume(_ event: BatchEvent) {
        switch event.kind {
        case .processing: currentFile = event.input?.lastPathComponent ?? ""
        case .completed: processed += 1; succeeded += 1
        case .failed: processed += 1; failed += 1
        case .skipped: processed += 1
        default: break
        }
        if !event.message.isEmpty {
            batchMessages.append(event.message)
            if batchMessages.count > 200 { batchMessages.removeFirst() }
        }
    }

    func cancelBatch() { batchToken?.cancel(); status = "正在安全停止；已完成的照片保留。" }

    // MARK: - Customer delivery page

    /// Exports the currently selected photo as a standalone offline customer
    /// delivery page (static HTML album + optional contact-sheet PDF) into a new,
    /// never-overwritten folder under a user-chosen parent directory. Rendering
    /// runs on the shared preview queue, so the UI stays responsive; the file
    /// format itself is the B3 `DeliveryGalleryWriter` (no network, metadata-free
    /// JPEGs, relative paths only).
    /// Export the customer delivery page for currently selected photos (or single selected photo).
    /// The page format itself is the B3 `DeliveryGalleryWriter` (no network, metadata-free
    /// JPEGs, relative paths only).
    func exportDeliveryPage() {
        guard !batchRunning, !deliveryPageBusy, lutContractReady,
              let delivery = exportSettings.deliveryPage else { return }

        let targetPhotos: [PhotoItem]
        if selectedIDs.count > 1 {
            targetPhotos = photos.filter { selectedIDs.contains($0.id) }
        } else if let photo = selectedPhoto {
            targetPhotos = [photo]
        } else {
            return
        }
        guard !targetPhotos.isEmpty else { return }

        // Validate before the folder picker and before any background render: an
        // invalid title/range must never create an empty "客户交付-*" folder or
        // spend time rendering a page that cannot be written.
        do {
            try delivery.validate()
        } catch {
            present(error)
            return
        }
        let panel = NSOpenPanel()
        panel.title = "选择客户交付页的导出位置（会新建独立子文件夹）"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择位置"
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        let snapshot = recipe
        let cube = selectedOption?.cube
        deliveryPageBusy = true
        status = targetPhotos.count > 1
            ? "正在生成客户交付页（共 \(targetPhotos.count) 张照片）…"
            : "正在生成客户交付页…"
        errorMessage = nil
        previewQueue.async { [weak self] in
            guard let self = self else { return }
            do {
                let token = CancellationToken()
                var deliveryPhotos: [DeliveryPhoto] = []
                for photo in targetPhotos {
                    let loaded = try PhotoLoader.load(url: photo.url,
                                                      lensCorrection: snapshot.adjustments.lensCorrection,
                                                      lensProfileID: snapshot.adjustments.lensProfileID,
                                                      lensCropFactor: snapshot.adjustments.lensCropFactor,
                                                      lensFocalLength: snapshot.adjustments.lensFocalLength)
                    let processed = try self.engine.process(loaded.image,
                                                            settings: snapshot.adjustments,
                                                            lut: cube,
                                                            initialReport: loaded.report,
                                                            outputColorSpace: snapshot.export.colorSpace,
                                                            cancellation: token)
                    var image = processed.image
                    if let watermark = snapshot.export.watermark, !watermark.isNeutral {
                        image = try WatermarkRenderer.render(on: image, canvasExtent: image.extent,
                                                            settings: watermark)
                    }
                    let stem = (photo.url.lastPathComponent as NSString).deletingPathExtension
                    deliveryPhotos.append(DeliveryPhoto(image: image, caption: stem))
                }
                var effective = delivery
                if let watermark = snapshot.export.watermark, !watermark.isNeutral {
                    // The preview file itself is watermarked; keep the notice honest.
                    effective.watermarkedPreviews = true
                }
                let directory = try Self.createDeliveryDirectory(in: parent, photos: targetPhotos)
                let result: DeliveryGalleryResult
                do {
                    result = try DeliveryGalleryWriter.write(photos: deliveryPhotos, settings: effective,
                                                             outputDirectory: directory,
                                                             context: self.engine.context)
                } catch {
                    // Never leave a partially written "客户交付-*" folder behind.
                    try? FileManager.default.removeItem(at: directory)
                    throw error
                }
                DispatchQueue.main.async {
                    self.deliveryPageBusy = false
                    self.lastDeliveryPage = result.indexHTMLURL
                    self.status = "客户交付页已生成 · \(result.indexHTMLURL.deletingLastPathComponent().lastPathComponent)"
                }
            } catch {
                DispatchQueue.main.async {
                    self.deliveryPageBusy = false
                    self.present(error)
                }
            }
        }
    }

    /// Creates a fresh `客户交付-<photo stem>` or `客户交付-精选N张` folder. Existing folders are never
    /// reused, so a delivery page can never overwrite an earlier delivery.
    private static func createDeliveryDirectory(in parent: URL, photos: [PhotoItem]) throws -> URL {
        let base: String
        if photos.count == 1, let first = photos.first {
            let stem = (first.url.lastPathComponent as NSString).deletingPathExtension
            base = "客户交付-\(stem.isEmpty ? "照片" : stem)"
        } else {
            base = "客户交付-精选\(photos.count)张"
        }
        for index in 1...10_000 {
            let name = index == 1 ? base : "\(base)-\(index)"
            let candidate = parent.appendingPathComponent(name, isDirectory: true)
            if FileManager.default.fileExists(atPath: candidate.path) { continue }
            do {
                try FileManager.default.createDirectory(at: candidate, withIntermediateDirectories: false)
                return candidate
            } catch {
                throw AtelierError.imageWrite("无法创建客户交付页目录：\(error.localizedDescription)")
            }
        }
        throw AtelierError.imageWrite("无法找到未占用的客户交付页目录名")
    }

    // MARK: - Delivery Preview Server (P1-E)

    func startDeliveryServer(for directory: URL? = nil) {
        let targetDir = directory ?? lastDeliveryPage?.deletingLastPathComponent()
        guard let folder = targetDir else {
            status = "请先生成或选择客户交付页文件夹再启动预览服务。"
            return
        }
        do {
            try deliveryServer.start(directory: folder)
            deliveryServerRunning = deliveryServer.isRunning
            deliveryServerLocalURL = deliveryServer.localURL?.absoluteString
            deliveryServerLANURL = deliveryServer.lanURL?.absoluteString
            let lanNotice = deliveryServerLANURL.map { " · 手机局域网: \($0)" } ?? ""
            status = "本地交付服务已启动 · 本机: \(deliveryServerLocalURL ?? "")\(lanNotice)"
        } catch {
            deliveryServerRunning = false
            deliveryServerLocalURL = nil
            deliveryServerLANURL = nil
            present(error)
        }
    }

    func stopDeliveryServer() {
        if deliveryServer.isRunning {
            deliveryServer.stop()
            deliveryServerRunning = false
            deliveryServerLocalURL = nil
            deliveryServerLANURL = nil
            status = "本地交付预览服务已停止。"
        }
    }

    func toggleDeliveryServer() {
        if deliveryServer.isRunning {
            stopDeliveryServer()
        } else {
            startDeliveryServer()
        }
    }

    func revealOutput() {
        guard let root = outputRoot else { return }
        NSWorkspace.shared.open(root)
    }
}
