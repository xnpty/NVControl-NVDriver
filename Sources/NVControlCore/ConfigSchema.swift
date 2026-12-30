import Foundation

public enum SettingGroup: String, CaseIterable, Codable, Sendable, Identifiable {
    case rendering = "Metal & Rendering"
    case computeAI = "Compute & Tensor AI"
    case webkitGL = "WebKit & OpenGL"
    case kernel = "Kernel Boot-Args"

    public var id: String { rawValue }
}

public enum SettingStorage: String, Codable, Sendable {
    case liveEnv        // launchctl setenv + optional LaunchAgent persistence
    case bootArgValue   // nvram boot-args key=value
    case bootArgFlag    // nvram boot-args -flag (present when "1")
}

public enum SettingEffect: String, Codable, Sendable {
    case relaunchApp = "Relaunch App"
    case relogin = "Re-login / LaunchAgent"
    case reboot = "Reboot Required"
}

public struct EnumOption: Identifiable, Hashable, Codable, Sendable {
    public let value: String
    public let label: String
    public let detail: String?

    public var id: String { value }

    public init(value: String, label: String, detail: String? = nil) {
        self.value = value
        self.label = label
        self.detail = detail
    }
}

public enum SettingKind: Hashable, Codable, Sendable {
    case toggle(onValue: String, offValue: String)
    case choice([EnumOption])
    case integer(min: Int, max: Int, step: Int, unit: String)
}

public struct SettingDescriptor: Identifiable, Hashable, Sendable {
    public let id: String
    public let group: SettingGroup
    public let titleVI: String
    public let titleEN: String
    public let subtitleVI: String
    public let subtitleEN: String
    public let storage: SettingStorage
    public let key: String
    public let kind: SettingKind
    public let effect: SettingEffect
    public let requiresTensorCores: Bool
    public let isDangerous: Bool
    public let isAdvanced: Bool

    public init(
        id: String,
        group: SettingGroup,
        titleVI: String,
        titleEN: String,
        subtitleVI: String,
        subtitleEN: String,
        storage: SettingStorage,
        key: String,
        kind: SettingKind,
        effect: SettingEffect,
        requiresTensorCores: Bool = false,
        isDangerous: Bool = false,
        isAdvanced: Bool = false
    ) {
        self.id = id
        self.group = group
        self.titleVI = titleVI
        self.titleEN = titleEN
        self.subtitleVI = subtitleVI
        self.subtitleEN = subtitleEN
        self.storage = storage
        self.key = key
        self.kind = kind
        self.effect = effect
        self.requiresTensorCores = requiresTensorCores
        self.isDangerous = isDangerous
        self.isAdvanced = isAdvanced
    }
}

public extension SettingDescriptor {
    func accepts(_ value: String) -> Bool {
        // Existing aliases can be displayed and round-tripped. Only canonical
        // choices are offered for new settings.
        if key == "NVMTL_NVGEMM_FP32", ["off", "dual", "fast", "tf32"].contains(value) { return true }
        if storage == .bootArgFlag { return value == "1" }
        switch kind {
        case let .toggle(on, off): return value == on || value == off
        case let .choice(choices): return choices.contains { $0.value == value }
        case let .integer(min, max, step, _):
            guard let number = Int(value), step > 0 else { return false }
            return (min...max).contains(number) && (number - min).isMultiple(of: step)
        }
    }
}

public struct TuningPreset: Identifiable, Hashable, Sendable {
    public let id: String
    public let nameVI: String
    public let nameEN: String
    public let summaryVI: String
    public let summaryEN: String
    public let icon: String
    public let envValues: [String: String]
    public let bootValues: [String: String]

    public init(
        id: String,
        nameVI: String,
        nameEN: String,
        summaryVI: String,
        summaryEN: String,
        icon: String,
        envValues: [String: String],
        bootValues: [String: String]
    ) {
        self.id = id
        self.nameVI = nameVI
        self.nameEN = nameEN
        self.summaryVI = summaryVI
        self.summaryEN = summaryEN
        self.icon = icon
        self.envValues = envValues
        self.bootValues = bootValues
    }
}

/// Candidate settings. DriverSupport selects the subset present on this Mac.
public enum NVDriverCatalog {
    private static let convTiers: SettingKind = .choice([
        EnumOption(value: "0", label: "0 · FP32"),
        EnumOption(value: "1", label: "1 · Tight"),
        EnumOption(value: "2", label: "2 · Medium"),
        EnumOption(value: "3", label: "3 · Relaxed")
    ])

    public static let all: [SettingDescriptor] = [
        // MARK: Metal & Rendering (NVMTLDriver live env)
        SettingDescriptor(
            id: "dcc",
            group: .rendering,
            titleVI: "Nén màu VRAM không mất dữ liệu (DCC)",
            titleEN: "VRAM Color Compression (DCC)",
            subtitleVI: "Chọn ngưỡng nén cho bề mặt màu đủ điều kiện. Driver tự quyết định khi chưa đặt.",
            subtitleEN: "Choose the compression threshold for eligible color targets. Leave unset for driver policy.",
            storage: .liveEnv,
            key: "NVMTL_COLOR_COMPRESSION",
            kind: .choice([EnumOption(value: "0", label: "0 · Off"), EnumOption(value: "1", label: "1 · 64 KiB")]),
            effect: .relaunchApp
        ),
        SettingDescriptor(
            id: "ws-dcc",
            group: .rendering,
            titleVI: "Nén màu DCC cho WindowServer",
            titleEN: "WindowServer Color Compression",
            subtitleVI: "Yêu cầu nén màu cho bề mặt WindowServer đủ điều kiện.",
            subtitleEN: "Request VRAM color compression for eligible WindowServer surfaces.",
            storage: .liveEnv,
            key: "NVMTL_WS_COLOR_COMPRESSION",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relogin,
            isAdvanced: true
        ),
        SettingDescriptor(
            id: "zcull",
            group: .rendering,
            titleVI: "Loại bỏ chiều sâu phần cứng (ZCULL)",
            titleEN: "Hardware Depth Culling (ZCULL)",
            subtitleVI: "Tăng FPS 3D bằng bộ lọc chiều sâu phần cứng (NVMTL_ZCULL).",
            subtitleEN: "Accelerate 3D depth rejection with hardware ZCULL (NVMTL_ZCULL).",
            storage: .liveEnv,
            key: "NVMTL_ZCULL",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp
        ),
        SettingDescriptor(
            id: "coalesce-encoders",
            group: .rendering,
            titleVI: "Gộp lệnh Metal Encoder",
            titleEN: "Metal Encoder Coalescing",
            subtitleVI: "Gộp các encoder liên tiếp để giảm chi phí đẩy GPFIFO (NVMTL_COALESCE_ENCODERS).",
            subtitleEN: "Coalesce back-to-back encoders to cut GPFIFO submission overhead (NVMTL_COALESCE_ENCODERS).",
            storage: .liveEnv,
            key: "NVMTL_COALESCE_ENCODERS",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp
        ),
        SettingDescriptor(
            id: "lazy-rp-barrier",
            group: .rendering,
            titleVI: "Trì hoãn barrier giữa Render Pass",
            titleEN: "Lazy Render-Pass Barriers",
            subtitleVI: "Giảm các lệnh đồng bộ thừa giữa các pass đồ họa (NVMTL_LAZY_RP_BARRIER).",
            subtitleEN: "Defer redundant barriers across consecutive render passes (NVMTL_LAZY_RP_BARRIER).",
            storage: .liveEnv,
            key: "NVMTL_LAZY_RP_BARRIER",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp
        ),
        SettingDescriptor(
            id: "cb-no-sync",
            group: .rendering,
            titleVI: "Thả lỏng đồng bộ Command Buffer",
            titleEN: "Relaxed Steady-State CB Sync",
            subtitleVI: "Giảm đồng bộ cứng giữa các lệnh GPU để giảm độ trễ.",
            subtitleEN: "Relax steady-state GPFIFO synchronization for lower submit overhead.",
            storage: .liveEnv,
            key: "NVMTL_CB_NO_SYNC",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp,
            isAdvanced: true
        ),
        SettingDescriptor(
            id: "gdq-disable",
            group: .rendering,
            titleVI: "Lệnh gián tiếp qua GDQ",
            titleEN: "Hardware GDQ indirect dispatch",
            subtitleVI: "Chọn Tắt để vô hiệu hóa GDQ khi ứng dụng gặp lỗi lệnh gián tiếp.",
            subtitleEN: "Choose Off to bypass GDQ if an app has trouble with indirect dispatch.",
            storage: .liveEnv,
            key: "NVMTL_GDQ_DISABLE",
            kind: .toggle(onValue: "0", offValue: "1"),
            effect: .relaunchApp,
            isAdvanced: true
        ),
        SettingDescriptor(
            id: "iosurf-cache",
            group: .rendering,
            titleVI: "Cache texture IOSurface",
            titleEN: "IOSurface Texture Cache",
            subtitleVI: "Giữ bộ đệm ánh xạ bề mặt cho trình duyệt và video mượt hơn.",
            subtitleEN: "Cache IOSurface texture mappings for smoother browsers and video.",
            storage: .liveEnv,
            key: "NVMTL_IOSURF_CACHE",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp
        ),
        SettingDescriptor(
            id: "priv-tex-pool",
            group: .rendering,
            titleVI: "Pool cấp phát Texture Private",
            titleEN: "Private Texture Allocation Pool",
            subtitleVI: "Tái sử dụng texture VRAM nội bộ để giảm độ trễ cấp phát và phân mảnh bộ nhớ.",
            subtitleEN: "Reuse private VRAM textures to reduce allocation latency and memory churn.",
            storage: .liveEnv,
            key: "NVMTL_PRIV_TEX_POOL",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp,
            isAdvanced: true
        ),
        SettingDescriptor(
            id: "bufpool",
            group: .rendering,
            titleVI: "Pool bộ đệm Metal dùng chung",
            titleEN: "Shared Metal Buffer Pool",
            subtitleVI: "Chọn Tắt để vô hiệu hóa tái sử dụng buffer dùng chung khi chẩn đoán lỗi bộ nhớ.",
            subtitleEN: "Choose Off to bypass shared buffer pooling when troubleshooting memory issues.",
            storage: .liveEnv,
            key: "NVMTL_NO_BUFPOOL",
            kind: .toggle(onValue: "0", offValue: "1"),
            effect: .relaunchApp,
            isAdvanced: true
        ),
        SettingDescriptor(
            id: "priv-bufpool",
            group: .rendering,
            titleVI: "Pool bộ đệm VRAM Private",
            titleEN: "Private VRAM Buffer Pool",
            subtitleVI: "Chọn Tắt để bỏ tái sử dụng buffer VRAM nội bộ khi cô lập lỗi hiển thị.",
            subtitleEN: "Choose Off to bypass private VRAM buffer pooling while isolating artifacts.",
            storage: .liveEnv,
            key: "NVMTL_NO_PRIV_BUFPOOL",
            kind: .toggle(onValue: "0", offValue: "1"),
            effect: .relaunchApp,
            isAdvanced: true
        ),
        SettingDescriptor(
            id: "mip-autofill",
            group: .rendering,
            titleVI: "Tự điền mức Mipmap bị thiếu",
            titleEN: "Auto-Fill Missing Mipmaps",
            subtitleVI: "Tự tạo mip level cho icon/widget khi CoreAnimation chỉ nạp mức 0, giúp thu nhỏ sắc nét.",
            subtitleEN: "Generate missing mip levels for CoreAnimation textures so minified icons stay crisp.",
            storage: .liveEnv,
            key: "NVMTL_MIP_AUTOFILL",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp,
            isAdvanced: true
        ),
        SettingDescriptor(
            id: "no-mem-shader-cache",
            group: .rendering,
            titleVI: "Bộ đệm shader trong RAM",
            titleEN: "In-memory shader cache",
            subtitleVI: "Chọn Tắt để bỏ qua bộ đệm shader trong RAM khi chẩn đoán.",
            subtitleEN: "Choose Off to bypass the in-memory shader cache for troubleshooting.",
            storage: .liveEnv,
            key: "NVMTL_NO_MEM_SHADER_CACHE",
            kind: .toggle(onValue: "0", offValue: "1"),
            effect: .relaunchApp,
            isAdvanced: true
        ),
        SettingDescriptor(
            id: "sync-shader-cache",
            group: .rendering,
            titleVI: "Ghi đồng bộ cache shader xuống đĩa",
            titleEN: "Synchronous Shader Cache Writes",
            subtitleVI: "Ép ghi cache shader đồng bộ thay vì nền (chỉ bật khi debug lỗi mất cache).",
            subtitleEN: "Write compiled shader cache entries synchronously instead of in the background.",
            storage: .liveEnv,
            key: "NVMTL_SYNC_SHADER_CACHE",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp,
            isAdvanced: true
        ),
        SettingDescriptor(
            id: "backdrop-scale",
            group: .rendering,
            titleVI: "Sửa tỷ lệ nền mờ CoreAnimation",
            titleEN: "Backdrop Scale Workaround",
            subtitleVI: "Khắc phục lỗi co giãn lớp mờ nền trên các bề mặt kính/blur của macOS.",
            subtitleEN: "Fix backdrop scaling artifacts on translucent macOS blur layers.",
            storage: .liveEnv,
            key: "NVMTL_BACKDROP_SCALE_WORKAROUND",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp,
            isAdvanced: true
        ),
        SettingDescriptor(
            id: "ws-commit-wait",
            group: .rendering,
            titleVI: "Chờ đồng bộ từng commit WindowServer",
            titleEN: "Synchronous WindowServer Commit Wait",
            subtitleVI: "Chế độ debug: chờ GPU hoàn tất từng khung WindowServer (giảm FPS desktop nếu bật).",
            subtitleEN: "Debug mode: synchronously wait on each WindowServer commit (reduces desktop smoothness).",
            storage: .liveEnv,
            key: "NVMTL_WS_COMMIT_WAIT",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relogin,
            isAdvanced: true
        ),
        SettingDescriptor(
            id: "mac27-glass-opts",
            group: .rendering,
            titleVI: "Tối ưu Liquid Glass CoreAnimation",
            titleEN: "CoreAnimation Liquid Glass Optimizations",
            subtitleVI: "Tối ưu độ mượt hiệu ứng kính mờ cho thanh menu, Dock và Spotlight.",
            subtitleEN: "Apply CoreAnimation compatibility flags for translucent UI glass surfaces.",
            storage: .liveEnv,
            key: "NVMTL_MAC27_CA_GLASS_OPTS",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp
        ),
        SettingDescriptor(
            id: "mac27-glass-strict",
            group: .rendering,
            titleVI: "Chế độ Liquid Glass an toàn nghiêm ngặt",
            titleEN: "Strict Liquid Glass Fallback",
            subtitleVI: "Tắt thêm bộ nhớ đệm nền kính nếu vẫn gặp nháy lớp mờ.",
            subtitleEN: "Also disables backdrop inter-frame cache when isolating glass flicker.",
            storage: .liveEnv,
            key: "NVMTL_MAC27_CA_GLASS_STRICT",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp,
            isAdvanced: true
        ),

        // MARK: Compute & Tensor AI (MPS / CoreML / nvair2nir)
        SettingDescriptor(
            id: "nvconv",
            group: .computeAI,
            titleVI: "Tăng tốc tích chập Tensor (NVCONV)",
            titleEN: "Tensor Core Convolution (NVCONV)",
            subtitleVI: "Bật/tắt đường dẫn tích chập Tensor Core cho MPS và CoreML.",
            subtitleEN: "Enable or disable the Tensor Core convolution path for MPS and CoreML.",
            storage: .liveEnv, key: "NVMTL_NVCONV",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp, requiresTensorCores: true, isAdvanced: true
        ),
        SettingDescriptor(
            id: "nvconv-fp16",
            group: .computeAI,
            titleVI: "Mức sai số Conv2D FP16",
            titleEN: "Conv2D FP16 tolerance",
            subtitleVI: "Mức 0 dùng FP32. Mức 1 đến 3 cho phép sai số tăng dần khi dùng đầu vào FP16.",
            subtitleEN: "Level 0 uses FP32. Levels 1 through 3 allow increasing error for FP16 inputs.",
            storage: .liveEnv, key: "NVMTL_NVCONV_FP16",
            kind: convTiers, effect: .relaunchApp, requiresTensorCores: true
        ),
        SettingDescriptor(
            id: "nvconv-f16acc",
            group: .computeAI,
            titleVI: "Tích lũy FP16 cho Conv2D",
            titleEN: "Conv2D FP16 accumulation",
            subtitleVI: "Cho phép tích lũy FP16 ở mức 3 với phép tích chập tương thích.",
            subtitleEN: "Allows FP16 accumulation at level 3 for compatible convolutions.",
            storage: .liveEnv, key: "NVMTL_NVCONV_F16ACC",
            kind: .toggle(onValue: "1", offValue: "0"), effect: .relaunchApp, requiresTensorCores: true, isAdvanced: true
        ),
        SettingDescriptor(
            id: "nvconv-tf32",
            group: .computeAI,
            titleVI: "Mức sai số Conv2D",
            titleEN: "Conv2D tolerance",
            subtitleVI: "Mức từ 0 đến 3 cho các bản driver sử dụng NVMTL_NVCONV_TF32.",
            subtitleEN: "Levels 0 through 3 on drivers that use NVMTL_NVCONV_TF32.",
            storage: .liveEnv, key: "NVMTL_NVCONV_TF32",
            kind: convTiers, effect: .relaunchApp, requiresTensorCores: true
        ),
        SettingDescriptor(
            id: "nvgemm",
            group: .computeAI,
            titleVI: "Tensor Core Matrix Multiply (NVGEMM)",
            titleEN: "Tensor Core GEMM (NVGEMM)",
            subtitleVI: "Cho phép dùng Tensor Core khi nhân ma trận lớn trong MPS và CoreML.",
            subtitleEN: "Tensor Core GEMM dispatch for MPS / CoreML matrix workloads (NVMTL_NVGEMM).",
            storage: .liveEnv,
            key: "NVMTL_NVGEMM",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp,
            requiresTensorCores: true
        ),
        SettingDescriptor(
            id: "nvgemm-fp32",
            group: .computeAI,
            titleVI: "Chế độ NVGEMM FP32",
            titleEN: "NVGEMM FP32 mode",
            subtitleVI: "Chọn cách xử lý phép nhân ma trận FP32 khi NVGEMM được phép chạy.",
            subtitleEN: "Select the FP32 multiplication path when NVGEMM is enabled.",
            storage: .liveEnv, key: "NVMTL_NVGEMM_FP32",
            kind: .choice([
                EnumOption(value: "0", label: "0 · Off"),
                EnumOption(value: "1", label: "1 · Dual"),
                EnumOption(value: "2", label: "2 · TF32")
            ]),
            effect: .relaunchApp, requiresTensorCores: true, isAdvanced: true
        ),
        SettingDescriptor(
            id: "nvgemm-f16acc",
            group: .computeAI,
            titleVI: "Tích lũy FP16 cho NVGEMM",
            titleEN: "NVGEMM FP16 accumulation",
            subtitleVI: "Dùng bộ tích lũy FP16 khi phép nhân ma trận hỗ trợ.",
            subtitleEN: "Allow compatible matrix operations to use FP16 accumulation.",
            storage: .liveEnv, key: "NVMTL_NVGEMM_F16ACC",
            kind: .toggle(onValue: "1", offValue: "0"), effect: .relaunchApp, requiresTensorCores: true, isAdvanced: true
        ),
        SettingDescriptor(
            id: "specialize-wg",
            group: .computeAI,
            titleVI: "Tối ưu kích thước Workgroup Compute",
            titleEN: "Specialize Compute Workgroup Size",
            subtitleVI: "Tối ưu mã GPU cho các tác vụ tính toán Metal và OpenCL.",
            subtitleEN: "Specialize NAK compute codegen for fixed workgroup sizes.",
            storage: .liveEnv,
            key: "NVMTL_SPECIALIZE_WG",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp
        ),
        SettingDescriptor(
            id: "tg-reshape",
            group: .computeAI,
            titleVI: "Tái định hình Threadgroup Compute",
            titleEN: "Compute Threadgroup Reshape",
            subtitleVI: "Tối ưu bố cục threadgroup 1D/2D cho tác vụ tính toán Metal/OpenCL.",
            subtitleEN: "Optimize 1D/2D compute threadgroup layouts during Metal/OpenCL dispatch.",
            storage: .liveEnv,
            key: "NVMTL_TG_RESHAPE",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp,
            isAdvanced: true
        ),
        SettingDescriptor(
            id: "hw-cbuf-ro",
            group: .computeAI,
            titleVI: "Đưa bộ đệm chỉ-đọc lên Constant Cache",
            titleEN: "Promote Read-Only Device Buffers to Constant Cache",
            subtitleVI: "Cho phép trình biên dịch NAK đưa buffer chỉ-đọc lên bộ nhớ hằng phần cứng để tăng băng thông.",
            subtitleEN: "Allow the NAK compiler to promote read-only device buffers into hardware constant cache.",
            storage: .liveEnv,
            key: "NVMTL_HW_CBUF_DEVICE_RO",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp,
            isAdvanced: true
        ),
        SettingDescriptor(
            id: "unwritten-ro",
            group: .computeAI,
            titleVI: "Tối ưu hóa bộ đệm Compute không ghi",
            titleEN: "Unwritten Compute Buffer Read-Only Optimization",
            subtitleVI: "Xem các buffer compute không bị ghi là chỉ-đọc để tận dụng bộ đệm LDC.",
            subtitleEN: "Treat unwritten compute buffers as read-only for faster LDC constant loads.",
            storage: .liveEnv,
            key: "NVMTL_UNWRITTEN_RO",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp,
            isAdvanced: true
        ),

        // MARK: WebKit & OpenGL / ANGLE
        SettingDescriptor(
            id: "angle-metal",
            group: .webkitGL,
            titleVI: "Tối ưu ANGLE Metal (Chrome/Electron/WebGL)",
            titleEN: "ANGLE Metal Backend Tuning",
            subtitleVI: "Kiểm soát lớp tương thích ANGLE Metal cho WebGL2 & app Electron (NVMTL_ANGLE_METAL).",
            subtitleEN: "Controls ANGLE Metal compatibility overrides for WebGL2 & Electron (NVMTL_ANGLE_METAL).",
            storage: .liveEnv,
            key: "NVMTL_ANGLE_METAL",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp
        ),
        SettingDescriptor(
            id: "webkit-stable-video",
            group: .webkitGL,
            titleVI: "Safari WebKit Video Ổn định",
            titleEN: "Safari WebKit Stable Video",
            subtitleVI: "Bật đường dẫn video WebKit ổn định nếu gặp nháy khung hình trên Safari (NVMTL_WEBKIT_STABLE_VIDEO).",
            subtitleEN: "Enable WebKit stable video composition overrides in Safari (NVMTL_WEBKIT_STABLE_VIDEO).",
            storage: .liveEnv,
            key: "NVMTL_WEBKIT_STABLE_VIDEO",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp
        ),
        SettingDescriptor(
            id: "webkit-vp9",
            group: .webkitGL,
            titleVI: "Safari WebKit VP9",
            titleEN: "Safari WebKit VP9 Override",
            subtitleVI: "Bật/tắt override giải mã VP9 trong WebKit (NVMTL_WEBKIT_VP9).",
            subtitleEN: "Override VP9 decode path inside Safari WebKit (NVMTL_WEBKIT_VP9).",
            storage: .liveEnv,
            key: "NVMTL_WEBKIT_VP9",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp
        ),
        SettingDescriptor(
            id: "webkit-filters",
            group: .webkitGL,
            titleVI: "Bộ lọc đồ họa GPU trong WebKit",
            titleEN: "WebKit GPU Filters",
            subtitleVI: "Chọn Tắt để vô hiệu hóa bộ lọc GPU WebKit khi chẩn đoán lỗi hiển thị.",
            subtitleEN: "Choose Off to disable WebKit GPU filters while troubleshooting.",
            storage: .liveEnv,
            key: "NVMTL_WEBKIT_DISABLE_FILTERS",
            kind: .toggle(onValue: "0", offValue: "1"),
            effect: .relaunchApp,
            isAdvanced: true
        ),
        SettingDescriptor(
            id: "gl-provoking",
            group: .webkitGL,
            titleVI: "Tương thích bóng phẳng OpenGL",
            titleEN: "OpenGL Provoking Vertex",
            subtitleVI: "Sửa lỗi bóng/màu phẳng trên một số game OpenGL-on-Metal.",
            subtitleEN: "Fix flat-shading artifacts in OpenGL-on-Metal apps.",
            storage: .liveEnv,
            key: "NVMTL_GL_PROVOKING_VERTEX",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .relaunchApp,
            isAdvanced: true
        ),

        // MARK: Kernel Boot-Args (NVRMOpen + NVGeForce — verified from PE_parse_boot_argn)
        SettingDescriptor(
            id: "boot-boost-apps",
            group: .kernel,
            titleVI: "Chế độ ép xung P0 theo App (nvrmboost=apps)",
            titleEN: "App-Driven P0 Boost (nvrmboost=apps)",
            subtitleVI: "Giữ GPU ở mức xung P0 đỉnh ngay khi có ứng dụng đồ họa hoạt động.",
            subtitleEN: "Promote GPU clocks to P0 whenever Metal/GPU apps are active.",
            storage: .bootArgValue,
            key: "nvrmboost",
            kind: .choice([
                EnumOption(value: "apps", label: "apps (Peak P0)", detail: "nvrmboost=apps")
            ]),
            effect: .reboot
        ),
        SettingDescriptor(
            id: "boot-noboost",
            group: .kernel,
            titleVI: "Hạ xung tự động khi rảnh (-nvnoboost)",
            titleEN: "Disable Forced Boost (-nvnoboost)",
            subtitleVI: "Để GSP-RM tự hạ xung về P8 mát & êm quạt khi rảnh (loại trừ với nvrmboost=apps).",
            subtitleEN: "Let GSP-RM dynamically downclock to cool/quiet P8 at idle (mutually exclusive with nvrmboost=apps).",
            storage: .bootArgFlag,
            key: "-nvnoboost",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .reboot
        ),
        SettingDescriptor(
            id: "boot-tgp",
            group: .kernel,
            titleVI: "Mở khóa công suất TGP Laptop (nvrmtgp=1)",
            titleEN: "Notebook Dynamic TGP Boost (nvrmtgp=1)",
            subtitleVI: "Kích hoạt cầu nối TGP động trên laptop RTX khi cắm sạc (chỉ áp dụng laptop; bỏ qua an toàn trên desktop).",
            subtitleEN: "Enable opt-in notebook dynamic TGP boost on AC power (laptop GPUs only; safely ignored on desktop).",
            storage: .bootArgValue,
            key: "nvrmtgp",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .reboot
        ),
        SettingDescriptor(
            id: "boot-bar1",
            group: .kernel,
            titleVI: "Kích thước Resizable BAR1 (nvrmbar1)",
            titleEN: "Resizable BAR1 Size (nvrmbar1)",
            subtitleVI: "Mở rộng cửa sổ BAR1 lúc boot (cần bật Above 4G Decoding & ReBAR trong BIOS).",
            subtitleEN: "Resize PCI BAR1 aperture at boot (requires Above 4G Decoding & Resizable BAR in BIOS).",
            storage: .bootArgValue,
            key: "nvrmbar1",
            kind: .choice([
                EnumOption(value: "max", label: "max (Full ReBAR)")
            ] + (8...14).map { exponent in
                let size = 1 << exponent
                return EnumOption(value: String(size), label: "\(size) MiB")
            }),
            effect: .reboot
        ),
        SettingDescriptor(
            id: "boot-s3fix",
            group: .kernel,
            titleVI: "Khôi phục sau khi ngủ S3",
            titleEN: "S3 sleep and wake recovery",
            subtitleVI: "Đặt 0 để tắt cơ chế khôi phục MUX/EDID/backlight khi ngủ S3.",
            subtitleEN: "Set to 0 to bypass ACPI MUX/EDID/backlight S3 recovery.",
            storage: .bootArgValue,
            key: "nvrms3fix",
            kind: .choice([
                EnumOption(value: "0", label: "0 · Off"),
                EnumOption(value: "1", label: "1 · On")
            ]),
            effect: .reboot
        ),
        SettingDescriptor(
            id: "boot-rmnopreserve",
            group: .kernel,
            titleVI: "Tắt lưu VRAM qua Sleep (-nvrmnopreserve)",
            titleEN: "Disable VRAM Save on Sleep (-nvrmnopreserve)",
            subtitleVI: "Không sao lưu nội dung VRAM ra RAM khi máy ngủ (dùng để chẩn đoán lỗi Sleep).",
            subtitleEN: "Skip preserving VRAM across sleep (troubleshooting sleep/wake issues).",
            storage: .bootArgFlag,
            key: "-nvrmnopreserve",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .reboot,
            isAdvanced: true
        ),
        SettingDescriptor(
            id: "boot-nopreservevram",
            group: .kernel,
            titleVI: "Tắt lưu VRAM qua S3 (-nvnopreservevram)",
            titleEN: "Skip FBSR VRAM Save on S3 (-nvnopreservevram)",
            subtitleVI: "Không sao lưu VRAM ra RAM khi Sleep (chỉ dùng để debug S3).",
            subtitleEN: "Disable sparse FBSR VRAM preservation across S3 sleep (troubleshooting).",
            storage: .bootArgFlag,
            key: "-nvnopreservevram",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .reboot,
            isAdvanced: true
        ),
        SettingDescriptor(
            id: "boot-noshutdown",
            group: .kernel,
            titleVI: "Bỏ qua đóng GSP khi tắt máy (-nvrmnoshutdown)",
            titleEN: "Skip GSP Teardown on Shutdown (-nvrmnoshutdown)",
            subtitleVI: "Bỏ bước đóng GSP/NVKMS lúc tắt máy hoặc khởi động lại (dùng để chẩn đoán lỗi treo khi tắt).",
            subtitleEN: "Skip blocking GSP/NVKMS teardown during shutdown/restart (troubleshooting shutdown hangs).",
            storage: .bootArgFlag,
            key: "-nvrmnoshutdown",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .reboot,
            isAdvanced: true
        ),
        SettingDescriptor(
            id: "boot-dbg",
            group: .kernel,
            titleVI: "Bật nhật ký debug kernel (-nvrmdbg)",
            titleEN: "Kernel Debug Logging (-nvrmdbg)",
            subtitleVI: "Xuất thêm log chẩn đoán từ NVRMOpen & NVGeForce vào unified log.",
            subtitleEN: "Enable verbose diagnostics in NVRMOpen & NVGeForce (Debug builds).",
            storage: .bootArgFlag,
            key: "-nvrmdbg",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .reboot,
            isAdvanced: true
        ),
        SettingDescriptor(
            id: "boot-nomtl",
            group: .kernel,
            titleVI: "Tắt đăng ký Metal Plugin (-nvnomtl)",
            titleEN: "Disable Metal Plugin (-nvnomtl)",
            subtitleVI: "Chế độ cứu hộ: giữ màn hình hoạt động nhưng tắt tăng tốc Metal.",
            subtitleEN: "Safe recovery switch: keep display output while disabling NVMTLDriver.",
            storage: .bootArgFlag,
            key: "-nvnomtl",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .reboot,
            isDangerous: true,
            isAdvanced: true
        ),
        SettingDescriptor(
            id: "boot-nvrmoff",
            group: .kernel,
            titleVI: "Tắt hoàn toàn NVRMOpen (-nvrmoff)",
            titleEN: "Emergency Disable NVRMOpen (-nvrmoff)",
            subtitleVI: "Chế độ cứu hộ khẩn cấp: ngăn NVRMOpen.kext khởi chạy khi boot.",
            subtitleEN: "Emergency recovery flag: prevent NVRMOpen.kext from attaching at boot.",
            storage: .bootArgFlag,
            key: "-nvrmoff",
            kind: .toggle(onValue: "1", offValue: "0"),
            effect: .reboot,
            isDangerous: true,
            isAdvanced: true
        )
    ]

    public static var liveEnvKeys: [String] {
        all.filter { $0.storage == .liveEnv }.map(\.key)
    }

    public static var bootArgDescriptors: [SettingDescriptor] {
        all.filter { $0.storage == .bootArgValue || $0.storage == .bootArgFlag }
    }

    public static func descriptor(forKey key: String) -> SettingDescriptor? {
        all.first { $0.key == key }
    }

    public static let presets: [TuningPreset] = [
        TuningPreset(
            id: "peak-gaming",
            nameVI: "Hiệu năng tối đa",
            nameEN: "Peak Performance",
            summaryVI: "Đề xuất P0 theo ứng dụng, TGP cho laptop và các tối ưu Metal tương thích.",
            summaryEN: "Request P0 for apps, laptop TGP and compatible Metal optimizations.",
            icon: "flame.fill",
            envValues: [
                "NVMTL_COLOR_COMPRESSION": "1",
                "NVMTL_ZCULL": "1",
                "NVMTL_COALESCE_ENCODERS": "1",
                "NVMTL_LAZY_RP_BARRIER": "1",
                "NVMTL_CB_NO_SYNC": "1",
                "NVMTL_NVGEMM": "1"
            ],
            bootValues: [
                "nvrmboost": "apps",
                "nvrmtgp": "1",
                "nvrmbar1": "max"
            ]
        ),
        TuningPreset(
            id: "cool-balanced",
            nameVI: "Mát & Cân bằng",
            nameEN: "Cool & Balanced",
            summaryVI: "Bỏ ép xung khi nghỉ và giữ các tối ưu đồ họa tương thích.",
            summaryEN: "Allow idle downclocking and retain compatible rendering optimizations.",
            icon: "leaf.fill",
            envValues: [
                "NVMTL_COLOR_COMPRESSION": "1",
                "NVMTL_ZCULL": "1",
                "NVMTL_COALESCE_ENCODERS": "1",
                "NVMTL_LAZY_RP_BARRIER": "1"
            ],
            bootValues: [
                "-nvnoboost": "1",
                "nvrmbar1": "max"
            ]
        ),
        TuningPreset(
            id: "safe-compat",
            nameVI: "Ổn định tối đa",
            nameEN: "Safe & Compatible",
            summaryVI: "Tắt các tối ưu mạnh (DCC, ZCULL, gộp encoder, GDQ) để cô lập lỗi hiển thị hoặc crash game.",
            summaryEN: "Disables aggressive optimizations (DCC, ZCULL, coalescing, GDQ) to isolate visual glitches or app crashes.",
            icon: "shield.checkered",
            envValues: [
                "NVMTL_COLOR_COMPRESSION": "0",
                "NVMTL_ZCULL": "0",
                "NVMTL_COALESCE_ENCODERS": "0",
                "NVMTL_LAZY_RP_BARRIER": "0",
                "NVMTL_CB_NO_SYNC": "0",
                "NVMTL_GDQ_DISABLE": "1"
            ],
            bootValues: [:]
        ),
        TuningPreset(
            id: "stock-defaults",
            nameVI: "Mặc định Driver",
            nameEN: "Driver Defaults",
            summaryVI: "Xóa thiết lập NVMTL tùy chỉnh và khôi phục các tham số hiệu năng mặc định của NVDriver.",
            summaryEN: "Clear custom NVMTL settings and restore NVDriver performance defaults.",
            icon: "arrow.counterclockwise",
            envValues: [:],
            bootValues: [:]
        )
    ]
}
