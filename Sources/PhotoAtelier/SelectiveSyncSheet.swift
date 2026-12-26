import PhotoCore
import SwiftUI

/// P2-K: Modal sheet for selective adjustment synchronization across multiple selected photos.
struct SelectiveSyncSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if AtelierTheme.isWorkspace { workspaceBody } else { classicBody }
    }

    private var classicBody: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("选择性同步调整参数")
                        .font(.atelier(.title, weight: .semibold))
                    Text("将当前选中的调色与精修设置同步至已选的 \(model.selectedIDs.count) 张照片，未勾选的模块将保留目标照片原有设置。")
                        .font(.atelier(.body))
                        .foregroundColor(AtelierPalette.muted)
                }
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.atelier(.title))
                        .foregroundColor(AtelierPalette.muted)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 12)

            Divider()

            // Quick Preset Bar
            HStack(spacing: 8) {
                Text("快捷模板:")
                    .font(.atelier(.body, weight: .medium))
                    .foregroundColor(AtelierPalette.muted)

                Button("全选") { model.syncOptions = .allAdjustments }
                    .buttonStyle(.bordered).controlSize(.small)
                Button("清空") { model.syncOptions = .none }
                    .buttonStyle(.bordered).controlSize(.small)
                Button("人像精修") { model.syncOptions = .portraitStudio }
                    .buttonStyle(.bordered).controlSize(.small)
                Button("风光调色") { model.syncOptions = .landscapeOutdoor }
                    .buttonStyle(.bordered).controlSize(.small)
                Button("仅色彩风格") { model.syncOptions = .colorGradingOnly }
                    .buttonStyle(.bordered).controlSize(.small)

                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.4))

            Divider()

            // Scrollable Options Grid
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 16) {

                    // Group 1: 色彩与曝光
                    GroupBox(label: Label("基础光影与色彩", systemImage: "slider.horizontal.3").font(.atelier(.heading, weight: .semibold))) {
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("基础光影 (曝光/对比度/高光/阴影/饱和度)", isOn: $model.syncOptions.basicTone)
                            Toggle("白平衡 (色温 / 色调)", isOn: $model.syncOptions.whiteBalance)
                            Toggle("色调与 RGB 曲线", isOn: $model.syncOptions.tonalCurves)
                            Toggle("8色相 HSL 微调", isOn: $model.syncOptions.hsl)
                            Toggle("色彩分级 (高光/阴影三色轮)", isOn: $model.syncOptions.colorGrading)
                            Toggle("色阶 (主通道与红/绿/蓝)", isOn: $model.syncOptions.levels)
                            Toggle("可选颜色 (9 色 CMYK)", isOn: $model.syncOptions.selectiveColor)
                            Toggle("三原色校准", isOn: $model.syncOptions.calibration)
                            Toggle("3D 风格滤镜 (LUT 与色彩空间)", isOn: $model.syncOptions.lut)
                            Toggle("色彩协调 (Color Harmony)", isOn: $model.syncOptions.colorHarmony)
                        }
                        .toggleStyle(.checkbox)
                        .font(.atelier(.body))
                        .padding(.vertical, 4)
                    }

                    // Group 2: 人像美颜与微整形
                    GroupBox(label: Label("人像美颜与微整形", systemImage: "person.crop.circle.dashed").font(.atelier(.heading, weight: .semibold))) {
                        VStack(alignment: .leading, spacing: 6) {
                            Group {
                                Toggle("基础人像精修 (中性灰/平整/祛斑/美白/亮眼/肤色统一)", isOn: $model.syncOptions.portraitRetouch)
                                Toggle("多人分人属性感知与独立精修 (男女童老分组/独立参数/肤色统一)", isOn: $model.syncOptions.multiPerson)
                                Toggle("面部骨相液化 (7种脸型预设/高颅顶/下巴/五官微整)", isOn: $model.syncOptions.facialReshape)
                                Toggle("面部五区专项祛皱与去油光 (黑眼圈/眼袋/法令纹/抬头纹/哑光)", isOn: $model.syncOptions.facialZonal)
                                Toggle("明眸眼神光与牙齿美学精修 (眼镜去反光/眼白去红血丝/6款眼神光/牙齿污渍与珐琅质光泽)", isOn: $model.syncOptions.eyeTeeth)
                                Toggle("双眼皮雕刻与卧蚕立体塑形 (4款双眼皮/去双眼皮贴反光/卧蚕高光与阴影)", isOn: $model.syncOptions.eyelidAegyoSal)
                            }
                            Group {
                                Toggle("人像妆容精修 (唇色/眉毛/腮红/眼影/眼线/美瞳/高光)", isOn: $model.syncOptions.makeup)
                                Toggle("秀发质感精修 (发缝填充/秀发光泽/柔顺/去碎发)", isOn: $model.syncOptions.hair)
                                Toggle("智能发色统一与白发消除 (去白发银丝/发色斑驳统一/7款沙龙发色)", isOn: $model.syncOptions.hairColor)
                                Toggle("智能面部唇毛与胡青消除、特征痣管理 (去唇毛/去胡青/胡茬平滑/特征痣保留与消除)", isOn: $model.syncOptions.facialHair)
                            }
                            Group {
                                Toggle("智能面部微表情与微笑唇形立体微雕 (微笑嘴角上扬/微笑宽度/唇角对称/幼态人中缩短/丰唇/唇峰珠光立体)", isOn: $model.syncOptions.expression)
                                Toggle("智能眼型微雕与眼位平衡 (开内眼角/开外眼角眼尾下至/圆润猫眼/眼位倾斜/眼距微调/中庭比例缩短/双眼对称)", isOn: $model.syncOptions.eyeShape)
                                Toggle("智能鼻部微雕与立体塑形 (鼻翼收窄/鼻头微缩/鼻梁挺拔/朝天鼻鹰钩鼻矫正/驼峰抚平/鼻长中庭平衡/3D立体高光修容)", isOn: $model.syncOptions.noseReshape)
                                Toggle("智能下颌角与下巴微雕重塑 (下颌角收窄/下巴长短翘度/精致V脸幼态圆下巴/下颌缘紧致/下巴3D立体高光修容)", isOn: $model.syncOptions.jawChinReshape)
                                Toggle("智能太阳穴/颧骨与面部外轮廓微雕 (太阳穴充盈/颧骨内推/面颊丰盈/外轮廓平滑/苹果肌提拉/3D轮廓立体光影)", isOn: $model.syncOptions.facialContour)
                                Toggle("智能眉形微雕与野生眉毛流质感 (眉尾提拉/眉毛粗细长短/双眉对称性校准/野生眉毛流质感/眉骨3D立体光影)", isOn: $model.syncOptions.eyebrowReshape)
                                Toggle("智能全脸骨相光影与面部折叠度微雕 (面部折叠度/T区立体高光/C区珍珠光泽/面颊侧影/下颌线下阴影/人中唇峰高光/修容色温)", isOn: $model.syncOptions.facialBoneContour)
                            }
                        }
                        .toggleStyle(.checkbox)
                        .font(.atelier(.body))
                        .padding(.vertical, 4)
                    }

                    // Group 3: 身体、衣物与背景
                    GroupBox(label: Label("身体、衣物与环境", systemImage: "tshirt").font(.atelier(.heading, weight: .semibold))) {
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("智能全身身形与姿态塑形 (天鹅颈/直角肩/全身瘦身/细腰/长腿增高/瘦手臂/背景保护)", isOn: $model.syncOptions.bodyReshape)
                            Toggle("智能衣物褶皱平整", isOn: $model.syncOptions.clothing)
                            Toggle("身体与手部美肤 (颈纹淡化/手背青筋/身体磨皮/肤色统一)", isOn: $model.syncOptions.bodySkin)
                            Toggle("影棚纯色背景修复 (折痕消除/污渍清理/色调统一)", isOn: $model.syncOptions.backdrop)
                            Toggle("智能天空识别与氛围置换 (湛蓝天色/晚霞/5种预设/环境光照匹配)", isOn: $model.syncOptions.skyEnhancement)
                            Toggle("智能宠物写真美化 (毛发蓬松/明眸/鼻吻/去黄净白)", isOn: $model.syncOptions.petEnhancement)
                        }
                        .toggleStyle(.checkbox)
                        .font(.atelier(.body))
                        .padding(.vertical, 4)
                    }

                    // Group 4: 镜头与特殊效果
                    GroupBox(label: Label("镜头效果与风格质感", systemImage: "camera.aperture").font(.atelier(.heading, weight: .semibold))) {
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("镜头光学 (暗角/横向色差校正)", isOn: $model.syncOptions.lensAndVignette)
                            Toggle("智能大光圈景深虚化与光斑雕刻 (4款光圈形状/高光光斑爆发/边缘防溢色)", isOn: $model.syncOptions.bokehBlur)
                            Toggle("胶片颗粒与柔光高光 (Grain & Bloom)", isOn: $model.syncOptions.creativeEffects)
                        }
                        .toggleStyle(.checkbox)
                        .font(.atelier(.body))
                        .padding(.vertical, 4)
                    }

                    // Group 5: 构图与局部笔刷 (保护性项目，默认关闭)
                    GroupBox(label: Label("局部笔迹与构图（跨图应用易错位，建议谨慎勾选）", systemImage: "exclamationmark.triangle").font(.atelier(.heading, weight: .semibold))) {
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("局部调整蒙版 (笔刷/渐变/径向蒙版)", isOn: $model.syncOptions.localMasks)
                            Toggle("瑕疵修复笔刷 (仿制/修补笔迹)", isOn: $model.syncOptions.repairBrush)
                            Toggle("几何裁剪与旋转透视 (Crop & Rotation)", isOn: $model.syncOptions.geometry)
                            Toggle("证件照背景替换与尺寸裁切", isOn: $model.syncOptions.certificatePhoto)
                        }
                        .toggleStyle(.checkbox)
                        .font(.atelier(.body))
                        .padding(.vertical, 4)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .frame(maxHeight: 460)

            Divider()

            // Footer
            HStack {
                Text("选中的参数将一次性覆盖写入目标照片，支持 Cmd+Z 一键撤销。")
                    .font(.atelier(.label))
                    .foregroundColor(AtelierPalette.muted)

                Spacer()

                Button("取消") {
                    dismiss()
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)

                Button {
                    let targets = model.selectedIDs.isEmpty ? (model.selectedID.map { [$0] } ?? []) : Array(model.selectedIDs)
                    model.syncAdjustments(
                        source: model.adjustments,
                        sourceLUT: model.selectedLUT,
                        targetIDs: targets,
                        options: model.syncOptions,
                        actionTitle: "同步调整设置"
                    )
                    dismiss()
                } label: {
                    Text("同步至已选的 \(model.selectedIDs.count) 张照片")
                        .font(.atelier(.heading, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(AtelierPalette.accent)
                .keyboardShortcut(.defaultAction)
                .disabled(model.selectedIDs.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(Color(NSColor.windowBackgroundColor))
        }
        .frame(width: 580, height: 600)
    }
}

// MARK: - New interface

extension SelectiveSyncSheet {
    private typealias Options = AdjustmentSyncOptions
    private typealias Item = (title: String, detail: String, key: WritableKeyPath<AdjustmentSyncOptions, Bool>)

    private static let groups: [(title: String, note: String?, items: [Item])] = [
        ("光线与颜色", nil, [
            ("光线", "曝光、对比度、高光、阴影、饱和度", \.basicTone), ("白平衡", "冷暖、色调", \.whiteBalance),
            ("曲线", "亮度与红绿蓝曲线", \.tonalCurves), ("分色调整", "八种颜色的色相、饱和度、亮度", \.hsl),
            ("颜色分级", "阴影、中间调、高光的色轮", \.colorGrading), ("色阶", "主通道与红绿蓝", \.levels),
            ("可选颜色", "九种颜色的油墨比例", \.selectiveColor), ("三原色校准", "红、绿、蓝原色", \.calibration),
            ("风格", "所选风格与强度", \.lut), ("色彩协调", "配色关系", \.colorHarmony)]),
        ("人像", nil, [
            ("磨皮与质感", "磨皮、平整、祛瑕疵、亮眼、肤色", \.portraitRetouch), ("多人分别精修", "每个人各自的参数", \.multiPerson),
            ("脸型", "脸型预设、颅顶、下巴与五官", \.facialReshape), ("祛皱与去油光", "黑眼圈、眼袋、法令纹、抬头纹", \.facialZonal),
            ("眼神与牙齿", "眼神光、红血丝、眼镜反光、牙齿", \.eyeTeeth), ("双眼皮与卧蚕", "双眼皮样式、卧蚕", \.eyelidAegyoSal),
            ("妆容", "唇色、眉毛、腮红、眼影、眼线、美瞳", \.makeup), ("头发", "发缝、光泽、柔顺、碎发", \.hair),
            ("发色与白发", "白发、发色统一、染发色", \.hairColor), ("胡须与痣", "唇毛、胡青、特征痣", \.facialHair),
            ("嘴唇与表情", "微笑、唇形、人中", \.expression), ("眼型", "眼角、眼距、对称", \.eyeShape),
            ("鼻子", "鼻翼、鼻头、鼻梁", \.noseReshape), ("下颌与下巴", "下颌角、下巴、下颌缘", \.jawChinReshape),
            ("太阳穴与颧骨", "太阳穴、颧骨、面颊", \.facialContour), ("眉毛", "眉尾、粗细、对称", \.eyebrowReshape),
            ("骨相光影", "高光、侧影、修容", \.facialBoneContour)]),
        ("身体与场景", nil, [
            ("身形", "颈、肩、腰、腿、手臂", \.bodyReshape), ("身体皮肤", "颈纹、手背、身体磨皮", \.bodySkin),
            ("衣物", "褶皱平整", \.clothing), ("背景修复", "影棚背景的折痕与污渍", \.backdrop),
            ("天空", "天色、晚霞、换天空", \.skyEnhancement), ("宠物", "毛发、眼睛、鼻吻", \.petEnhancement)]),
        ("镜头与质感", nil, [
            ("暗角与色差", "暗角、边缘色差", \.lensAndVignette), ("背景虚化", "光圈、光斑", \.bokehBlur),
            ("质感", "颗粒、辉光、褪色", \.creativeEffects)]),
        ("跟构图有关", "每张照片的构图不同，同步后位置可能对不上。", [
            ("局部选区", "画笔、径向、线性等选区", \.localMasks), ("修复笔迹", "修补与仿制", \.repairBrush),
            ("裁剪与旋转", "裁剪、旋转、透视", \.geometry), ("证件照", "背景与尺寸", \.certificatePhoto)])
    ]

    private var chosen: Int {
        Self.groups.flatMap(\.items).filter { model.syncOptions[keyPath: $0.key] }.count
    }

    private var others: Int {
        model.selectedIDs.filter { $0 != model.selectedID }.count
    }

    private var workspaceBody: some View {
        SheetFrame(title: "同步到另外 \(others) 张照片", size: CGSize(width: 620, height: 680)) {
            Text("以 \(model.selectedPhoto?.url.lastPathComponent ?? "当前调整") 为准")
                .font(.atelier(.label)).foregroundColor(AtelierPalette.muted).lineLimit(1).truncationMode(.middle)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    preset("全部", .allAdjustments); preset("人像", .portraitStudio)
                    preset("风光", .landscapeOutdoor); preset("只要颜色", .colorGradingOnly)
                    Spacer()
                    Button("清空") { model.syncOptions = .none }.buttonStyle(FlatButtonStyle(isQuiet: true))
                }.padding(.leading, 20).padding(.trailing, 12).padding(.bottom, 8)
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        ForEach(Self.groups, id: \.title) { group in
                            section(group.title, note: group.note, items: group.items)
                        }
                    }.padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
                }
            }
        } actions: {
            Text("没勾选的项目保持每张照片原样").font(.atelier(.label)).foregroundColor(AtelierPalette.muted)
            Spacer()
            Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("同步 \(chosen) 项") { sync() }
                .buttonStyle(FlatButtonStyle(isProminent: true)).keyboardShortcut(.defaultAction)
                .disabled(others == 0 || chosen == 0)
        }
    }

    private func sync() {
        model.syncAdjustments(source: model.adjustments, sourceLUT: model.selectedLUT,
                              targetIDs: Array(model.selectedIDs), options: model.syncOptions, actionTitle: "同步调整设置")
        dismiss()
    }

    private func preset(_ title: String, _ options: Options) -> some View {
        TileButton(title: title, isSelected: model.syncOptions == options) { model.syncOptions = options }.frame(width: 84)
    }

    private func section(_ title: String, note: String?, items: [Item]) -> some View {
        let all = items.allSatisfy { model.syncOptions[keyPath: $0.key] }
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.atelier(.heading, weight: .semibold))
                Spacer()
                Button(all ? "全不选" : "全选") { for item in items { model.syncOptions[keyPath: item.key] = !all } }
                    .buttonStyle(FlatButtonStyle(isQuiet: true)).padding(.trailing, -8)
            }
            if let note { Text(note).statusText() }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 2) {
                ForEach(items, id: \.title) { item in
                    CheckRow(title: item.title, isOn: $model.syncOptions[dynamicMember: item.key]).help(item.detail)
                }
            }
        }
    }
}

/// A tick in front of a name, for long lists of things to include.
private struct CheckRow: View {
    let title: String
    @Binding var isOn: Bool
    @State private var hovering = false

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: AtelierRadius.small)
                    .fill(isOn ? AtelierPalette.knob : hovering ? AtelierPalette.track : AtelierPalette.fillStrong)
                    .frame(width: 15, height: 15)
                    .overlay {
                        if isOn {
                            Image(systemName: "checkmark").font(.atelierIcon(.arrow, weight: .bold)).foregroundColor(.black.opacity(0.8))
                        }
                    }
                Text(title).font(.atelier(.label)).lineLimit(1)
                    .foregroundColor(isOn || hovering ? AtelierPalette.ink : AtelierPalette.muted)
                Spacer(minLength: 0)
            }.frame(height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityRepresentation { Toggle(title, isOn: $isOn) }
    }
}
