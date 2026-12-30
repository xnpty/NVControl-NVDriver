import Foundation
import NVControlCore

enum AppLanguage: String, CaseIterable, Identifiable {
    case vi
    case en

    var id: String { rawValue }
    var shortLabel: String { self == .vi ? "VI" : "EN" }
}

enum SidebarTab: String, CaseIterable, Identifiable {
    case overview
    case performance
    case display
    case apps
    case system

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.67percent"
        case .performance: return "slider.horizontal.3"
        case .display: return "display"
        case .apps: return "square.grid.2x2"
        case .system: return "cpu"
        }
    }
}

struct L10n {
    let language: AppLanguage

    func t(_ vi: String, _ en: String) -> String {
        language == .vi ? vi : en
    }

    func tabTitle(_ tab: SidebarTab) -> String {
        switch tab {
        case .overview: return t("Tổng quan", "Overview")
        case .performance: return t("Hiệu năng", "Performance")
        case .display: return t("Màn hình & màu sắc", "Display & Color")
        case .apps: return t("Ứng dụng", "App Profiles")
        case .system: return t("Hệ thống", "System")
        }
    }

    func tabSubtitle(_ tab: SidebarTab) -> String {
        switch tab {
        case .overview:
            return t("Theo dõi GPU theo thời gian thực", "Real-time GPU activity")
        case .performance:
            return t("Tối ưu đồ họa Metal và thiết lập khởi động", "Metal tuning and boot settings")
        case .display:
            return t("Độ phân giải, tần số quét và màu sắc ColorSync", "Resolution, refresh rate and ColorSync tuning")
        case .apps:
            return t("Chọn GPU và thiết lập theo từng ứng dụng", "Per-app GPU selection and overrides")
        case .system:
            return t("Tùy chọn, thông tin phần cứng, sao lưu và chẩn đoán", "Preferences, hardware, backups and diagnostics")
        }
    }

    func effectLabel(_ effect: SettingEffect) -> String {
        switch effect {
        case .relaunchApp: return t("Mở lại app", "Relaunch App")
        case .relogin: return t("Đăng nhập lại", "Re-login")
        case .reboot: return t("Khởi động lại", "Reboot")
        }
    }

    func groupTitle(_ group: SettingGroup) -> String {
        switch group {
        case .rendering: return t("Đồ họa Metal", "Metal Graphics")
        case .computeAI: return t("Compute & AI", "Compute & AI")
        case .webkitGL: return t("Trình duyệt & OpenGL", "Browser & OpenGL")
        case .kernel: return t("Khởi động (Kernel)", "Boot Settings")
        }
    }

    func groupIcon(_ group: SettingGroup) -> String {
        switch group {
        case .rendering: return "cube.transparent"
        case .computeAI: return "brain.head.profile"
        case .webkitGL: return "safari"
        case .kernel: return "terminal"
        }
    }

    func menuBarModeLabel(_ mode: MenuBarDisplayMode) -> String {
        switch mode {
        case .iconOnly: return t("Chỉ icon", "Icon Only")
        case .tempOnly: return t("Nhiệt độ", "Temp")
        case .tempAndUtil: return t("Nhiệt + GPU%", "Temp + GPU%")
        case .tempAndPower: return t("Nhiệt + Watt", "Temp + Watt")
        }
    }

    func pollModeLabel(_ mode: TelemetryPollMode) -> String {
        switch mode {
        case .responsive: return t("Nhanh (1.0s)", "Fast (1.0s)")
        case .balanced: return t("Cân bằng (1.5s)", "Balanced (1.5s)")
        case .onDemand: return t("Theo yêu cầu", "On Demand")
        }
    }

    func bundleStatusLabel(_ status: BundleInstallStatus) -> String {
        switch status {
        case .matched: return t("Khớp UUID", "UUID Matched")
        case .installed: return t("Đã cài", "Installed")
        case .symlink: return "Symlink OK"
        case .uuidMismatch: return t("Lệch UUID", "UUID Mismatch")
        case .notLoaded: return t("Chưa nạp", "Not Loaded")
        case .builtIn: return t("Tích hợp sẵn", "Built-in")
        case .optionalAbsent: return t("Tùy chọn", "Optional")
        case .missing: return t("Thiếu", "Missing")
        }
    }
}
