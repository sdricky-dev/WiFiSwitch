import SwiftUI
import WiFiSwitchCore

enum Palette {
    static let blue = Color(red: 0.11, green: 0.42, blue: 0.95)
    static let cyan = Color(red: 0.16, green: 0.68, blue: 0.98)
    static let green = Color(red: 0.12, green: 0.64, blue: 0.42)
    static let orange = Color(red: 0.94, green: 0.55, blue: 0.13)
    static let red = Color(red: 0.89, green: 0.25, blue: 0.28)
}

extension RuleMode {
    var symbolName: String {
        switch self {
        case .dhcp: return "arrow.triangle.2.circlepath"
        case .staticIPv4: return "pin.fill"
        }
    }

    var tint: Color {
        switch self {
        case .dhcp: return Palette.blue
        case .staticIPv4: return Palette.green
        }
    }
}

extension IPv4Mode {
    var symbolName: String {
        switch self {
        case .dhcp: return "arrow.triangle.2.circlepath"
        case .manual: return "pin.fill"
        case .unknown: return "ellipsis.circle"
        }
    }

    var tint: Color {
        switch self {
        case .dhcp: return Palette.blue
        case .manual: return Palette.green
        case .unknown: return .secondary
        }
    }
}

extension IPv4Config {
    var hasIPv4Details: Bool {
        ipAddress != nil || subnetMask != nil || router != nil
    }
}

enum NetworkDisplay {
    static func dnsServers(_ servers: [String]) -> String {
        servers.isEmpty ? "未读取到" : servers.joined(separator: " · ")
    }

    static func searchDomains(_ domains: [String]) -> String {
        domains.isEmpty ? "未设置" : domains.joined(separator: " · ")
    }
}

extension AppPhase {
    var statusTitle: String {
        switch self {
        case .checking: return "正在检查"
        case .notInstalled: return "尚未安装"
        case .connected: return "后台运行中"
        case .unreachable: return "助手未响应"
        }
    }

    var statusColor: Color {
        switch self {
        case .checking: return .secondary
        case .notInstalled: return Palette.orange
        case .connected: return Palette.green
        case .unreachable: return Palette.red
        }
    }
}

extension ToastKind {
    var color: Color {
        switch self {
        case .success: return Palette.green
        case .error: return Palette.red
        case .info: return Palette.blue
        }
    }

    var symbolName: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .error: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        }
    }
}

enum AppDateFormatter {
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    static func applied(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) {
            return "今天 \(timeFormatter.string(from: date))"
        }
        return dayFormatter.string(from: date)
    }
}

struct AppBackground: View {
    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            LinearGradient(
                colors: [Palette.blue.opacity(0.065), Color.clear, Palette.cyan.opacity(0.035)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        .ignoresSafeArea()
    }
}

extension View {
    func cardSurface(padding: CGFloat = 14, cornerRadius: CGFloat = 14) -> some View {
        self
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.065), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.035), radius: 4, x: 0, y: 2)
    }
}
