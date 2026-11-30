import Foundation

struct DeviceProfile: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String = "新测试环境"
    var deviceModel: String = "iPhone Duo" {
        didSet {
            guard oldValue != deviceModel, let hardware = Self.hardwareByModel[deviceModel] else { return }
            productType = hardware.product
            hwModelStr = hardware.board
        }
    }

    static let hardwareByModel: [String: (product: String, board: String)] = [
        "iPhone 12 mini": ("iPhone13,1", "D52gAP"),
        "iPhone 12": ("iPhone13,2", "D53gAP"),
        "iPhone 12 Pro": ("iPhone13,3", "D53pAP"),
        "iPhone 12 Pro Max": ("iPhone13,4", "D54pAP"),
        "iPhone 13 mini": ("iPhone14,4", "D16AP"),
        "iPhone 13": ("iPhone14,5", "D17AP"),
        "iPhone 13 Pro": ("iPhone14,2", "D63AP"),
        "iPhone 13 Pro Max": ("iPhone14,3", "D64AP"),
        "iPhone SE (3rd generation)": ("iPhone14,6", "D49AP"),
        "iPhone 14": ("iPhone14,7", "D27AP"),
        "iPhone 14 Plus": ("iPhone14,8", "D28AP"),
        "iPhone 14 Pro": ("iPhone15,2", "D73AP"),
        "iPhone 14 Pro Max": ("iPhone15,3", "D74AP"),
        "iPhone 15": ("iPhone15,4", "D37AP"),
        "iPhone 15 Plus": ("iPhone15,5", "D38AP"),
        "iPhone 15 Pro": ("iPhone16,1", "D83AP"),
        "iPhone 15 Pro Max": ("iPhone16,2", "D84AP"),
        "iPhone 16": ("iPhone17,3", "D47AP"),
        "iPhone 16 Plus": ("iPhone17,4", "D48AP"),
        "iPhone 16 Pro": ("iPhone17,1", "D93AP"),
        "iPhone 16 Pro Max": ("iPhone17,2", "D94AP"),
        "iPhone 16e": ("iPhone17,5", "V59AP"),
        "iPhone 17": ("iPhone18,3", "V57AP"),
        "iPhone Air": ("iPhone18,4", "D23AP"),
        "iPhone 17 Pro": ("iPhone18,1", "V53AP"),
        "iPhone 17 Pro Max": ("iPhone18,2", "V54AP"),
        "iPhone 17e": ("iPhone18,5", "V159AP"),
        "iPhone 18 Pro": ("iPhone19,2", "V63AP"),
        "iPhone 18 Pro Max": ("iPhone19,7", "V64sAP"),
        "iPhone Duo": ("iPhone19,4", "V68AP")
    ]
    var iosVersion: String = "27.2.1"
    var iosBuildVersion: String { Self.buildVersionByIOSVersion[iosVersion] ?? "" }
    var language: String = "zh-Hans"
    var region: String = "CN"
    var timeZone: String = "Asia/Shanghai"
    var latitude: Double = 31.2304
    var longitude: Double = 121.4737
    var network: String = "Wi-Fi"
    var batteryPercent: Int = 85
    var memoryGB: Int = 4
    var testIdentifier: String = UUID().uuidString
    var serialNumber: String? = nil
    var imei: String? = nil
    var meid: String? = nil
    var wifiAddress: String? = nil
    var bluetoothAddress: String? = nil
    var uniqueDeviceID: String? = nil
    var productId: String? = nil
    var uniqueChipId: String? = nil
    var productType: String? = "iPhone19,4"
    var hwModelStr: String? = "V68AP"
    var idfa: String? = nil
    var idfv: String? = nil
    var phoneNumber: String? = nil
    var uniqueDeviceIDData: Bool? = nil
    var wifiAddressData: Bool? = nil
    var bluetoothAddressData: Bool? = nil
    var updatedAt: Date = Date()

    var hookConfiguration: [String: Any] {
        var values: [String: Any] = [:]
        let fields: [(String, String?)] = [
            ("SerialNumber", serialNumber),
            ("InternationalMobileEquipmentIdentity", imei),
            ("MobileEquipmentIdentifier", meid),
            ("WifiAddress", wifiAddress),
            ("BluetoothAddress", bluetoothAddress),
            ("UniqueDeviceID", uniqueDeviceID),
            ("ProductId", productId),
            ("UniqueChipId", uniqueChipId),
            ("ProductType", productType),
            ("HWModelStr", hwModelStr),
            ("IDFA", idfa),
            ("IDFV", idfv),
            ("PhoneNumber", phoneNumber)
        ]
        for (key, value) in fields {
            if let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                values[key] = value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if let hardware = Self.hardwareByModel[deviceModel] {
            values["ProductType"] = hardware.product
            values["HWModelStr"] = hardware.board
        }
        values["ProductVersion"] = iosVersion
        if !iosBuildVersion.isEmpty { values["BuildVersion"] = iosBuildVersion }
        if let uniqueDeviceIDData { values["UniqueDeviceIDData"] = uniqueDeviceIDData }
        if let wifiAddressData { values["WifiAddressData"] = wifiAddressData }
        if let bluetoothAddressData { values["BluetoothAddressData"] = bluetoothAddressData }
        values["BatteryPercent"] = batteryPercent
        values["MemoryGB"] = memoryGB
        values["Language"] = language
        values["Region"] = region
        values["TimeZone"] = timeZone
        values["Network"] = network
        values["Latitude"] = latitude
        values["Longitude"] = longitude
        return values
    }

    var isHookConfigurationReady: Bool {
        guard let value = uniqueDeviceID?.trimmingCharacters(in: .whitespacesAndNewlines),
              value.count == 40,
              value.range(of: "^[0-9A-Fa-f]{40}$", options: .regularExpression) != nil else { return false }
        return true
    }

    static let deviceModels = [
        "iPhone 12 mini",
        "iPhone 12",
        "iPhone 12 Pro",
        "iPhone 12 Pro Max",
        "iPhone 13 mini",
        "iPhone 13",
        "iPhone 13 Pro",
        "iPhone 13 Pro Max",
        "iPhone SE (3rd generation)",
        "iPhone 14",
        "iPhone 14 Plus",
        "iPhone 14 Pro",
        "iPhone 14 Pro Max",
        "iPhone 15",
        "iPhone 15 Plus",
        "iPhone 15 Pro",
        "iPhone 15 Pro Max",
        "iPhone 16",
        "iPhone 16 Plus",
        "iPhone 16 Pro",
        "iPhone 16 Pro Max",
        "iPhone 16e",
        "iPhone 17",
        "iPhone Air",
        "iPhone 17 Pro",
        "iPhone 17 Pro Max",
        "iPhone 17e",
        "iPhone 18 Pro",
        "iPhone 18 Pro Max",
        "iPhone Duo"
    ]
    static let iosVersions = [
        "16.2",
        "16.3",
        "16.3.1",
        "16.4",
        "16.4.1",
        "16.5",
        "16.5.1",
        "16.6",
        "16.6.1",
        "16.7",
        "16.7.1",
        "16.7.2",
        "16.7.3",
        "16.7.4",
        "16.7.5",
        "16.7.6",
        "16.7.7",
        "16.7.8",
        "16.7.9",
        "16.7.10",
        "16.7.11",
        "16.7.12",
        "16.7.13",
        "16.7.14",
        "16.7.15",
        "16.7.16",
        "17.0",
        "17.0.1",
        "17.0.2",
        "17.0.3",
        "17.1",
        "17.1.1",
        "17.1.2",
        "17.2",
        "17.2.1",
        "17.3",
        "17.3.1",
        "17.4",
        "17.4.1",
        "17.5",
        "17.5.1",
        "17.5.2",
        "17.6",
        "17.6.1",
        "17.7",
        "17.7.1",
        "17.7.2",
        "17.7.3",
        "18.0",
        "18.0.1",
        "18.1",
        "18.1.1",
        "18.2",
        "18.2.1",
        "18.3",
        "18.3.1",
        "18.3.2",
        "18.4",
        "18.4.1",
        "18.5",
        "18.6",
        "18.6.1",
        "18.6.2",
        "18.7",
        "18.7.1",
        "18.7.2",
        "18.7.3",
        "18.7.4",
        "18.7.5",
        "18.7.6",
        "18.7.7",
        "18.7.8",
        "18.7.9",
        "18.7.10",
        "18.7.11",
        "18.7.12",
        "26.0",
        "26.0.1",
        "26.1",
        "26.2",
        "26.2.1",
        "26.3",
        "26.3.1",
        "26.4",
        "26.4.1",
        "26.4.2",
        "26.5",
        "26.5.1",
        "26.5.2",
        "26.6",
        "26.6.1",
        "26.6.2",
        "26.7",
        "26.7.1",
        "26.7.2",
        "26.7.3",
        "27.0",
        "27.0.1",
        "27.1",
        "27.2",
        "27.2.1"
    ]
    static let buildVersionByIOSVersion: [String: String] = [
        "16.2": "20C65",
        "16.3": "20D47",
        "16.3.1": "20D67",
        "16.4": "20E247",
        "16.4.1": "20E252",
        "16.5": "20F66",
        "16.5.1": "20F75",
        "16.6": "20G75",
        "16.6.1": "20G81",
        "16.7": "20H19",
        "16.7.1": "20H30",
        "16.7.2": "20H115",
        "16.7.3": "20H232",
        "16.7.4": "20H240",
        "16.7.5": "20H307",
        "16.7.6": "20H320",
        "16.7.7": "20H330",
        "16.7.8": "20H343",
        "16.7.9": "20H348",
        "16.7.10": "20H350",
        "16.7.11": "20H360",
        "16.7.12": "20H364",
        "16.7.13": "20H365",
        "16.7.14": "20H370",
        "16.7.15": "20H380",
        "16.7.16": "20H392",
        "17.0": "21A329",
        "17.0.1": "21A340",
        "17.0.2": "21A351",
        "17.0.3": "21A360",
        "17.1": "21B74",
        "17.1.1": "21B91",
        "17.1.2": "21B101",
        "17.2": "21C62",
        "17.2.1": "21C66",
        "17.3": "21D50",
        "17.3.1": "21D61",
        "17.4": "21E219",
        "17.4.1": "21E236",
        "17.5": "21F79",
        "17.5.1": "21F90",
        "17.5.2": "21F101",
        "17.6": "21G80",
        "17.6.1": "21G101",
        "17.7": "21H16",
        "17.7.1": "21H216",
        "17.7.2": "21H221",
        "17.7.3": "21H312",
        "18.0": "22A3354",
        "18.0.1": "22A3370",
        "18.1": "22B83",
        "18.1.1": "22B91",
        "18.2": "22C152",
        "18.2.1": "22C161",
        "18.3": "22D63",
        "18.3.1": "22D72",
        "18.3.2": "22D82",
        "18.4": "22E240",
        "18.4.1": "22E252",
        "18.5": "22F76",
        "18.6": "22G86",
        "18.6.1": "22G90",
        "18.6.2": "22G100",
        "18.7": "22H20",
        "18.7.1": "22H31",
        "18.7.2": "22H124",
        "18.7.3": "22H217",
        "18.7.4": "22H218",
        "18.7.5": "22H311",
        "18.7.6": "22H320",
        "18.7.7": "22H333",
        "18.7.8": "22H352",
        "18.7.9": "22H355",
        "18.7.10": "22H374",
        "18.7.11": "22H384",
        "18.7.12": "22H390",
        "26.0": "23A341",
        "26.0.1": "23A355",
        "26.1": "23B85",
        "26.2": "23C55",
        "26.2.1": "23C71",
        "26.3": "23D127",
        "26.3.1": "23D8133",
        "26.4": "23E246",
        "26.4.1": "23E254",
        "26.4.2": "23E261",
        "26.5": "23F77",
        "26.5.1": "23F81",
        "26.5.2": "23F84",
        "26.6": "23G71",
        "26.6.1": "23G83",
        "26.6.2": "23G90",
        "26.7": "23H24",
        "26.7.1": "23H30",
        "26.7.2": "23H128",
        "26.7.3": "23H131",
        "27.0": "24A437",
        "27.0.1": "24A446",
        "27.1": "24A94425",
        "27.2": "24B119",
        "27.2.1": "24B156"
    ]
    static let languages = ["zh-Hans"]
    static let regions = ["CN"]
    static let timeZones = ["Asia/Shanghai"]
    static let networkTypes = ["Wi-Fi", "蜂窝网络"]


    static func languageDisplay(_ code: String) -> String {
        let name: String
        switch code {
        case "zh-Hans": name = "简体中文"
        case "zh-Hant": name = "繁体中文"
        case "en": name = "英语"
        case "ja": name = "日语"
        case "ko": name = "韩语"
        default: return code
        }
        return "\(name)（\(code)）"
    }

    static func regionDisplay(_ code: String) -> String {
        let name: String
        switch code {
        case "CN": name = "中国大陆"
        case "US": name = "美国"
        case "JP": name = "日本"
        case "KR": name = "韩国"
        case "GB": name = "英国"
        case "HK": name = "中国香港"
        case "TW": name = "中国台湾"
        default: return code
        }
        return "\(name)（\(code)）"
    }

    static func timeZoneDisplay(_ identifier: String) -> String {
        let name: String
        switch identifier {
        case "Asia/Shanghai": name = "中国标准时间 · 上海"
        case "Asia/Tokyo": name = "日本标准时间 · 东京"
        case "America/New_York": name = "美国东部时间 · 纽约"
        case "Europe/London": name = "英国时间 · 伦敦"
        case "Asia/Seoul": name = "韩国标准时间 · 首尔"
        default: return identifier
        }
        return "\(name)（\(identifier)）"
    }
}

struct ProfileArchive: Codable {
    var formatVersion: Int = 2
    var exportedAt: Date = Date()
    var profiles: [DeviceProfile]
    var managedApps: [ManagedApp]?
}


struct ManagedApp: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var bundleIdentifier: String
    var profileID: UUID
}


struct ProfileAppOption: Identifiable, Equatable {
    let name: String
    let bundleIdentifier: String
    var id: String { bundleIdentifier }
}
