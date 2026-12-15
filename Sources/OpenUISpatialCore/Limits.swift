import Foundation

/// Hard safety and resource bounds enforced on both streaming (`push`) and batch (`parse`) entrypoints.
public struct SpatialLimits: Sendable, Equatable {
    /// Maximum accepted source text size in UTF-8 bytes.
    public let maxSourceBytes: Int
    /// Maximum number of top-level statements parsed from a single program.
    public let maxStatements: Int
    /// Maximum number of 3D spatial nodes produced in a single scene graph.
    public let maxNodes: Int
    /// Maximum number of data points / series elements in any 3D chart (prevents sparse-series OOM).
    public let maxSeriesLength: Int
    /// Maximum recursion depth for expression evaluation and tree layout.
    public let maxEvaluationDepth: Int
    /// Maximum number of elements allowed in an evaluated array literal or `@Each` expansion.
    public let maxArrayLength: Int
    /// Maximum UTF-8 byte length of any single string literal or rendered text attachment.
    public let maxStringLength: Int

    public init(
        maxSourceBytes: Int = 262_144,
        maxStatements: Int = 1_024,
        maxNodes: Int = 512,
        maxSeriesLength: Int = 128,
        maxEvaluationDepth: Int = 64,
        maxArrayLength: Int = 2_048,
        maxStringLength: Int = 16_384
    ) {
        self.maxSourceBytes = max(1, maxSourceBytes)
        self.maxStatements = max(1, maxStatements)
        self.maxNodes = max(1, maxNodes)
        self.maxSeriesLength = max(1, maxSeriesLength)
        self.maxEvaluationDepth = max(4, maxEvaluationDepth)
        self.maxArrayLength = max(1, maxArrayLength)
        self.maxStringLength = max(16, maxStringLength)
    }

    public static let `default` = SpatialLimits()
}

/// Trap-free numeric conversion utilities for untrusted LLM/program inputs.
public enum SafeNumerics {
    /// Converts an arbitrary `Double` to `Int` safely: rejects `NaN` and `±Infinity` and clamps
    /// to `[minValue, maxValue]` before casting so Swift never traps at runtime.
    public static func safeInt(
        _ value: Double,
        default defaultValue: Int = 0,
        min minValue: Int = Int.min / 2,
        max maxValue: Int = Int.max / 2
    ) -> Int {
        guard value.isFinite else { return defaultValue }
        let lower = Swift.min(minValue, maxValue)
        let upper = Swift.max(minValue, maxValue)
        let clamped = Swift.min(Swift.max(value.rounded(.towardZero), Double(lower)), Double(upper))
        guard clamped.isFinite else { return defaultValue }
        return Int(clamped)
    }

    /// Converts an arbitrary `Double` to a finite clamped `Float`.
    public static func safeFloat(
        _ value: Double,
        default defaultValue: Float = 0,
        min minValue: Float = -1_000_000,
        max maxValue: Float = 1_000_000
    ) -> Float {
        guard value.isFinite else { return defaultValue }
        let f = Float(value)
        guard f.isFinite else { return defaultValue }
        let lower = Swift.min(minValue, maxValue)
        let upper = Swift.max(minValue, maxValue)
        return Swift.min(Swift.max(f, lower), upper)
    }

    /// Safe division matching OpenUI Lang 1.0 (division by zero yields 0, non-finite yields 0).
    public static func safeDivide(_ lhs: Double, _ rhs: Double) -> Double {
        guard lhs.isFinite, rhs.isFinite, rhs != 0 else { return 0 }
        let result = lhs / rhs
        return result.isFinite ? result : 0
    }

    /// Safe modulo matching OpenUI Lang 1.0 (divisor 0 yields 0, non-finite yields 0).
    public static func safeModulo(_ lhs: Double, _ rhs: Double) -> Double {
        guard lhs.isFinite, rhs.isFinite, rhs != 0 else { return 0 }
        let result = lhs.truncatingRemainder(dividingBy: rhs)
        return result.isFinite ? result : 0
    }
}

/// Validated RGBA color representation (0...1 components).
public struct SpatialRGBA: Sendable, Equatable, Hashable, Codable {
    public let r: Float
    public let g: Float
    public let b: Float
    public let a: Float

    public init(r: Float, g: Float, b: Float, a: Float = 1.0) {
        self.r = min(max(r.isFinite ? r : 0, 0), 1)
        self.g = min(max(g.isFinite ? g : 0, 0), 1)
        self.b = min(max(b.isFinite ? b : 0, 0), 1)
        self.a = min(max(a.isFinite ? a : 1, 0), 1)
    }

    public static let accentBlue = SpatialRGBA(r: 0.22, g: 0.56, b: 0.98, a: 1.0)
    public static let emerald = SpatialRGBA(r: 0.16, g: 0.78, b: 0.52, a: 1.0)
    public static let amber = SpatialRGBA(r: 0.96, g: 0.68, b: 0.18, a: 1.0)
    public static let coralRed = SpatialRGBA(r: 0.93, g: 0.31, b: 0.33, a: 1.0)
    public static let violet = SpatialRGBA(r: 0.58, g: 0.42, b: 0.98, a: 1.0)
    public static let cyan = SpatialRGBA(r: 0.14, g: 0.78, b: 0.88, a: 1.0)
    public static let glassPanel = SpatialRGBA(r: 0.12, g: 0.14, b: 0.20, a: 0.72)
    public static let cardSurface = SpatialRGBA(r: 0.16, g: 0.19, b: 0.27, a: 0.88)
    public static let slateNeutral = SpatialRGBA(r: 0.55, g: 0.60, b: 0.68, a: 1.0)

    public static let chartPalette: [SpatialRGBA] = [
        .accentBlue, .emerald, .violet, .amber, .cyan, .coralRed,
    ]
}

/// Strict color literal validator supporting named semantic tokens and `#RGB`, `#RRGGBB`, `#RRGGBBAA`.
public enum ColorValidator {
    private static let namedColors: [String: SpatialRGBA] = [
        "blue": .accentBlue,
        "accent": .accentBlue,
        "green": .emerald,
        "emerald": .emerald,
        "success": .emerald,
        "red": .coralRed,
        "coral": .coralRed,
        "danger": .coralRed,
        "error": .coralRed,
        "amber": .amber,
        "yellow": .amber,
        "orange": .amber,
        "warning": .amber,
        "purple": .violet,
        "violet": .violet,
        "indigo": .violet,
        "cyan": .cyan,
        "teal": .cyan,
        "gray": .slateNeutral,
        "grey": .slateNeutral,
        "neutral": .slateNeutral,
        "white": SpatialRGBA(r: 0.96, g: 0.97, b: 0.99, a: 1.0),
        "black": SpatialRGBA(r: 0.06, g: 0.07, b: 0.10, a: 1.0),
    ]

    /// Parses and validates a color literal string. Returns `nil` if invalid or unsafe.
    public static func parse(_ raw: String) -> SpatialRGBA? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 32 else { return nil }
        let lower = trimmed.lowercased()
        if let named = namedColors[lower] {
            return named
        }
        guard lower.hasPrefix("#") else { return nil }
        let hex = String(lower.dropFirst())
        guard hex.allSatisfy({ ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "f") }) else {
            return nil
        }

        switch hex.count {
        case 3:
            let chars = Array(hex)
            guard let r = UInt8(String([chars[0], chars[0]]), radix: 16),
                  let g = UInt8(String([chars[1], chars[1]]), radix: 16),
                  let b = UInt8(String([chars[2], chars[2]]), radix: 16) else { return nil }
            return SpatialRGBA(r: Float(r) / 255.0, g: Float(g) / 255.0, b: Float(b) / 255.0, a: 1.0)
        case 6:
            guard let value = UInt32(hex, radix: 16) else { return nil }
            let r = Float((value >> 16) & 0xFF) / 255.0
            let g = Float((value >> 8) & 0xFF) / 255.0
            let b = Float(value & 0xFF) / 255.0
            return SpatialRGBA(r: r, g: g, b: b, a: 1.0)
        case 8:
            guard let value = UInt32(hex, radix: 16) else { return nil }
            let r = Float((value >> 24) & 0xFF) / 255.0
            let g = Float((value >> 16) & 0xFF) / 255.0
            let b = Float((value >> 8) & 0xFF) / 255.0
            let a = Float(value & 0xFF) / 255.0
            return SpatialRGBA(r: r, g: g, b: b, a: a)
        default:
            return nil
        }
    }

    /// Escapes untrusted string literals safely for diagnostics or serialization.
    public static func sanitizeStringLiteral(_ raw: String, maxBytes: Int = 16_384) -> String {
        var result = ""
        result.reserveCapacity(min(raw.count, maxBytes))
        var byteCount = 0
        for scalar in raw.unicodeScalars {
            // Strip C0 control characters other than tab/newline/carriage return.
            if scalar.value < 0x20 && scalar != "\n" && scalar != "\r" && scalar != "\t" {
                continue
            }
            let chunk = String(scalar)
            let chunkBytes = chunk.utf8.count
            if byteCount + chunkBytes > maxBytes {
                break
            }
            result.append(chunk)
            byteCount += chunkBytes
        }
        return result
    }
}

/// Privacy boundary ensuring passwords and sensitive input values never leak into event logs or snapshots.
public enum SensitiveFieldPolicy {
    private static let sensitiveMarkers: [String] = [
        "password", "passwd", "passcode", "secret", "token",
        "apikey", "api_key", "privatekey", "private_key",
        "ssn", "cvv", "cvc", "pin", "creditcard", "cardnumber",
        "authorization", "bearer",
    ]

    /// Returns `true` when an input field name, state variable, or input type must be treated as sensitive.
    public static func isSensitive(fieldName: String, inputType: String? = nil) -> Bool {
        if let inputType = inputType?.lowercased(), inputType == "password" || inputType == "secret" {
            return true
        }
        let normalized = fieldName
            .lowercased()
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
        return sensitiveMarkers.contains { normalized.contains($0) }
    }

    public static let redactedPlaceholder = "[REDACTED]"
}
