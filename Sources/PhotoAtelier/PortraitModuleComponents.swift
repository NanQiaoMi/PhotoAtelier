import AppKit
import PhotoCore
import SwiftUI

// MARK: - Portrait Card Component

/// A polished, modern card container for each portrait retouching module.
/// Features:
/// - Title & Icon
/// - Active dot indicator (golden glow when settings are non-neutral)
/// - Single-click 👁️ bypass toggle
/// - Hold-to-blink 👁️ instant visual delta comparison
/// - ⟲ Single-module reset button
struct PortraitCard<Content: View>: View {
    let module: PortraitModuleType
    @ObservedObject var model: AppModel
    let content: Content

    @State private var isHoldingBypass = false
    @State private var isCollapsed = false

    init(module: PortraitModuleType, model: AppModel, @ViewBuilder content: () -> Content) {
        self.module = module
        self.model = model
        self.content = content()
    }

    private var isActive: Bool {
        model.isPortraitModuleActive(module)
    }

    private var isBypassed: Bool {
        model.isPortraitModuleBypassed(module)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isCollapsed ? 0 : 8) {
            header
            if !isCollapsed {
                content
                    .opacity(isBypassed ? 0.35 : 1.0)
                    .allowsHitTesting(!isBypassed)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background(AtelierPalette.well)
        .clipShape(RoundedRectangle(cornerRadius: AtelierRadius.medium))
        .overlay(
            RoundedRectangle(cornerRadius: AtelierRadius.medium)
                .strokeBorder(
                    isBypassed
                        ? Color.orange.opacity(0.4)
                        : (isActive ? AtelierPalette.accent.opacity(0.35) : AtelierPalette.fill),
                    lineWidth: 1
                )
        )
        .padding(.bottom, 10)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { isCollapsed.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.atelier(.micro, weight: .bold))
                        .foregroundColor(AtelierPalette.muted)
                        .frame(width: 8)
                    Image(systemName: module.icon)
                        .font(.atelier(.label, weight: .semibold))
                        .foregroundColor(isActive ? AtelierPalette.accent : AtelierPalette.inkSoft)
                    Text(module.title)
                        .font(.atelier(.body, weight: .semibold))
                        .foregroundColor(isActive ? .white : AtelierPalette.ink)
                }
            }
            .buttonStyle(.plain)
            .help(isCollapsed ? "展开此模块" : "收起此模块")

            if isActive {
                Circle()
                    .fill(isBypassed ? Color.orange : AtelierPalette.accent)
                    .frame(width: 5, height: 5)
                    .help(isBypassed ? "已临时旁路此效果" : "当前模块已生效微调")
            }

            Spacer(minLength: 4)

            if isBypassed {
                Text("已旁路")
                    .font(.atelier(.micro, weight: .bold))
                    .foregroundColor(AtelierPalette.attention)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(Color.orange.opacity(0.18))
                    .clipShape(Capsule())
            }

            // 👁️ Bypass & Hold-to-Preview Button
            Button {
                model.togglePortraitModuleBypass(module)
            } label: {
                Image(systemName: isBypassed ? "eye.slash.fill" : "eye.fill")
                    .font(.atelier(.label))
                    .foregroundColor(
                        isBypassed
                            ? .orange
                            : (isActive ? AtelierPalette.accent : .white.opacity(0.35))
                    )
                    .padding(4)
                    .background(
                        (isBypassed || isHoldingBypass)
                            ? Color.orange.opacity(0.2)
                            : AtelierPalette.fill
                    )
                    .clipShape(RoundedRectangle(cornerRadius: AtelierRadius.small))
            }
            .buttonStyle(.plain)
            .help("点击临时停用/启用此模块效果；按住不放可瞬时比对关闭效果")
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !isHoldingBypass {
                            isHoldingBypass = true
                            model.setPortraitModuleBypass(module, bypassed: true)
                        }
                    }
                    .onEnded { _ in
                        if isHoldingBypass {
                            isHoldingBypass = false
                            model.setPortraitModuleBypass(module, bypassed: false)
                        }
                    }
            )

            // ⟲ Single-module reset button
            if isActive {
                Button {
                    model.resetPortraitModule(module)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.atelier(.caption))
                        .foregroundColor(AtelierPalette.inkSoft)
                        .padding(4)
                        .background(AtelierPalette.fill)
                        .clipShape(RoundedRectangle(cornerRadius: AtelierRadius.small))
                }
                .buttonStyle(.plain)
                .help("将当前模块恢复为中性默认值")
            }
        }
        .padding(.bottom, 8)
    }
}

// MARK: - Category Tab Bar

/// Clean, horizontal segmented pill bar for the 6 scenario categories.
struct PortraitCategoryTabBar: View {
    @Binding var selectedCategory: PortraitCategory
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(PortraitCategory.allCases) { category in
                    categoryPill(category)
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 4)
        }
    }

    private func categoryPill(_ category: PortraitCategory) -> some View {
        let isSelected = (selectedCategory == category)
        let hasActiveModules = model.hasActiveModules(in: category)
        let isBypassedInside = model.hasBypassedModules(in: category)

        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                selectedCategory = category
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: category.icon)
                    .font(.atelier(.caption))

                Text(category.title)
                    .font(.atelier(.label, weight: isSelected ? .semibold : .regular))

                if hasActiveModules {
                    Circle()
                        .fill(isBypassedInside ? Color.orange : (isSelected ? AtelierPalette.background : AtelierPalette.accent))
                        .frame(width: 4, height: 4)
                }
            }
            .foregroundColor(isSelected ? AtelierPalette.background : AtelierPalette.ink)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                isSelected
                    ? AtelierPalette.accent
                    : (hasActiveModules ? AtelierPalette.fillStrong : AtelierPalette.fill)
            )
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(
                        isSelected ? Color.clear : (hasActiveModules ? AtelierPalette.accent.opacity(0.4) : AtelierPalette.fill),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Active HUD Component

/// Interactive top banner displaying chips of currently modified portrait effects.
struct PortraitActiveHUD: View {
    @ObservedObject var model: AppModel
    @Binding var selectedCategory: PortraitCategory

    private var activeModules: [PortraitModuleType] {
        model.activePortraitModules
    }

    var body: some View {
        if !activeModules.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Text("已启用效果 (\(activeModules.count))")
                        .font(.atelier(.caption, weight: .bold))
                        .foregroundColor(AtelierPalette.accent)

                    Spacer(minLength: 0)

                    if !model.portraitBypassedModules.isEmpty {
                        Button("恢复全部旁路") {
                            model.clearAllPortraitBypasses()
                        }
                        .font(.atelier(.caption))
                        .buttonStyle(.plain)
                        .foregroundColor(AtelierPalette.attention)
                    }

                    Button("全部复位") {
                        model.resetAllPortraitAdjustments()
                    }
                    .font(.atelier(.caption))
                    .buttonStyle(.plain)
                    .foregroundColor(AtelierPalette.muted)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(activeModules) { mod in
                            chip(for: mod)
                        }
                    }
                }
            }
            .padding(8)
            .background(AtelierPalette.well)
            .clipShape(RoundedRectangle(cornerRadius: AtelierRadius.medium))
            .overlay(
                RoundedRectangle(cornerRadius: AtelierRadius.medium)
                    .strokeBorder(AtelierPalette.accent.opacity(0.25), lineWidth: 1)
            )
            .padding(.bottom, 10)
        }
    }

    private func chip(for module: PortraitModuleType) -> some View {
        let isBypassed = model.isPortraitModuleBypassed(module)

        return HStack(spacing: 3) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    selectedCategory = module.category
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: module.icon)
                        .font(.atelier(.micro))
                    Text(module.shortTitle)
                        .font(.atelier(.caption, weight: .medium))
                }
            }
            .buttonStyle(.plain)

            // Quick bypass toggle in chip
            Button {
                model.togglePortraitModuleBypass(module)
            } label: {
                Image(systemName: isBypassed ? "eye.slash.fill" : "eye.fill")
                    .font(.atelier(.micro))
                    .foregroundColor(isBypassed ? AtelierPalette.attention : AtelierPalette.accent)
            }
            .buttonStyle(.plain)
            .help(isBypassed ? "点击恢复效果" : "点击旁路此效果")
        }
        .foregroundColor(isBypassed ? AtelierPalette.attention : AtelierPalette.ink)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            isBypassed ? Color.orange.opacity(0.2) : AtelierPalette.fill
        )
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .strokeBorder(isBypassed ? Color.orange.opacity(0.5) : AtelierPalette.fillStrong, lineWidth: 1)
        )
    }
}
