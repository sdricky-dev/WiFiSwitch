import SwiftUI
import WiFiSwitchCore

/// A self-contained editor for a rule that does not depend on being connected to the Wi-Fi
/// right now. It is also the fallback when macOS hides the current SSID from the helper.
struct ManualRuleOverlay: View {
    let context: ManualRuleContext

    var body: some View {
        ZStack {
            Color.black.opacity(0.38)
                .ignoresSafeArea()

            ScrollView(.vertical) {
                ManualRuleCard(context: context)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(minHeight: 640, alignment: .center)
            }
            .scrollIndicators(.hidden)
        }
    }
}

struct ManualRuleCard: View {
    @EnvironmentObject private var model: AppModel
    let context: ManualRuleContext

    @ViewState private var ssid: String
    @ViewState private var selectedMode: RuleMode
    @ViewState private var ipAddress: String
    @ViewState private var subnetMask: String
    @ViewState private var router: String
    @ViewState private var isSaving = false
    @ViewState private var saveErrorMessage: String?

    init(context: ManualRuleContext) {
        self.context = context
        _ssid = ViewState(wrappedValue: context.suggestedSSID)
        _selectedMode = ViewState(wrappedValue: context.suggestedStaticConfig == nil ? .dhcp : .staticIPv4)
        _ipAddress = ViewState(wrappedValue: context.suggestedStaticConfig?.ipAddress ?? "")
        _subnetMask = ViewState(wrappedValue: context.suggestedStaticConfig?.subnetMask ?? "")
        _router = ViewState(wrappedValue: context.suggestedStaticConfig?.router ?? "")
    }

    private var normalizedSSID: String {
        ssid.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedIP: String {
        ipAddress.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedMask: String {
        subnetMask.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedRouter: String {
        router.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var staticConfig: StaticIPv4Config {
        StaticIPv4Config(ipAddress: normalizedIP, subnetMask: normalizedMask, router: normalizedRouter)
    }

    private var ssidIsValid: Bool {
        RuleValidator.isValidSSID(normalizedSSID)
    }

    private var duplicateRule: Bool {
        !normalizedSSID.isEmpty && model.rule(for: normalizedSSID) != nil
    }

    private var staticFieldsStarted: Bool {
        !normalizedIP.isEmpty || !normalizedMask.isEmpty || !normalizedRouter.isEmpty
    }

    private var staticIsInvalid: Bool {
        selectedMode == .staticIPv4 && staticFieldsStarted && !staticConfig.isValid
    }

    private var canSave: Bool {
        !isSaving && !normalizedSSID.isEmpty && ssidIsValid && !duplicateRule
            && (selectedMode == .dhcp || staticConfig.isValid)
    }

    private var prefilledWithoutSSID: Bool {
        context.suggestedSSID.isEmpty && context.suggestedStaticConfig != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header

            ssidField
            modeSection

            if selectedMode == .staticIPv4 {
                staticFields
            }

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
        .padding(16)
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
            if !isSaving { model.cancelManualRuleSheet() }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Palette.blue.opacity(0.12))
                    .frame(width: 36, height: 36)
                Image(systemName: "plus.rectangle.on.rectangle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.blue)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("手动新建 Wi‑Fi 规则")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("手动输入名称和上网方式，连接后自动执行。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var ssidField: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Wi‑Fi 名称（SSID）")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            TextField("例如：HomeNet-5G", text: $ssid)
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(
                            (duplicateRule || (!normalizedSSID.isEmpty && !ssidIsValid))
                                ? Palette.red.opacity(0.55)
                                : Color.primary.opacity(0.08),
                            lineWidth: 1
                        )
                )
                .disabled(isSaving)

            if !normalizedSSID.isEmpty && !ssidIsValid {
                Text("名称需为 1–32 字节，且不能包含换行等控制字符。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Palette.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if duplicateRule {
                Text("已存在这个 Wi‑Fi 的规则：请连接该 Wi‑Fi 后修改，或先删除原规则。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Palette.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if prefilledWithoutSSID && normalizedSSID.isEmpty {
                Text("已填入当前 IPv4 配置，请补全 Wi‑Fi 名称。名称区分大小写；首尾空格会被忽略。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("名称区分大小写；首尾空格会被忽略。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("上网方式")
                .font(.system(size: 12, weight: .semibold))

            ModeOptionRow(
                mode: .staticIPv4,
                subtitle: "填写 IP、掩码和路由器；连接时使用这组固定配置。",
                selected: selectedMode == .staticIPv4,
                disabled: isSaving
            ) {
                selectedMode = .staticIPv4
                saveErrorMessage = nil
            }

            ModeOptionRow(
                mode: .dhcp,
                subtitle: "连接时自动切回自动获取 IP（DHCP）。",
                selected: selectedMode == .dhcp,
                disabled: isSaving
            ) {
                selectedMode = .dhcp
                saveErrorMessage = nil
            }
        }
    }

    private var staticFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            ManualRuleField(label: "IPv4 地址", prompt: "例如 192.168.1.50", text: $ipAddress, monospaced: true)
                .disabled(isSaving)
            HStack(alignment: .top, spacing: 8) {
                ManualRuleField(label: "子网掩码", prompt: "例如 255.255.255.0", text: $subnetMask, monospaced: true)
                    .disabled(isSaving)
                ManualRuleField(label: "路由器", prompt: "例如 192.168.1.1", text: $router, monospaced: true)
                    .disabled(isSaving)
            }
            Text("DNS 和搜索域会在连接该 Wi‑Fi 时自动记录，并随固定规则一起恢复。")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var summaryHint: some View {
        InlineHint(
            symbol: selectedMode == .staticIPv4 ? "pin.circle.fill" : "arrow.triangle.2.circlepath.circle.fill",
            text: summaryText,
            tint: staticIsInvalid ? Palette.orange : Palette.blue
        )
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            (staticIsInvalid ? Palette.orange : Palette.blue).opacity(0.065),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
    }

    private var summaryText: String {
        if selectedMode == .staticIPv4 {
            if staticConfig.isValid {
                return "将保存固定 IP \(normalizedIP)，掩码 \(normalizedMask)，路由器 \(normalizedRouter)。"
            }
            if !staticFieldsStarted {
                return "请填写 IPv4 地址、子网掩码（如 255.255.255.0）和路由器地址。"
            }
            return "固定 IP 配置不完整或格式无效，请检查地址、子网掩码和路由器。"
        }
        if normalizedSSID.isEmpty {
            return "保存后，连接到这个 Wi‑Fi 时自动获取 IP（DHCP）。"
        }
        return "连接到「\(normalizedSSID)」时自动获取 IP（DHCP）。"
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("取消") {
                model.cancelManualRuleSheet()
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
                    Text(isSaving ? "正在保存…" : "保存规则")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .frame(minWidth: 92)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(Palette.blue)
            .keyboardShortcut(.defaultAction)
            .disabled(!canSave)
        }
    }

    private func save() {
        guard canSave else { return }
        let targetSSID = normalizedSSID
        let mode = selectedMode
        let config = mode == .staticIPv4 ? staticConfig : nil
        isSaving = true
        saveErrorMessage = nil

        Task {
            let error = await model.saveManualRule(ssid: targetSSID, mode: mode, staticConfig: config)
            isSaving = false
            if let error {
                if model.manualRuleSheet != nil {
                    saveErrorMessage = error
                }
            } else {
                model.manualRuleSheet = nil
            }
        }
    }
}

struct ManualRuleField: View {
    let label: String
    let prompt: String
    @Binding var text: String
    let monospaced: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)

            TextField(
                prompt,
                text: $text
            )
            .textFieldStyle(.plain)
            .font(
                monospaced
                    ? .system(size: 12.5, weight: .medium, design: .monospaced)
                    : .system(size: 13, weight: .medium)
            )
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
    }
}
