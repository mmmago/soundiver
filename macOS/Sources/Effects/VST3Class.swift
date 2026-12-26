import Foundation

/// One class of a VST3 bundle, as its factory or its moduleinfo.json describes it.
struct VST3Class: Codable, Hashable, Sendable {
    let classID: String
    let name: String
    let vendor: String
    let category: String
    let subCategories: [String]

    /// Instruments and controllers are left out. An effect says "Fx", or at least not "Instrument".
    var isEffect: Bool {
        category == "Audio Module Class" && (subCategories.contains("Fx") || !subCategories.contains("Instrument"))
    }

    func plugin(in bundle: URL) -> EffectPlugin {
        EffectPlugin(kind: .vst3(path: bundle.path(percentEncoded: false), classID: classID), name: name, manufacturer: vendor,
                     category: subCategories.filter { $0 != "Fx" }.joined(separator: ", "))
    }

    /// The scanner's output.
    init(scanned info: [String: String]) {
        classID = info["classID"] ?? ""
        name = info["name"] ?? ""
        vendor = info["vendor"] ?? ""
        category = info["category"] ?? ""
        subCategories = (info["subCategories"] ?? "").split(separator: "|").map(String.init)
    }

    /// What VST3 3.7 bundles say of themselves, in Contents/Resources/moduleinfo.json (JSON5: it can have trailing commas).
    static func moduleInfo(_ data: Data) -> [VST3Class]? {
        guard let info = try? JSONSerialization.jsonObject(with: data, options: [.json5Allowed]) as? [String: Any],
              let classes = info["Classes"] as? [[String: Any]] else { return nil }
        let factoryVendor = (info["Factory Info"] as? [String: Any])?["Vendor"] as? String ?? ""
        return classes.map { entry in
            let vendor = entry["Vendor"] as? String ?? ""
            return VST3Class(scanned: [
                "classID": entry["CID"] as? String ?? "",
                "name": entry["Name"] as? String ?? "",
                "vendor": vendor.isEmpty ? factoryVendor : vendor,
                "category": entry["Category"] as? String ?? "",
                "subCategories": (entry["Sub Categories"] as? [String] ?? []).joined(separator: "|"),
            ])
        }
    }
}
