// Writes src/zones.blood: the countries and cities of the time zones, named as macOS names them. Usage: swift scripts/zones.swift
import Foundation

/// Large countries are told by their capital or largest city, not by the first place in the list.
let main = ["US": "America/New_York", "RU": "Europe/Moscow", "CA": "America/Toronto", "AU": "Australia/Sydney", "BR": "America/Sao_Paulo", "PT": "Europe/Lisbon", "ES": "Europe/Madrid", "MX": "America/Mexico_City", "KZ": "Asia/Almaty", "ID": "Asia/Jakarta", "CN": "Asia/Shanghai", "NZ": "Pacific/Auckland", "CL": "America/Santiago", "DE": "Europe/Berlin"]
let tongues = ["en", "uk", "ru"].map(Locale.init(identifier:))
var rows: [String] = []
func add(_ zone: String, _ names: [String], _ also: String? = nil) {
    // The last name is left out when it is the English one.
    let more = also.flatMap { names[0].caseInsensitiveCompare($0) == .orderedSame ? nil : $0 }
    rows.append(([zone] + names + (more.map { [$0] } ?? [])).joined(separator: "|"))
}

var seen = Set<String>()
for line in try String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8).split(separator: "\n") where !line.hasPrefix("#") {
    let parts = line.split(separator: "\t").map(String.init)
    guard parts.count > 2, seen.insert(parts[0]).inserted else { continue }
    add(main[parts[0]] ?? parts[2], tongues.map { $0.localizedString(forRegionCode: parts[0]) ?? "" })
}
let writers = tongues.map { l in let f = DateFormatter(); f.locale = l; f.dateFormat = "VVV"; return f }
for zone in TimeZone.knownTimeZoneIdentifiers where zone.contains("/") {
    add(zone, writers.map { $0.timeZone = TimeZone(identifier: zone); return $0.string(from: Date()) }, zone.split(separator: "/").last!.replacingOccurrences(of: "_", with: " "))
}
let out = """
/// The countries and cities of the time zones. Written by scripts/zones.swift, so change it there.
/// The names come from the Unicode CLDR, © Unicode, Inc., under the Unicode License v3 (unicode.org/license.txt).
namespace blouncher

/// The zone, then the names in English, Ukrainian and Russian, then one more.
const ZONES: [str; \(rows.count)] = [

"""
try (out + rows.map { "    \"\($0)\"\n" }.joined() + "]\n").write(toFile: "src/zones.blood", atomically: true, encoding: .utf8)
print(rows.count, "places")
