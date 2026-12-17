import SwiftUI
import WiFiSwitchCore

// MARK: - Save rule overlay

struct SaveRuleOverlay: View {
    let context: SaveRuleContext

    var body: some View {
        ZStack {
            Color.black.opacity(0.38)
                .ignoresSafeArea()

            ScrollView(.vertical) {
                SaveRuleCard(context: context)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 20)
                    .frame(minHeight: 640, alignment: .center)
            }
            .scrollIndicators(.hidden)
        }
    }
}

struct SaveRuleCard: View {
    @EnvironmentObject private var model: AppModel
    let context: SaveRuleContext

    @ViewState private var selectedMode: RuleMode
    @ViewState private var isSaving = false
    @ViewState private var saveErrorMessage: String?

    private let config: IPv4Config?
    private let canFixStatic: Bool

    init(context: SaveRuleContext) {
        self.context = context
        self.config = context.snapshot.config
        let fixable = context.snapshot.config?.isValidForStaticBinding == true
        self.canFixStatic = fixable
        if let existing = context.existingRule {
            _selectedMode = ViewState(wrappedValue: existing.mode)
        } else {
            _selectedMode = ViewState(wrappedValue: fixable ? .staticIPv4 : .dhcp)
        }
    }

    private var ssid: String { context.snapshot.ssid ?? "" }
    private var isEditing: Bool { context.existingRule != nil }
    private var isStaticSelected: Bool { selectedMode == .staticIPv4 }
    private var staticIsUnavailable: Bool { isStaticSelected && !canFixStatic }
    private var dnsServers: [String] { context.snapshot.dnsServers }
    private var searchDomains: [String] { context.snapshot.searchDomains }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            header
            currentConfigBox
            modeSection
            summaryHint

            if let saveErrorMessage, !saveErrorMessage.isEmpty {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.top, 1)
                    Text(saveErrorMessage)
                        .font(.system(size: 11.5, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .foregroundStyle(Palette.red)
                .padding(9)
                .background(Palette.red.opacity(0.075), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Palette.red.opacity(0.18), lineWidth: 1)
                )
            }

            footer
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.28), radius: 24, x: 0, y: 10)
        .onExitCommand {
            if !isSaving { model.cancelSaveSheet() }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Palette.blue.opacity(0.12))
                    .frame(width: 36, height: 36)
                Image(systemName: isEditing ? "pencil" : "bookmark.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.blue)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(isEditing ? "修改「\(ssid)」的规则" : "为「\(ssid)」创建规则")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("以后连接到这个 Wi‑Fi 时，自动应用所选的上网方式。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var currentConfigBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("这次连接获取到的配置")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(config?.modeTitle ?? "IPv4 配置未识别")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(config?.mode.tint ?? .secondary)
                    .lineLimit(1)
            }

            HStack(spacing: 0) {
                MetricColumn(label: "IP 地址", value: config?.ipAddress ?? "—")
                sheetDivider
                MetricColumn(label: "子网掩码", value: config?.subnetMask ?? "—")
                sheetDivider
                MetricColumn(label: "路由器", value: config?.router ?? "—")
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("DNS")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .leading)
                Text(NetworkDisplay.dnsServers(dnsServers))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .minimumScaleFactor(0.75)
                    .help(NetworkDisplay.dnsServers(dnsServers))
                Spacer(minLength: 0)
            }

            if !searchDomains.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("搜索域")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .leading)
                    Text(searchDomains.joined(separator: " · "))
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(searchDomains.joined(separator: " · "))
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(11)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    private var sheetDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.09))
            .frame(width: 1, height: 28)
            .padding(.horizontal, 8)
    }

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("下次连接时")
                .font(.system(size: 12, weight: .semibold))

            ModeOptionRow(
                mode: .staticIPv4,
                subtitle: "保存这次的 IPv4、掩码、路由器、DNS 和搜索域；下次连上时恢复同一套配置，IP 保持不变。",
                selected: selectedMode == .staticIPv4,
                disabled: !canFixStatic || isSaving
            ) {
                selectedMode = .staticIPv4
                saveErrorMessage = nil
            }

            ModeOptionRow(
                mode: .dhcp,
                subtitle: "每次连上时自动切回自动获取 IP（DHCP），由路由器重新分配地址。",
                selected: selectedMode == .dhcp,
                disabled: isSaving
            ) {
                selectedMode = .dhcp
                saveErrorMessage = nil
            }
        }
    }

    private var summaryHint: some View {
        InlineHint(
            symbol: isStaticSelected ? "pin.circle.fill" : "arrow.triangle.2.circlepath.circle.fill",
            text: summaryText,
            tint: staticIsUnavailable ? Palette.orange : Palette.blue
        )
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            (staticIsUnavailable ? Palette.orange : Palette.blue).opacity(0.065),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
    }

    private var summaryText: String {
        if isStaticSelected {
            if canFixStatic, let config, let ip = config.ipAddress, let mask = config.subnetMask, let router = config.router {
                var parts = ["IP \(ip)", "掩码 \(mask)", "路由器 \(router)"]
                if !dnsServers.isEmpty { parts.append("DNS \(dnsServers.joined(separator: ", "))") }
                if !searchDomains.isEmpty { parts.append("搜索域 \(searchDomains.joined(separator: ", "))") }
                return "将保存 \(parts.joined(separator: "、"))。固定 IP 只在这个 Wi‑Fi 上生效。"
            }
            return "当前连接没有完整有效的 IPv4 配置，无法生成固定 IP 规则。请改选“自动获取 IP（DHCP）”。"
        }
        return "以后连上「\(ssid)」时自动切回 DHCP，不会影响其他 Wi‑Fi 的规则。"
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("取消") {
                model.cancelSaveSheet()
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .keyboardShortcut(.cancelAction)
            .disabled(isSaving)

            Spacer(minLength: 0)

            Button {
                save()
            } label: {
                HStack(spacing: 6) {
                    if isSaving {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(isSaving ? "正在保存…" : "保存并应用")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .frame(minWidth: 92)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(Palette.blue)
            .keyboardShortcut(.defaultAction)
            .disabled(isSaving || staticIsUnavailable)
        }
    }

    private func save() {
        guard !isSaving, !staticIsUnavailable else { return }
        let mode = selectedMode
        let targetSSID = ssid
        isSaving = true
        saveErrorMessage = nil

        Task {
            let error = await model.saveRule(ssid: targetSSID, mode: mode)
            isSaving = false
            if let error {
                // XPC failures close the overlay in AppModel (the repair screen takes over).
                if model.saveSheet != nil {
                    saveErrorMessage = error
                }
            } else {
                model.saveSheet = nil
            }
        }
    }
}

struct ModeOptionRow: View {
    let mode: RuleMode
    let subtitle: String
    let selected: Bool
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    Circle()
                        .strokeBorder(selected ? mode.tint : Color.primary.opacity(0.25), lineWidth: 1.5)
                        .frame(width: 16, height: 16)
                    if selected {
                        Circle()
                            .fill(mode.tint)
                            .frame(width: 8, height: 8)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: mode.symbolName)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(mode.tint)
                        Text(mode.title)
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .lineSpacing(1)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? mode.tint.opacity(0.07) : Color.primary.opacity(0.025))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(selected ? mode.tint.opacity(0.65) : Color.primary.opacity(0.08), lineWidth: selected ? 1.5 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .opacity(disabled ? (selected ? 0.75 : 0.48) : 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(Text(mode.title))
        .accessibilityValue(Text(selected ? "已选中" : "未选中"))
    }
}

// MARK: - Delete confirmation overlay

struct DeleteRuleOverlay: View {
    @EnvironmentObject private var model: AppModel
    let rule: WiFiRule

    var body: some View {
        ZStack {
            Color.black.opacity(0.38)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Palette.red.opacity(0.11))
                            .frame(width: 36, height: 36)
                        Image(systemName: "trash.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Palette.red)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text("删除已保存的规则？")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                        Text("「\(rule.ssid)」")
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .help(rule.ssid)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Text("只会删除这条已保存的规则，不会断开当前 Wi‑Fi，也不会改动当前网络设置。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Button("取消") {
                        model.cancelDeletion()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .keyboardShortcut(.cancelAction)
                    .disabled(model.isBusy)

                    Spacer(minLength: 0)

                    Button("删除规则", role: .destructive) {
                        model.confirmDeletion()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(Palette.red)
                    .disabled(model.isBusy)
                }
            }
            .padding(18)
            .frame(width: 340)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.28), radius: 24, x: 0, y: 10)
            .onExitCommand {
                if !model.isBusy { model.cancelDeletion() }
            }
        }
    }
}
