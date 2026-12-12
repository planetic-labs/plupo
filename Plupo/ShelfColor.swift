import AppKit

struct ShelfColor {
    let red: Double
    let green: Double
    let blue: Double

    init?(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("#") {
            let digits = String(value.dropFirst())
            guard (digits.count == 3 || digits.count == 6), digits.allSatisfy({ $0.isASCII && $0.isHexDigit }),
                  let hex = Int(digits, radix: 16) else { return nil }
            let scale = digits.count == 3 ? 15.0 : 255.0
            let shift = digits.count == 3 ? 4 : 8
            let mask = Int(scale)
            red = Double((hex >> (2 * shift)) & mask) / scale
            green = Double((hex >> shift) & mask) / scale
            blue = Double(hex & mask) / scale
            return
        }
        let isHSL = value.hasPrefix("hsl(")
        guard (isHSL || value.hasPrefix("rgb(")), value.hasSuffix(")") else { return nil }
        let parts = value.dropFirst(4).dropLast().split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 3 else { return nil }
        if isHSL {
            guard let hue = Double(parts[0]), hue.isFinite,
                  let saturation = Self.percent(parts[1]), let lightness = Self.percent(parts[2]) else { return nil }
            let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 30
            func channel(_ n: Double) -> Double {
                let k = (n + h).truncatingRemainder(dividingBy: 12)
                return lightness - saturation * min(lightness, 1 - lightness) * max(-1, min(k - 3, 9 - k, 1))
            }
            red = channel(0)
            green = channel(8)
            blue = channel(4)
        } else {
            let channels = parts.compactMap { part -> Double? in
                if part.hasSuffix("%") { return Self.percent(part) }
                guard let component = Double(part), (0...255).contains(component) else { return nil }
                return component / 255
            }
            guard channels.count == 3 else { return nil }
            (red, green, blue) = (channels[0], channels[1], channels[2])
        }
    }

    private static func percent(_ value: String) -> Double? {
        guard value.hasSuffix("%"), let number = Double(value.dropLast()), (0...100).contains(number) else { return nil }
        return number / 100
    }

    var appKitColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }

    var representations: [(label: String, value: String)] {
        let bytes = [red, green, blue].map { Int(($0 * 255).rounded()) }
        let hex = String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2])
        let rgb = "rgb(\(bytes[0]), \(bytes[1]), \(bytes[2]))"
        let maximum = max(red, green, blue), minimum = min(red, green, blue)
        let delta = maximum - minimum
        let lightness = (maximum + minimum) / 2
        let saturation = delta == 0 ? 0 : delta / (1 - abs(2 * lightness - 1))
        let sector: Double
        if delta == 0 { sector = 0 }
        else if maximum == red { sector = (green - blue) / delta }
        else if maximum == green { sector = 2 + (blue - red) / delta }
        else { sector = 4 + (red - green) / delta }
        let hue = Int((sector * 60 + 360).rounded()) % 360
        let hsl = "hsl(\(hue), \(Int((saturation * 100).rounded()))%, \(Int((lightness * 100).rounded()))%)"
        return [("HEX", hex), ("RGB", rgb), ("HSL", hsl)]
    }
}
