import AppKit
import CoreLocation
import SwiftUI
import WiFiSwitchCore

// MARK: - Root

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ZStack {
            AppBackground()

            VStack(spacing: 0) {
                BrandHeader(phase: model.phase)
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let toast = model.toast {
                VStack(spacing: 0) {
                    ToastBanner(toast: toast, onDismiss: { model.dismissToast() })
                        .padding(.horizontal, 16)
                        .padding(.top, 64)
                    Spacer(minLength: 0)
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(2)
            }

            // Sheets and alerts are deliberately avoided: a .transient NSPopover can close
            // when focus moves to a separate window. All editors and confirmations live in
            // this ZStack.
            if let context = model.manualRuleSheet {
                ManualRuleOverlay(context: context)
                    .transition(.opacity)
                    .zIndex(3)
            } else if let context = model.saveSheet {
                SaveRuleOverlay(context: context)
                    .transition(.opacity)
                    .zIndex(3)
            } else if let rule = model.pendingDeletion {
                DeleteRuleOverlay(rule: rule)
                    .transition(.opacity)
                    .zIndex(3)
            }
        }
        .frame(width: 420, height: 640)
        .tint(Palette.blue)
        .animation(.easeInOut(duration: 0.18), value: model.toast)
        .animation(.easeInOut(duration: 0.18), value: model.manualRuleSheet?.id)
        .animation(.easeInOut(duration: 0.18), value: model.saveSheet?.id)
        .animation(.easeInOut(duration: 0.18), value: model.pendingDeletion?.ssid)
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .checking:
            LoadingStateView(text: "正在检查后台助手…")
        case .notInstalled:
            SetupView()
        case .unreachable(let message):
            UnreachableView(errorMessage: message)
        case .connected:
            if let status = model.status {
                DashboardView(status: status)
            } else {
                LoadingStateView(text: "正在读取当前网络…")
            }
        }
    }
}

// MARK: - Chrome

struct BrandHeader: View {
    let phase: AppPhase

    var body: some View {
        HStack(spacing: 11) {
            // Use the real app icon so the in-app mark always matches the Dock/Finder icon.
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 38, height: 38)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text("WiFiSwitch")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                Text("Wi‑Fi 规则助手")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                Circle()
                    .fill(phase.statusColor)
                    .frame(width: 6, height: 6)
                Text(phase.statusTitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(phase == .connected ? Palette.green : Color.secondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.055), in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityLabel("后台状态：\(phase.statusTitle)")
        }
        .padding(.horizontal, 16)
        .padding(.top, 13)
        .padding(.bottom, 11)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.35))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(height: 1)
        }
    }
}

struct ToastBanner: View {
    let toast: ToastMessage
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: toast.kind.symbolName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(toast.kind.color)
                .padding(.top, 1)
            Text(toast.text)
                .font(.system(size: 12, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(toast.kind.color.opacity(0.25), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.14), radius: 12, x: 0, y: 5)
    }
}

struct LoadingStateView: View {
    let text: String

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct InlineHint: View {
    let symbol: String
    let text: String
    var tint: Color = Palette.blue

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 14)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Onboarding

struct SetupView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 112, height: 112)
                .accessibilityHidden(true)

            Text("让 Wi‑Fi 自动记住上网方式")
                .font(.system(size: 21, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
                .padding(.top, 13)

            Text("连接一次，记住 DHCP 或固定 IP。\n下次连到同一个 Wi‑Fi，自动切换。")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 11) {
                SetupStepRow(number: 1, symbol: "terminal.fill", title: "安装后台助手", detail: "点击下方按钮，在终端中输入管理员密码，一次即可完成。")
                SetupStepRow(number: 2, symbol: "wifi", title: "连接一次 Wi‑Fi", detail: "首次读取 Wi‑Fi 名称需允许定位权限；然后连接目标 Wi‑Fi。")
                SetupStepRow(number: 3, symbol: "bookmark.fill", title: "保存规则", detail: "选择“自动获取 IP”或“固定当前 IP”，以后按规则自动执行。")
            }
            .padding(.top, 15)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.blue)
                    .padding(.top, 1)
                Text("请保持 WiFiSwitch 在菜单栏运行：它负责读取 Wi‑Fi 名称，后台助手负责自动切换。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Palette.blue.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.top, 13)

            Button {
                model.openInstaller(.install)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "lock.shield.fill")
                    Text("安装后台助手")
                }
                .font(.system(size: 13.5, weight: .semibold))
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(Palette.blue)
            .padding(.top, 13)

            Button("我已完成安装，重新检查") {
                model.refreshNow()
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .padding(.top, 8)

            Text("需要管理员密码；所有规则只保存在这台 Mac 上，不会上传。")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 7)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }
}

struct SetupStepRow: View {
    let number: Int
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            ZStack {
                Circle()
                    .fill(Palette.blue.opacity(0.11))
                    .frame(width: 26, height: 26)
                Text("\(number)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(Palette.blue)
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Image(systemName: symbol)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.blue)
                        .frame(width: 12)
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                }
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 2)
        }
    }
}

// MARK: - Helper unreachable

struct UnreachableView: View {
    @EnvironmentObject private var model: AppModel
    let errorMessage: String

    private var needsUpdate: Bool {
        errorMessage.contains("版本过旧")
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(Palette.red.opacity(0.11))
                        .frame(width: 64, height: 64)
                    Image(systemName: needsUpdate ? "arrow.triangle.2.circlepath.circle.fill" : "bolt.horizontal.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(Palette.red)
                }

                Text(needsUpdate ? "后台助手需要更新" : "后台助手没有响应")
                    .font(.system(size: 19, weight: .bold, design: .rounded))

                Text(errorMessage)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 9) {
                    if needsUpdate {
                        InlineHint(symbol: "arrow.down.circle", text: "请点击下方按钮重新安装后台助手（会再次请求管理员密码）。已保存的规则会保留。")
                        InlineHint(symbol: "info.circle", text: "更新后请保持 WiFiSwitch 运行，并允许定位权限，以便读取当前 Wi‑Fi 名称。")
                    } else {
                        InlineHint(symbol: "clock", text: "如果刚刚完成安装，请等几秒，界面会自动重新连接。")
                        InlineHint(symbol: "wrench.and.screwdriver", text: "仍然失败时，点击下方按钮打开修复安装器，重新安装并启动助手。")
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                Button {
                    model.openInstaller(.install)
                } label: {
                    Label(needsUpdate ? "更新后台助手" : "重新安装 / 修复后台助手", systemImage: "wrench.and.screwdriver.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(Palette.blue)

                HStack(spacing: 10) {
                    Button {
                        model.refreshNow()
                    } label: {
                        Label("重试连接", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        model.openInstaller(.uninstall)
                    } label: {
                        Label("卸载助手…", systemImage: "trash")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }

                Button("退出 WiFiSwitch") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.link)
                .font(.system(size: 11))
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Dashboard

struct DashboardView: View {
    @EnvironmentObject private var model: AppModel
    let status: HelperStatus

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 12) {
                    if let lastError = status.lastError, !lastError.isEmpty {
                        NoticeBanner(message: lastError)
                    }

                    CurrentNetworkCard(snapshot: status.snapshot, snapshotError: status.snapshotError)

                    currentPlanSection

                    RulesSection(rules: status.rules)

                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 10.5, weight: .medium))
                        Text("没有保存规则的 Wi‑Fi 不会被改动。")
                            .font(.system(size: 10.5))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            DashboardFooter()
        }
    }

    @ViewBuilder
    private var currentPlanSection: some View {
        if let snapshot = status.snapshot {
            if let ssid = snapshot.ssid {
                if let rule = status.rules.first(where: { $0.ssid == ssid }) {
                    RememberedPlanCard(ssid: ssid, rule: rule, lastApplication: status.lastApplication)
                } else {
                    NewRulePromptCard(ssid: ssid)
                }
            } else if snapshot.config?.hasIPv4Details == true {
                WiFiNameAccessCard()
            } else {
                DisconnectedHintCard()
            }
        }
    }
}

struct NoticeBanner: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.red)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(message)
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Text("后台助手会自动重试，也可以修改这个网络的规则。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.red.opacity(0.085), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Palette.red.opacity(0.18), lineWidth: 1)
        )
    }
}

struct CurrentNetworkCard: View {
    let snapshot: WiFiSnapshot?
    let snapshotError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                Text("当前网络")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let snapshot, let config = snapshot.config, config.hasIPv4Details {
                    ModeBadge(title: config.modeTitle, symbolName: config.mode.symbolName, tint: config.mode.tint)
                }
            }

            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 1)

            networkBody
        }
        .cardSurface()
    }

    @ViewBuilder
    private var networkBody: some View {
        if let snapshot, let ssid = snapshot.ssid {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Palette.blue.opacity(0.18), Palette.cyan.opacity(0.12)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 38, height: 38)
                        Image(systemName: "wifi")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(Palette.blue)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ssid)
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(ssid)
                        Text("\(snapshot.interfaceName) · \(snapshot.serviceName)")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                }

                if let config = snapshot.config {
                    metricsView(config, dnsServers: snapshot.dnsServers, searchDomains: snapshot.searchDomains)
                } else {
                    Text("尚未识别出 IPv4 配置，稍后会自动重试。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        } else if let snapshot, let config = snapshot.config, config.hasIPv4Details {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Palette.blue.opacity(0.18), Palette.cyan.opacity(0.12)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 38, height: 38)
                        Image(systemName: "wifi")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(Palette.blue)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Wi‑Fi 已连接")
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                        Text("\(snapshot.interfaceName) · 尚未读取到 Wi‑Fi 名称")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                }
                metricsView(config, dnsServers: snapshot.dnsServers, searchDomains: snapshot.searchDomains)
            }
        } else if let snapshot {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "wifi.slash")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 3) {
                    Text("未连接 Wi‑Fi")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                    Text("连接后会自动识别网络，并按已保存的规则执行。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !snapshot.interfaceName.isEmpty {
                        Text(snapshot.interfaceName)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
        } else {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Palette.orange)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 3) {
                    Text("无法读取当前网络")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                    if let snapshotError, !snapshotError.isEmpty {
                        Text(snapshotError)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    Text("后台助手会自动重试，已有规则仍可在下方管理。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder
    private func metricsView(
        _ config: IPv4Config,
        dnsServers: [String],
        searchDomains: [String]
    ) -> some View {
        if config.hasIPv4Details {
            VStack(spacing: 7) {
                HStack(spacing: 0) {
                    MetricColumn(label: "IP 地址", value: config.ipAddress ?? "—")
                    metricDivider
                    MetricColumn(label: "子网掩码", value: config.subnetMask ?? "—")
                    metricDivider
                    MetricColumn(label: "路由器", value: config.router ?? "—")
                }

                Rectangle()
                    .fill(Color.primary.opacity(0.07))
                    .frame(height: 1)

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
                            .minimumScaleFactor(0.75)
                            .help(searchDomains.joined(separator: " · "))
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            Text("尚未识别出 IPv4 配置，稍后会自动重试。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private var metricDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.09))
            .frame(width: 1, height: 28)
            .padding(.horizontal, 8)
    }

}

struct MetricColumn: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .help(value)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ModeBadge: View {
    let title: String
    let symbolName: String
    let tint: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbolName)
                .font(.system(size: 9, weight: .bold))
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(tint.opacity(0.11), in: Capsule())
    }
}

struct RememberedPlanCard: View {
    @EnvironmentObject private var model: AppModel
    let ssid: String
    let rule: WiFiRule
    let lastApplication: LastApplication?

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill((rule.isEnabled ? Palette.blue : Color.secondary).opacity(0.13))
                        .frame(width: 32, height: 32)
                    Image(systemName: rule.isEnabled ? "checkmark.shield.fill" : "shield.slash")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(rule.isEnabled ? Palette.blue : Color.secondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(rule.isEnabled ? "已记住这个网络" : "这个网络的规则已停用")
                        .font(.system(size: 13, weight: .semibold))
                    Text(planSubtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Toggle("", isOn: Binding(
                    get: { rule.isEnabled },
                    set: { newValue in
                        Task { await model.setEnabled(ssid: ssid, enabled: newValue) }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(model.isBusy)
                .help(rule.isEnabled ? "停用这个网络的自动规则" : "启用这个网络的自动规则")
                .accessibilityLabel(Text(rule.isEnabled ? "停用「\(ssid)」的自动规则" : "启用「\(ssid)」的自动规则"))
            }

            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 1)

            HStack(spacing: 6) {
                if let last = lastApplication, last.ssid == ssid, rule.isEnabled {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("上次自动应用：\(AppDateFormatter.applied(last.appliedAt)) · \(last.mode.compactTitle)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help("上次自动应用：\(AppDateFormatter.applied(last.appliedAt)) · \(last.detail)")
                } else {
                    Text(rule.isEnabled ? "下次连上「\(ssid)」时自动执行" : "开启开关后，连上「\(ssid)」时会按这个规则执行")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Button("修改规则") {
                    model.presentSaveSheet()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Palette.blue)
                .disabled(model.isBusy)
                .help("修改这个网络的 DHCP / 固定 IP 规则")
            }
        }
        .cardSurface()
    }

    private var planSubtitle: String {
        switch rule.mode {
        case .dhcp:
            return "下次连接自动获取 IP（DHCP）"
        case .staticIPv4:
            return "下次连接自动固定为 \(rule.staticConfig?.ipAddress ?? "已保存的 IP")"
        }
    }
}

struct NewRulePromptCard: View {
    @EnvironmentObject private var model: AppModel
    let ssid: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Palette.blue.opacity(0.12))
                        .frame(width: 32, height: 32)
                    Image(systemName: "bookmark.badge.plus")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.blue)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("为「\(ssid)」记住上网方式")
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("保存后，以后连上这个 Wi‑Fi 时会自动切换为 DHCP 或固定 IP。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button {
                model.presentSaveSheet()
            } label: {
                Label("为当前网络创建规则", systemImage: "plus.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(Palette.blue)
            .disabled(model.isBusy)
        }
        .cardSurface()
    }
}

struct DisconnectedHintCard: View {
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 1)
            Text("连接 Wi‑Fi 后这里会出现“为当前网络创建规则”的按钮；也可以点击上方“新建规则”手动添加。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 4)
    }
}

struct WiFiNameAccessCard: View {
    @EnvironmentObject private var model: AppModel

    private var servicesEnabled: Bool { model.locationServicesEnabled }
    private var authorized: Bool { model.isLocationAuthorized }
    private var denied: Bool {
        model.locationAuthorizationStatus == .denied || model.locationAuthorizationStatus == .restricted
    }

    private var title: String {
        if !servicesEnabled { return "需要开启“定位服务”" }
        if authorized { return "暂时无法读取 Wi‑Fi 名称" }
        if denied { return "Wi‑Fi 名称被 macOS 隐藏" }
        return "读取 Wi‑Fi 名称需要定位权限"
    }

    private var detail: String {
        if !servicesEnabled {
            return "macOS 使用定位服务保护 Wi‑Fi 名称。请在“系统设置 → 隐私与安全性 → 定位服务”中开启定位服务，并允许 WiFiSwitch 访问。"
        }
        if authorized {
            return "已获得定位权限，但暂时读不到网络名称。请确认 Wi‑Fi 已连接；如果刚在系统设置中授权，请等待几秒后重试。"
        }
        if denied {
            return "请在“系统设置 → 隐私与安全性 → 定位服务”中允许 WiFiSwitch 访问，然后回到这里点击“重试读取”。"
        }
        return "macOS 默认隐藏 Wi‑Fi 名称。允许使用定位服务后，WiFiSwitch 就能识别当前网络、匹配规则并自动切换。"
    }

    private var buttonTitle: String {
        if !servicesEnabled || denied { return "打开定位服务设置" }
        if authorized { return "重试读取" }
        return "允许读取 Wi‑Fi 名称"
    }

    private var buttonSymbol: String {
        if !servicesEnabled || denied { return "gearshape.fill" }
        if authorized { return "arrow.clockwise" }
        return "location.fill"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Palette.orange.opacity(0.13))
                        .frame(width: 32, height: 32)
                    Image(systemName: authorized ? "location.fill" : "location.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.orange)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button {
                model.requestLocationAccess()
            } label: {
                Label(buttonTitle, systemImage: buttonSymbol)
                    .font(.system(size: 12.5, weight: .semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(Palette.blue)
            .disabled(model.isBusy)

            Text("定位权限只用于读取当前 Wi‑Fi 名称；不会记录或上传位置。")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardSurface()
    }
}

// MARK: - Rules list

struct RulesSection: View {
    @EnvironmentObject private var model: AppModel
    let rules: [WiFiRule]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("已记住的 Wi‑Fi")
                    .font(.system(size: 13, weight: .semibold))
                Text("\(rules.count)")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                Spacer()
                Button {
                    model.presentManualRuleSheet()
                } label: {
                    Label("新建规则", systemImage: "plus")
                        .font(.system(size: 11.5, weight: .semibold))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.blue)
                .disabled(model.isBusy)
                .help("手动输入 Wi‑Fi 名称创建规则")
                .accessibilityLabel("新建 Wi‑Fi 规则")
            }

            if rules.isEmpty {
                EmptyRulesView()
            } else {
                Text("启停和删除随时可用；修改规则需先连接到对应 Wi‑Fi。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 7) {
                    ForEach(rules) { rule in
                        RuleRow(rule: rule, isCurrent: rule.ssid == model.currentSSID)
                    }
                }
            }
        }
    }
}

struct EmptyRulesView: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "tray")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("还没有保存任何规则")
                    .font(.system(size: 12, weight: .semibold))
                Text("连接 Wi‑Fi 后可为当前网络创建，或点击上方“新建规则”手动添加。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        )
    }
}

struct RuleRow: View {
    @EnvironmentObject private var model: AppModel
    let rule: WiFiRule
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(rule.mode.tint.opacity(0.13))
                    .frame(width: 30, height: 30)
                Image(systemName: rule.mode.symbolName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(rule.mode.tint)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(rule.ssid)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(rule.ssid)
                    if isCurrent {
                        Text("当前")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Palette.blue)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Palette.blue.opacity(0.12), in: Capsule())
                            .fixedSize()
                    }
                }

                Text(primaryDetail)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .help(primaryDetail)

                if let secondaryDetail {
                    Text(secondaryDetail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary.opacity(0.88))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(secondaryDetail)
                }

                if let tertiaryDetail {
                    Text(tertiaryDetail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary.opacity(0.88))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(tertiaryDetail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                Button {
                    model.presentEdit(for: rule)
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(model.isBusy)
                .help(isCurrent ? "修改规则" : "先连接到「\(rule.ssid)」才能修改规则")
                .accessibilityLabel(Text("修改「\(rule.ssid)」的规则"))

                Button {
                    model.requestDeletion(rule)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(model.isBusy)
                .help("删除规则")
                .accessibilityLabel(Text("删除「\(rule.ssid)」的规则"))

                Toggle("", isOn: Binding(
                    get: { rule.isEnabled },
                    set: { newValue in
                        Task { await model.setEnabled(ssid: rule.ssid, enabled: newValue) }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .disabled(model.isBusy)
                .help(rule.isEnabled ? "停用这个规则" : "启用这个规则")
                .accessibilityLabel(Text("「\(rule.ssid)」自动切换规则"))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.065), lineWidth: 1)
        )
        .opacity(rule.isEnabled ? 1 : 0.62)
        .contextMenu {
            Button("修改规则") { model.presentEdit(for: rule) }
            Button(rule.isEnabled ? "停用规则" : "启用规则") {
                Task { await model.setEnabled(ssid: rule.ssid, enabled: !rule.isEnabled) }
            }
            Divider()
            Button("删除规则", role: .destructive) { model.requestDeletion(rule) }
        }
    }

    private var primaryDetail: String {
        switch rule.mode {
        case .dhcp:
            return "下次连接自动获取 IP（DHCP）"
        case .staticIPv4:
            return "下次连接固定为 \(rule.staticConfig?.ipAddress ?? "—")"
        }
    }

    private var secondaryDetail: String? {
        switch rule.mode {
        case .dhcp:
            return "由路由器分配地址"
        case .staticIPv4:
            guard let config = rule.staticConfig else { return nil }
            return "掩码 \(config.subnetMask)  ·  路由器 \(config.router)"
        }
    }

    private var tertiaryDetail: String? {
        guard rule.mode == .staticIPv4, let config = rule.staticConfig else { return nil }
        var parts: [String] = []
        if let dns = config.dnsServers {
            parts.append("DNS \(dns.isEmpty ? "自动（无）" : dns.joined(separator: ", "))")
        } else if config.searchDomains != nil {
            parts.append("DNS 未记录")
        }
        if let domains = config.searchDomains, !domains.isEmpty {
            parts.append("搜索域 \(domains.joined(separator: ", "))")
        }
        return parts.isEmpty ? "DNS 未记录 · 重新连接后自动补全" : parts.joined(separator: "  ·  ")
    }
}

struct DashboardFooter: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(Palette.green)
                .frame(width: 6, height: 6)
            Text("请保持运行 · 每 2 秒检查网络")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 4)

            Button {
                model.openInstaller(.install)
            } label: {
                Image(systemName: "wrench.and.screwdriver")
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("重新安装 / 修复后台助手")
            .accessibilityLabel("重新安装 / 修复后台助手")

            Button {
                model.openInstaller(.uninstall)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("卸载后台助手")
            .accessibilityLabel("卸载后台助手")

            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 1, height: 11)
                .padding(.horizontal, 1)

            Button("退出") {
                NSApp.terminate(nil)
            }
            .buttonStyle(.link)
            .font(.system(size: 11))
            .help("退出 WiFiSwitch；后台助手会继续自动切换")
        }
        .padding(.horizontal, 16)
        .padding(.top, 7)
        .padding(.bottom, 9)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.55))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(height: 1)
        }
    }
}
