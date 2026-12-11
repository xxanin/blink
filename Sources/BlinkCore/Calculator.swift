import Foundation

public enum Calculator {
    public enum Error: Swift.Error { case syntax, unknown, domain }

    private static let largestFiniteFactorial = 170.0

    public static func evaluateIfExpression(_ input: String) -> Double? {
        guard let tokens = try? tokenize(input), tokens.count >= 2, !isLoneSignedNumber(tokens) else { return nil }
        guard let value = try? evaluate(input), value.isFinite else { return nil }
        return value
    }

    private static func isLoneSignedNumber(_ tokens: [Token]) -> Bool {
        guard tokens.count == 2, case .op(let sign) = tokens[0] else { return false }
        return sign == "-" || sign == "+"
    }

    public static func evaluate(_ input: String) throws -> Double {
        var parser = Parser(tokens: try tokenize(input))
        let value = try parser.expr()
        guard parser.atEnd else { throw Error.syntax }
        return value
    }

    enum Token: Equatable {
        case num(Double), ident(String), op(Character), lparen, rparen, comma
    }

    static func tokenize(_ s: String) throws -> [Token] {
        var out: [Token] = []
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c.isWhitespace || c == "_" { i += 1; continue }
            if c.isNumber || c == "." {
                var j = i
                var str = ""
                while j < chars.count, chars[j].isNumber || chars[j] == "." || chars[j] == "_" {
                    if chars[j] != "_" { str.append(chars[j]) }
                    j += 1
                }
                if j < chars.count, chars[j] == "e" || chars[j] == "E" {
                    var k = j + 1
                    if k < chars.count, chars[k] == "-" || chars[k] == "+" { k += 1 }
                    if k < chars.count, chars[k].isNumber {
                        str += chars[j + 1] == "-" ? "e-" : "e"
                        j = k
                        while j < chars.count, chars[j].isNumber { str.append(chars[j]); j += 1 }
                    }
                }
                guard let v = Double(str) else { throw Error.syntax }
                out.append(.num(v))
                i = j
                continue
            }
            if c.isLetter {
                var j = i
                var name = ""
                while j < chars.count, chars[j].isLetter || chars[j].isNumber {
                    name.append(chars[j]); j += 1
                }
                let lower = name.lowercased()
                if lower == "x", let last = out.last, case .num = last {
                    out.append(.op("*"))
                } else {
                    out.append(.ident(lower))
                }
                i = j
                continue
            }
            switch c {
            case "+", "-", "*", "/", "%", "^", "!": out.append(.op(c))
            case "×", "·": out.append(.op("*"))
            case "÷": out.append(.op("/"))
            case "−": out.append(.op("-"))
            case "(": out.append(.lparen)
            case ")": out.append(.rparen)
            case ",": out.append(.comma)
            default: throw Error.syntax
            }
            i += 1
        }
        return out
    }

    struct Parser {
        let tokens: [Token]
        var pos = 0
        init(tokens: [Token]) { self.tokens = tokens }

        var atEnd: Bool { pos >= tokens.count }
        var peek: Token? { atEnd ? nil : tokens[pos] }
        mutating func next() -> Token? { defer { pos += 1 }; return peek }

        mutating func expr() throws -> Double {
            var v = try term()
            while case .op(let o)? = peek, o == "+" || o == "-" {
                pos += 1
                let r = try term()
                v = o == "+" ? v + r : v - r
            }
            return v
        }

        mutating func term() throws -> Double {
            var v = try unary()
            while true {
                if case .op(let o)? = peek, o == "*" || o == "/" || o == "%" {
                    pos += 1
                    let r = try unary()
                    switch o {
                    case "*": v *= r
                    case "/": v /= r
                    default: v = v.truncatingRemainder(dividingBy: r)
                    }
                } else if startsImplicitFactor(peek) {
                    v *= try unary()
                } else {
                    return v
                }
            }
        }

        func startsImplicitFactor(_ t: Token?) -> Bool {
            switch t {
            case .lparen?, .ident?: return true
            default: return false
            }
        }

        mutating func unary() throws -> Double {
            if case .op(let o)? = peek, o == "-" || o == "+" {
                pos += 1
                let v = try unary()
                return o == "-" ? -v : v
            }
            return try power()
        }

        /// Right-associative and tighter than unary minus: -2^2 == -4.
        mutating func power() throws -> Double {
            let base = try postfix()
            if case .op("^")? = peek {
                pos += 1
                return pow(base, try unary())
            }
            return base
        }

        mutating func postfix() throws -> Double {
            var v = try primary()
            while case .op("!")? = peek {
                pos += 1
                guard v >= 0, v <= largestFiniteFactorial, v == v.rounded() else { throw Error.domain }
                v = (1...max(1, Int(v))).reduce(1.0) { $0 * Double($1) }
            }
            return v
        }

        mutating func primary() throws -> Double {
            switch next() {
            case .num(let v)?:
                return v
            case .lparen?:
                let v = try expr()
                guard case .rparen? = next() else { throw Error.syntax }
                return v
            case .ident(let name)?:
                if case .lparen? = peek {
                    pos += 1
                    var args: [Double] = []
                    if case .rparen? = peek {} else {
                        args.append(try expr())
                        while case .comma? = peek { pos += 1; args.append(try expr()) }
                    }
                    guard case .rparen? = next() else { throw Error.syntax }
                    return try call(name, args)
                }
                switch name {
                case "pi", "π": return .pi
                case "e": return M_E
                case "tau": return 2 * .pi
                default: throw Error.unknown
                }
            default:
                throw Error.syntax
            }
        }

        func call(_ name: String, _ args: [Double]) throws -> Double {
            func one() throws -> Double { guard args.count == 1 else { throw Error.syntax }; return args[0] }
            switch name {
            case "sqrt": return sqrt(try one())
            case "cbrt": return cbrt(try one())
            case "abs": return abs(try one())
            case "sin": return sin(try one())
            case "cos": return cos(try one())
            case "tan": return tan(try one())
            case "asin": return asin(try one())
            case "acos": return acos(try one())
            case "atan": return atan(try one())
            case "ln": return log(try one())
            case "log":
                if args.count == 2 { return log(args[0]) / log(args[1]) }
                return log10(try one())
            case "log2": return log2(try one())
            case "exp": return exp(try one())
            case "floor": return floor(try one())
            case "ceil": return ceil(try one())
            case "round":
                if args.count == 2 { let scale = pow(10, args[1]); return (args[0] * scale).rounded() / scale }
                return (try one()).rounded()
            case "min": guard let smallest = args.min() else { throw Error.syntax }; return smallest
            case "max": guard let largest = args.max() else { throw Error.syntax }; return largest
            default: throw Error.unknown
            }
        }
    }
}
