import XCTest
@testable import Guigui

final class BirthplaceTests: XCTestCase {
    func testCurrentCityUsesCatalogueKeysAndDistinguishesSameNameCities() async {
        let beijing = await GuiguiCurrentCity.search(" 北京 ")
        XCTAssertEqual(beijing, [GuiguiCurrentCity(country: "CN", province: "北京市", city: "北京市")])
        let paris = await GuiguiCurrentCity.search("pARis")
        XCTAssertEqual(paris.first?.city, "Paris")
        XCTAssertTrue(paris.contains(GuiguiCurrentCity(country: "FR", province: "Île-de-France", city: "Paris")))
        XCTAssertTrue(paris.contains(GuiguiCurrentCity(country: "US", province: "Texas", city: "Paris")))
        XCTAssertEqual(Set(paris.filter { $0.city == "Paris" }.map(\.displayName)).count,
                       paris.filter { $0.city == "Paris" }.count)
        let unknown = await GuiguiCurrentCity.search("不存在的城市")
        XCTAssertTrue(unknown.isEmpty)
    }

    func testCurrentCityPayloadAndAccountScopedReplacementAndRemoval() throws {
        let a = UUID().uuidString, b = UUID().uuidString
        defer {
            GuiguiCurrentCity.save(nil, for: a)
            GuiguiCurrentCity.save(nil, for: b)
        }
        let hz = GuiguiCurrentCity(country: "CN", province: "浙江省", city: "杭州市")
        let ny = GuiguiCurrentCity(country: "US", province: "New York", city: "New York City")
        let payload = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ny))
        XCTAssertEqual(payload as? [String: String], ["country": "US", "province": "New York", "city": "New York City"])
        GuiguiCurrentCity.save(hz, for: a)
        XCTAssertEqual(GuiguiCurrentCity.saved(for: a), hz)
        XCTAssertNil(GuiguiCurrentCity.saved(for: b))
        GuiguiCurrentCity.save(hz, for: b)
        GuiguiCurrentCity.save(ny, for: a)
        XCTAssertEqual(GuiguiCurrentCity.saved(for: a), ny)
        GuiguiCurrentCity.save(nil, for: a)
        XCTAssertNil(GuiguiCurrentCity.saved(for: a))
        XCTAssertEqual(GuiguiCurrentCity.saved(for: b), hz)
    }

    func testChangingTheProvinceClearsDependentFieldsAndCoordinates() {
        var p = GuiguiProfile()
        p.selectRegion(.country, "CN")
        p.selectRegion(.province, "北京市")
        XCTAssertEqual(p.birth_city, "北京市")
        XCTAssertNil(p.birth_longitude)
        p.selectRegion(.district, "海淀区")
        XCTAssertEqual(p.birthplace, "中国 北京市 海淀区")
        XCTAssertEqual(p.birth_longitude, 116.2977)
        XCTAssertEqual(p.birth_timezone, "Asia/Shanghai")
        p.updateBirthAddress("颐和园路5号")
        XCTAssertNil(p.birth_longitude)
        XCTAssertNil(p.birth_timezone)
        XCTAssertFalse(p.birthplace.contains("颐和园路"))
        p.birth_longitude = 116.310454
        p.birth_timezone = "Asia/Shanghai"
        p.selectRegion(.province, "安徽省")
        XCTAssertNil(p.birth_address)
        XCTAssertNil(p.birth_city)
        XCTAssertNil(p.birth_district)
        XCTAssertNil(p.birth_longitude)
        XCTAssertNil(p.birth_timezone)
        p.selectRegion(.city, "合肥市")
        XCTAssertTrue(p.regionOptions(.district).contains("蜀山区"))
        XCTAssertFalse(p.regionOptions(.district).contains("海淀区"))
        p.selectRegion(.district, "蜀山区")
        XCTAssertEqual(p.birth_timezone, "Asia/Shanghai")
        XCTAssertTrue((116...118).contains(p.birth_longitude ?? 0))
    }

    func testAChangedStreetCannotReuseTheLastLookupOrWrongDistrict() throws {
        var p = GuiguiProfile()
        p.selectRegion(.country, "CN")
        p.selectRegion(.province, "上海市")
        p.selectRegion(.district, "浦东新区")
        let center = try XCTUnwrap(p.birth_longitude)
        p.updateBirthAddress("世纪大道1号")
        XCTAssertEqual(p.birthAddressQuery, "中国 上海市 浦东新区 世纪大道1号")
        XCTAssertTrue(p.matchesBirthRegion(country: "CN", province: nil, city: "上海市", district: "浦东新区", county: nil))
        XCTAssertFalse(p.matchesBirthRegion(country: "CN", province: nil, city: "上海市", district: "黄浦区", county: nil))
        XCTAssertFalse(p.matchesBirthRegion(country: "CN", province: nil, city: "北京市", district: "浦东新区", county: nil))
        XCTAssertFalse(p.matchesBirthRegion(country: "CN", province: nil, city: "上海市", district: nil, county: nil))
        p.birth_longitude = 121.499971
        p.birth_timezone = "Asia/Shanghai"
        let stored = try JSONEncoder().encode(p)
        XCTAssertEqual(try JSONDecoder().decode(GuiguiProfile.self, from: stored), p)
        p.updateBirthAddress("世纪大道11号")
        XCTAssertNil(p.birth_longitude)
        p.updateBirthAddress("")
        XCTAssertEqual(p.birth_longitude, center)
        XCTAssertEqual(p.birth_timezone, "Asia/Shanghai")
        XCTAssertNil(p.birth_address)
    }

    func testLegacyPlaceAndOverseasTimeZones() throws {
        var p = GuiguiProfile(birthplace: "上海", birth_longitude: 121.47)
        p.updateBirthAddress("世纪大道1号")
        XCTAssertEqual(p.birthAddressQuery, "上海 世纪大道1号")
        XCTAssertNil(p.birth_longitude)
        XCTAssertTrue(p.matchesBirthRegion(country: "CN", province: nil, city: "上海市", district: "浦东新区", county: nil))
        p.selectRegion(.country, "CN")
        p.selectRegion(.province, "香港特别行政区")
        XCTAssertEqual(p.regionOptions(.district).count, 18)
        p.selectRegion(.district, "中西区")
        XCTAssertEqual(p.birth_timezone, "Asia/Hong_Kong")
        p.selectRegion(.province, "台湾省")
        p.selectRegion(.city, "台北市")
        p.selectRegion(.district, "信义区")
        XCTAssertEqual(p.birth_timezone, "Asia/Taipei")
        p.selectRegion(.country, "US")
        XCTAssertNil(p.birth_province)
        XCTAssertNil(p.birth_longitude)
        p.selectRegion(.province, "New York")
        p.selectRegion(.city, "New York City")
        XCTAssertEqual(p.birth_timezone, "America/New_York")
        XCTAssertEqual(try XCTUnwrap(p.birth_longitude), -74.006, accuracy: 0.001)
        p.selectRegion(.district, "Manhattan")
        XCTAssertNil(p.birth_longitude)
        p.updateBirthAddress("20 West 34th St")
        XCTAssertTrue(p.birthAddressQuery.contains("Manhattan"))
        p.selectRegion(.country, nil)
        XCTAssertNil(p.birth_timezone)
        XCTAssertNil(p.birth_longitude)
        XCTAssertTrue(p.birthplace.isEmpty)
    }

    func testCatalogueOnlyOffersResolvableCentres() {
        let domestic = BirthRegionCenter.china
        XCTAssertEqual(domestic.count, 34)
        XCTAssertGreaterThan(domestic.values.flatMap(\.values).flatMap(\.values).count, 3_200)
        XCTAssertGreaterThan(BirthRegionCenter.world.count, 230)
        let countries = [domestic] + Array(BirthRegionCenter.world.values)
        let points = countries.flatMap(\.values).flatMap(\.values).flatMap(\.values)
        XCTAssertTrue(points.allSatisfy { (-180...180).contains($0.longitude) })
        for zone in Set(points.map(\.zone)) {
            XCTAssertNotNil(TimeZone(identifier: zone), zone)
        }
    }
}
