import Foundation

/// Throwaway settings for the self-test and the render probes. They live in
/// memory only, so a run neither touches the person's own settings nor leaves
/// a preferences file behind. Two stores never share values, whatever their name.
///
/// Every reader and writer is overridden, because the built-in ones go to the
/// system's preferences service without asking `object(forKey:)`.
final class ScratchDefaults: UserDefaults {
    private var values: [String: Any] = [:]

    static func make(_ name: String) -> UserDefaults { ScratchDefaults(suiteName: "scratch.\(name)")! }

    override func object(forKey k: String) -> Any? { values[k] }
    override func string(forKey k: String) -> String? { values[k] as? String }
    override func array(forKey k: String) -> [Any]? { values[k] as? [Any] }
    override func stringArray(forKey k: String) -> [String]? { values[k] as? [String] }
    override func dictionary(forKey k: String) -> [String: Any]? { values[k] as? [String: Any] }
    override func data(forKey k: String) -> Data? { values[k] as? Data }
    override func bool(forKey k: String) -> Bool { (values[k] as? NSNumber)?.boolValue ?? false }
    override func integer(forKey k: String) -> Int { (values[k] as? NSNumber)?.intValue ?? 0 }
    override func double(forKey k: String) -> Double { (values[k] as? NSNumber)?.doubleValue ?? 0 }
    override func float(forKey k: String) -> Float { (values[k] as? NSNumber)?.floatValue ?? 0 }

    override func set(_ v: Any?, forKey k: String) { values[k] = v }
    override func set(_ v: Bool, forKey k: String) { values[k] = v }
    override func set(_ v: Int, forKey k: String) { values[k] = v }
    override func set(_ v: Double, forKey k: String) { values[k] = v }
    override func set(_ v: Float, forKey k: String) { values[k] = v }
    override func removeObject(forKey k: String) { values[k] = nil }
}
