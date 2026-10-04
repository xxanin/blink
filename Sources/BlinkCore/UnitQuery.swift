import Foundation

/// Parses "5 km to mi", "180cm in ft", "-5 c to f", "2 gb mb", "10 kg" (→ counterpart unit).
public struct UnitQuery {
    public let amount: Double
    public let from: UnitDef
    public let to: UnitDef

    public var result: Double {
        Measurement(value: amount, unit: from.unit).converted(to: to.unit).value
    }

    public struct UnitDef: @unchecked Sendable { // immutable
        public let unit: Dimension
        public let label: String
        let aliases: [String]
        /// Default target when the query names only one unit.
        let counterpart: String?
    }

    private static let day = UnitDuration(symbol: "d", converter: UnitConverterLinear(coefficient: 86_400))
    private static let week = UnitDuration(symbol: "wk", converter: UnitConverterLinear(coefficient: 604_800))

    static let defs: [UnitDef] = [
        // Length
        .init(unit: UnitLength.millimeters, label: "mm", aliases: ["millimeter", "millimeters", "millimetre", "millimetres"], counterpart: "in"),
        .init(unit: UnitLength.centimeters, label: "cm", aliases: ["centimeter", "centimeters", "centimetre", "centimetres"], counterpart: "in"),
        .init(unit: UnitLength.meters, label: "m", aliases: ["meter", "meters", "metre", "metres"], counterpart: "ft"),
        .init(unit: UnitLength.kilometers, label: "km", aliases: ["kilometer", "kilometers", "kilometre", "kilometres", "kms"], counterpart: "mi"),
        .init(unit: UnitLength.inches, label: "in", aliases: ["inch", "inches", "\""], counterpart: "cm"),
        .init(unit: UnitLength.feet, label: "ft", aliases: ["foot", "feet", "'"], counterpart: "m"),
        .init(unit: UnitLength.yards, label: "yd", aliases: ["yard", "yards", "yds"], counterpart: "m"),
        .init(unit: UnitLength.miles, label: "mi", aliases: ["mile", "miles"], counterpart: "km"),
        .init(unit: UnitLength.nauticalMiles, label: "nmi", aliases: ["nm"], counterpart: "km"),
        // Mass
        .init(unit: UnitMass.milligrams, label: "mg", aliases: ["milligram", "milligrams"], counterpart: "g"),
        .init(unit: UnitMass.grams, label: "g", aliases: ["gram", "grams", "gr"], counterpart: "oz"),
        .init(unit: UnitMass.kilograms, label: "kg", aliases: ["kilogram", "kilograms", "kilo", "kilos", "kgs"], counterpart: "lb"),
        .init(unit: UnitMass.metricTons, label: "t", aliases: ["tonne", "tonnes", "ton", "tons"], counterpart: "lb"),
        .init(unit: UnitMass.ounces, label: "oz", aliases: ["ounce", "ounces"], counterpart: "g"),
        .init(unit: UnitMass.pounds, label: "lb", aliases: ["lbs", "pound", "pounds"], counterpart: "kg"),
        .init(unit: UnitMass.stones, label: "st", aliases: ["stone", "stones"], counterpart: "kg"),
        // Temperature
        .init(unit: UnitTemperature.celsius, label: "°C", aliases: ["c", "celsius", "°c", "degc"], counterpart: "°F"),
        .init(unit: UnitTemperature.fahrenheit, label: "°F", aliases: ["f", "fahrenheit", "°f", "degf"], counterpart: "°C"),
        .init(unit: UnitTemperature.kelvin, label: "K", aliases: ["k", "kelvin"], counterpart: "°C"),
        // Volume
        .init(unit: UnitVolume.milliliters, label: "ml", aliases: ["milliliter", "milliliters", "millilitre", "millilitres"], counterpart: "fl oz"),
        .init(unit: UnitVolume.centiliters, label: "cl", aliases: [], counterpart: "fl oz"),
        .init(unit: UnitVolume.liters, label: "l", aliases: ["liter", "liters", "litre", "litres", "ltr"], counterpart: "gal"),
        .init(unit: UnitVolume.cubicMeters, label: "m³", aliases: ["m3", "cbm"], counterpart: "ft³"),
        .init(unit: UnitVolume.cubicFeet, label: "ft³", aliases: ["ft3", "cuft"], counterpart: "m³"),
        .init(unit: UnitVolume.gallons, label: "gal", aliases: ["gallon", "gallons"], counterpart: "l"),
        .init(unit: UnitVolume.quarts, label: "qt", aliases: ["quart", "quarts"], counterpart: "l"),
        .init(unit: UnitVolume.pints, label: "pt", aliases: ["pint", "pints"], counterpart: "ml"),
        .init(unit: UnitVolume.cups, label: "cup", aliases: ["cups"], counterpart: "ml"),
        .init(unit: UnitVolume.fluidOunces, label: "fl oz", aliases: ["floz"], counterpart: "ml"),
        .init(unit: UnitVolume.tablespoons, label: "tbsp", aliases: ["tablespoon", "tablespoons"], counterpart: "ml"),
        .init(unit: UnitVolume.teaspoons, label: "tsp", aliases: ["teaspoon", "teaspoons"], counterpart: "ml"),
        // Speed
        .init(unit: UnitSpeed.kilometersPerHour, label: "km/h", aliases: ["kmh", "kph", "kmph"], counterpart: "mph"),
        .init(unit: UnitSpeed.milesPerHour, label: "mph", aliases: [], counterpart: "km/h"),
        .init(unit: UnitSpeed.metersPerSecond, label: "m/s", aliases: ["mps"], counterpart: "km/h"),
        .init(unit: UnitSpeed.knots, label: "kn", aliases: ["knot", "knots", "kt"], counterpart: "km/h"),
        // Area
        .init(unit: UnitArea.squareMeters, label: "m²", aliases: ["m2", "sqm"], counterpart: "ft²"),
        .init(unit: UnitArea.squareKilometers, label: "km²", aliases: ["km2", "sqkm"], counterpart: "mi²"),
        .init(unit: UnitArea.squareFeet, label: "ft²", aliases: ["ft2", "sqft"], counterpart: "m²"),
        .init(unit: UnitArea.squareMiles, label: "mi²", aliases: ["mi2", "sqmi"], counterpart: "km²"),
        .init(unit: UnitArea.acres, label: "ac", aliases: ["acre", "acres"], counterpart: "ha"),
        .init(unit: UnitArea.hectares, label: "ha", aliases: ["hectare", "hectares"], counterpart: "ac"),
        // Duration
        .init(unit: UnitDuration.milliseconds, label: "ms", aliases: ["millisecond", "milliseconds"], counterpart: "s"),
        .init(unit: UnitDuration.seconds, label: "s", aliases: ["sec", "secs", "second", "seconds"], counterpart: "min"),
        .init(unit: UnitDuration.minutes, label: "min", aliases: ["mins", "minute", "minutes"], counterpart: "h"),
        .init(unit: UnitDuration.hours, label: "h", aliases: ["hr", "hrs", "hour", "hours"], counterpart: "min"),
        .init(unit: day, label: "d", aliases: ["day", "days"], counterpart: "h"),
        .init(unit: week, label: "wk", aliases: ["week", "weeks"], counterpart: "d"),
        // Data (decimal and binary)
        .init(unit: UnitInformationStorage.bytes, label: "B", aliases: ["byte", "bytes"], counterpart: "KB"),
        .init(unit: UnitInformationStorage.kilobytes, label: "KB", aliases: ["kilobyte", "kilobytes"], counterpart: "B"),
        .init(unit: UnitInformationStorage.megabytes, label: "MB", aliases: ["megabyte", "megabytes"], counterpart: "KB"),
        .init(unit: UnitInformationStorage.gigabytes, label: "GB", aliases: ["gigabyte", "gigabytes", "gig", "gigs"], counterpart: "MB"),
        .init(unit: UnitInformationStorage.terabytes, label: "TB", aliases: ["terabyte", "terabytes"], counterpart: "GB"),
        .init(unit: UnitInformationStorage.kibibytes, label: "KiB", aliases: [], counterpart: "KB"),
        .init(unit: UnitInformationStorage.mebibytes, label: "MiB", aliases: [], counterpart: "MB"),
        .init(unit: UnitInformationStorage.gibibytes, label: "GiB", aliases: [], counterpart: "GB"),
        .init(unit: UnitInformationStorage.tebibytes, label: "TiB", aliases: [], counterpart: "TB"),
        .init(unit: UnitInformationStorage.megabits, label: "Mbit", aliases: ["mbit", "mbits", "megabit", "megabits"], counterpart: "MB"),
        .init(unit: UnitInformationStorage.gigabits, label: "Gbit", aliases: ["gbit", "gbits", "gigabit", "gigabits"], counterpart: "GB"),
        // Energy
        .init(unit: UnitEnergy.kilocalories, label: "kcal", aliases: ["calorie", "calories", "cal"], counterpart: "kJ"),
        .init(unit: UnitEnergy.kilojoules, label: "kJ", aliases: ["kilojoule", "kilojoules"], counterpart: "kcal"),
        .init(unit: UnitEnergy.kilowattHours, label: "kWh", aliases: ["kwh"], counterpart: "kJ"),
    ]

    private static let lookup: [String: UnitDef] = {
        var map: [String: UnitDef] = [:]
        for d in defs {
            for key in [d.label.lowercased()] + d.aliases where map[key] == nil {
                map[key] = d
            }
        }
        return map
    }()

    static func unit(_ word: String) -> UnitDef? { lookup[word.lowercased()] }

    public static func parse(_ input: String) -> UnitQuery? {
        var s = Substring(input.trimmingCharacters(in: .whitespaces))
        guard !s.isEmpty else { return nil }

        var sign = 1.0
        if s.first == "-" || s.first == "−" { sign = -1; s = s.dropFirst() }
        let num = s.prefix { $0.isNumber || $0 == "." || $0 == "," }
        guard num.contains(where: \.isNumber),
              let value = CurrencyQuery.parseAmount(String(num)) else { return nil }
        s = s.dropFirst(num.count)

        // Multi-word unit names are joined before splitting ("fl oz" → "floz").
        let rest = s.lowercased()
            .replacingOccurrences(of: "fl oz", with: "floz")
            .replacingOccurrences(of: "sq ft", with: "sqft")
            .replacingOccurrences(of: "sq m", with: "sqm")
            .replacingOccurrences(of: "°", with: " °")
        let words = rest.split(separator: " ").map(String.init).filter { $0 != "°" }
        var units: [UnitDef] = []
        for (i, word) in words.enumerated() {
            // "in" is both a connector and inches: it's a connector only between two units.
            if CurrencyQuery.connectors.contains(word), !units.isEmpty, i < words.count - 1 { continue }
            let w = word.hasPrefix("°") && word.count > 1 ? String(word.dropFirst()) : word
            guard let u = unit(w) else { return nil }
            units.append(u)
        }

        guard let from = units.first, units.count <= 2 else { return nil }
        let to: UnitDef
        if units.count == 2 {
            to = units[1]
        } else if let c = from.counterpart, let u = unit(c) {
            to = u
        } else {
            return nil
        }
        // Compare dimensions by base unit: built-in units may be private subclasses.
        guard type(of: from.unit).baseUnit().symbol == type(of: to.unit).baseUnit().symbol,
              from.label != to.label else { return nil }
        return UnitQuery(amount: sign * value, from: from, to: to)
    }
}
