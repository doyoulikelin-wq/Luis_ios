import CoreLocation
import SwiftUI

struct BirthRegionCenter: Decodable, Equatable {
    let longitude: Double
    let zone: String

    typealias Districts = [String: BirthRegionCenter]
    typealias Cities = [String: Districts]
    typealias Provinces = [String: Cities]

    private static func load(_ resource: String) -> [String: Provinces] {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: Provinces].self, from: data)) ?? [:]
    }

    // Keep the larger catalogue off the path of domestic lookups.
    static let china = load("birth-regions")["CN"] ?? [:]
    static let world = load("birth-world")
    static let chinese = Locale(identifier: "zh_CN")
    static func countryName(_ code: String) -> String {
        if code == "CN" { return "中国" }
        return chinese.localizedString(forRegionCode: code) ?? code
    }
}

struct GuiguiCurrentCity: Codable, Equatable, Identifiable {
    let country: String
    let province: String
    let city: String

    var id: [String] { [country, province, city] }
    var region: String {
        let name = BirthRegionCenter.countryName(country)
        return province == city ? name : name + " · " + province
    }
    var displayName: String { country == "CN" ? city : city + " · " + region }

    private static func key(for username: String) -> String { "guigui.currentCity." + username }

    static func saved(for username: String) -> GuiguiCurrentCity? {
        guard let data = UserDefaults.standard.data(forKey: key(for: username)) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    static func save(_ value: Self?, for username: String) {
        let data = value.flatMap { try? JSONEncoder().encode($0) }
        UserDefaults.standard.set(data, forKey: key(for: username))
    }

    private static let domestic = BirthRegionCenter.china.flatMap { province, cities in
        cities.keys.map { Self(country: "CN", province: province, city: $0) }
    }.sorted { $0.city.compare($1.city, locale: BirthRegionCenter.chinese) == .orderedAscending }

    static func search(_ text: String) async -> [Self] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return domestic }
        var catalogue = BirthRegionCenter.world
        catalogue["CN"] = BirthRegionCenter.china
        var exact: [Self] = []
        var matches: [Self] = []
        var regions: [Self] = []
        for (code, provinces) in catalogue {
            if Task.isCancelled { return [] }
            let countryMatches = BirthRegionCenter.countryName(code).contains(query)
            for (province, cities) in provinces {
                let regionMatches = countryMatches || province.localizedStandardContains(query)
                for city in cities.keys {
                    let option = Self(country: code, province: province, city: city)
                    if let range = city.localizedStandardRange(of: query) {
                        if range == city.startIndex..<city.endIndex {
                            exact.append(option)
                        } else {
                            matches.append(option)
                        }
                    } else if regionMatches {
                        regions.append(option)
                    }
                }
            }
        }
        func ordered(_ lhs: Self, _ rhs: Self) -> Bool {
            (lhs.city, lhs.country, lhs.province) < (rhs.city, rhs.country, rhs.province)
        }
        return exact.sorted(by: ordered) + matches.sorted(by: ordered) + regions.sorted(by: ordered)
    }
}

enum BirthRegionLevel: String, CaseIterable, Identifiable {
    case country, province, city, district
    var id: String { rawValue }
    var title: String {
        switch self {
        case .country: "国家或地区"
        case .province: "省份 / 直辖市"
        case .city: "市"
        case .district: "区 / 县"
        }
    }
    func label(_ code: String) -> String {
        self == .country ? BirthRegionCenter.countryName(code) : code
    }
}

extension GuiguiProfile {
    var regions: BirthRegionCenter.Provinces {
        guard let country = birth_country else { return [:] }
        return country == "CN" ? BirthRegionCenter.china : BirthRegionCenter.world[country] ?? [:]
    }

    private var cities: BirthRegionCenter.Cities { regions[birth_province ?? ""] ?? [:] }
    private var districts: BirthRegionCenter.Districts { cities[birth_city ?? ""] ?? [:] }
    var regionCenter: BirthRegionCenter? {
        if birth_district == nil && districts.count > 1 { return nil }
        return districts[birth_district ?? ""]
    }

    func selectedRegion(_ level: BirthRegionLevel) -> String? {
        switch level {
        case .country: birth_country
        case .province: birth_province
        case .city: birth_city
        case .district: birth_district
        }
    }

    func regionOptions(_ level: BirthRegionLevel) -> [String] {
        let options: [String]
        switch level {
        case .country:
            let codes = BirthRegionCenter.world.keys
            return ["CN"] + codes.sorted {
                level.label($0).compare(level.label($1), locale: BirthRegionCenter.chinese) == .orderedAscending
            }
        case .province: options = Array(regions.keys)
        case .city: options = Array(cities.keys)
        case .district: options = districts.keys.filter { !$0.isEmpty }
        }
        return options.sorted { $0.compare($1, locale: BirthRegionCenter.chinese) == .orderedAscending }
    }

    mutating func selectRegion(_ level: BirthRegionLevel, _ name: String?) {
        guard name != selectedRegion(level) || (level == .country && name == nil) else { return }
        if level == .country { birth_country = name }
        if level == .country || level == .province { birth_province = level == .province ? name : nil }
        if level != .district { birth_city = level == .city ? name : nil }
        birth_district = level == .district ? name : nil
        if name != nil {
            if level == .country && regions.count == 1 { birth_province = regions.keys.first }
            if (level == .country || level == .province) && cities.count == 1 { birth_city = cities.keys.first }
            if level != .district, districts.count == 1, let only = districts.keys.first, !only.isEmpty {
                birth_district = only
            }
        }
        let parts = [birth_country.map(BirthRegionCenter.countryName), birth_province, birth_city, birth_district]
        var path: [String] = []
        for part in parts.compactMap({ $0 }) where part != path.last { path.append(part) }
        birthplace = path.joined(separator: " ")
        updateBirthAddress("")
    }

    mutating func updateBirthAddress(_ address: String) {
        birth_address = address.isEmpty ? nil : address
        // Never carry a lookup result over to a new address. Clearing the detail
        // reverts to the selected administrative centre, if one is known.
        let center = address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? regionCenter : nil
        birth_longitude = center?.longitude
        birth_timezone = center?.zone
    }

    var birthAddressQuery: String {
        if let code = birth_country, code != "CN" {
            let country = Locale(identifier: "en_US").localizedString(forRegionCode: code) ?? code
            return [birth_address, birth_district, birth_city, birth_province, country]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }.joined(separator: ", ")
        }
        return [birthplace, birth_address ?? ""].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    func matchesBirthRegion(country: String?, province: String?, city: String?, district: String?, county: String?) -> Bool {
        guard let birth_country else {
            // Legacy profiles have a single city field.
            guard let city, city.hasSuffix("市"), birthplace.unicodeScalars.contains(where: { $0.properties.isIdeographic }) else { return true }
            return birthplace.contains(city.dropLast())
        }
        guard let country else { return false }
        if birth_country == "CN" {
            // Domestic providers return CN for all four time zones. Other
            // providers can return the corresponding ISO region instead.
            let alternate = ["香港特别行政区":"HK", "澳门特别行政区":"MO", "台湾省":"TW"][birth_province ?? ""]
            guard country == "CN" || country == alternate else { return false }
            let fields = [province, city, district, county].compactMap { $0 }
            if let province, province != birth_province, !fields.contains(birth_province ?? "") { return false }
            if let city, city != birth_city, !fields.contains(birth_city ?? "") { return false }
            guard let birth_district else { return false }
            return fields.contains(birth_district)
        }
        guard country == birth_country else { return false }
        func normalized(_ text: String) -> String {
            text.replacingOccurrences(of: " City$", with: "", options: .regularExpression)
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
        if let city, let birth_city, normalized(city) != normalized(birth_city) { return false }
        if let birth_district {
            let fields = [district, county].compactMap { $0 }.map(normalized)
            if !fields.isEmpty && !fields.contains(normalized(birth_district)) { return false }
        }
        return true
    }

    func geocodedCenter(_ result: CLPlacemark) -> BirthRegionCenter? {
        guard let point = result.location, CLLocationCoordinate2DIsValid(point.coordinate),
              matchesBirthRegion(country: result.isoCountryCode, province: result.administrativeArea,
                  city: result.locality, district: result.subLocality, county: result.subAdministrativeArea) else { return nil }
        if let detail = birth_address, !detail.trimmingCharacters(in: .whitespaces).isEmpty,
           result.thoroughfare == nil {
            guard let name = result.name, !birthplace.contains(name) else { return nil }
        }
        if birth_country != "CN", let expected = regionCenter?.zone,
           let actual = result.timeZone, actual.identifier != expected { return nil }
        guard let zone = regionCenter?.zone ?? result.timeZone?.identifier else { return nil }
        return BirthRegionCenter(longitude: point.coordinate.longitude, zone: zone)
    }
}

struct GuiguiBirthplaceEditor: View {
    @Environment(\.colorScheme) private var scheme
    @Binding var form: GuiguiProfile
    @Binding var queryInFlight: Bool
    @State private var issue: String?
    @FocusState private var editingAddress: Bool

    var body: some View {
        Section {
            if form.birth_country == nil && !form.birthplace.isEmpty {
                LabeledContent("已保存") {
                    Text(form.birthplace).foregroundStyle(GuiguiStyle.secondary)
                }.font(GuiguiType.text(.body))
            }
            ForEach(BirthRegionLevel.allCases) { level in
                selector(level)
            }
            HStack {
                TextField(guiguiPrompt: "详细地址（选填）", text: Binding(
                    get: { form.birth_address ?? "" },
                    set: { value in form.updateBirthAddress(value); issue = nil }
                ), axis: .vertical)
                .font(GuiguiType.text(.body))
                .focused($editingAddress)
                .lineLimit(1...3)
                .accessibilityIdentifier("profile.address")
                Button(queryInFlight ? "查询中…" : "确认经度") {
                    editingAddress = false
                    Task { await confirm() }
                }
                .font(GuiguiType.text(.body))
                .fixedSize()
                .buttonStyle(.borderless)
                .accessibilityIdentifier("profile.confirmLongitude")
                .disabled(queryInFlight || !canConfirm)
            }
            LabeledContent("出生时区") {
                Text(displayedZone).foregroundStyle(GuiguiStyle.secondary)
            }.font(GuiguiType.text(.body)).accessibilityIdentifier("profile.timezone")
            LabeledContent("出生地经度") {
                Text(form.birth_longitude.map { String(format: "%.5f°", $0) } ?? "待匹配")
                    .foregroundStyle(GuiguiStyle.secondary)
            }.font(GuiguiType.text(.body).monospacedDigit()).accessibilityIdentifier("profile.longitude")
            if let issue {
                Text(issue).font(GuiguiType.text(.footnote))
                    .foregroundStyle(scheme == .dark ? Color.orange : Color(red: 0.59, green: 0.29, blue: 0.04))
            } else if form.birth_longitude == nil {
                Text("选择出生地区可自动匹配。填写详细地址后，点「确认经度」查询。")
                    .font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
            } else if form.regionCenter?.longitude == form.birth_longitude && form.birth_address == nil {
                Text("当前采用地区中心的近似经度。可填写详细地址，再确认经度。")
                    .font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
            }
        } header: {
            Text("出生地").font(GuiguiType.text(.footnote, emphasis: true))
        }
    }

    private var displayedZone: String {
        guard !form.birthplace.isEmpty, let value = form.birth_timezone, !value.isEmpty else { return "待匹配" }
        return value
    }

    private var canConfirm: Bool {
        if form.birth_country == nil { return !form.birthplace.isEmpty }
        if form.birth_country == "CN" { return form.birth_district != nil }
        return form.birth_city != nil
    }

    private func choose(_ level: BirthRegionLevel, _ name: String?) {
        form.selectRegion(level, name)
        issue = nil
    }

    @ViewBuilder private func selector(_ level: BirthRegionLevel) -> some View {
        let value = form.selectedRegion(level).map(level.label) ?? "请选择"
        let enabled = switch level {
        case .country: true
        case .province: form.birth_country != nil
        case .city: form.birth_province != nil
        case .district: form.birth_city != nil
        }
        let label = LabeledContent(level.title) {
            Text(value).foregroundColor(enabled ? GuiguiStyle.secondary : nil)
        }
        .font(GuiguiType.text(.body))
        .contentShape(Rectangle())
        Group {
            if form.birth_country == "CN" && level != .country {
                Menu {
                    ForEach(form.regionOptions(level), id: \.self) { name in
                        Button(name) { choose(level, name) }.font(GuiguiType.text(.body))
                    }
                    Button("暂不填写") { choose(level, nil) }.font(GuiguiType.text(.body))
                } label: { label }
            } else {
                NavigationLink {
                    BirthRegionList(level: level, options: form.regionOptions(level)) { choose(level, $0) }
                } label: { label }
            }
        }
        .disabled(!enabled)
        .accessibilityIdentifier("profile." + level.id)
    }

    @MainActor private func confirm() async {
        let query = form.birthAddressQuery
        guard canConfirm, !queryInFlight else { return }
        queryInFlight = true
        issue = nil
        defer { queryInFlight = false }
        do {
            let locale = (form.birth_country ?? "CN") == "CN" ? BirthRegionCenter.chinese : Locale(identifier: "en_US")
            let matches = try await CLGeocoder().geocodeAddressString(query, in: nil, preferredLocale: locale)
            guard form.birthAddressQuery == query else { return }
            let results = matches.compactMap(form.geocodedCenter)
            guard results.count == 1, let result = results.first else {
                issue = "未能唯一定位，请补充街道或门牌号后重试。"
                return
            }
            form.birth_longitude = result.longitude
            form.birth_timezone = result.zone
        } catch {
            if form.birthAddressQuery == query { issue = "地址查询失败，请检查地址或网络后重试。" }
        }
    }
}

private struct BirthRegionList: View {
    let level: BirthRegionLevel
    let options: [String]
    let choose: (String?) -> Void
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if search.isEmpty {
                Button("暂不填写") { choose(nil); dismiss() }
                    .font(GuiguiType.text(.body)).foregroundStyle(GuiguiStyle.secondary)
            }
            ForEach(filtered, id: \.self) { value in
                Button(level.label(value)) { choose(value); dismiss() }.font(GuiguiType.text(.body))
            }
            if level != .country, !input.isEmpty, !options.contains(input) {
                Button("使用“\(input)”") { choose(input); dismiss() }.font(GuiguiType.text(.body))
            }
        }
        .searchable(text: $search, prompt: Text(level == .country ? "搜索国家或地区" : "搜索或输入地名")
            .font(GuiguiType.text(.body)).foregroundColor(GuiguiStyle.secondary))
        .guiguiInlineTitle(level.title)
    }

    private var input: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var filtered: [String] {
        if input.isEmpty { return options }
        return options.filter { $0.localizedStandardContains(input) || level.label($0).localizedStandardContains(input) }
    }
}
