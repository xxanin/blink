import Foundation

/// Small recursive-descent expression evaluator.
///
///     expr    := term (('+' | '-') term)*
///     term    := unary (('*' | '/' | '%') unary)*
///     unary   := ('-' | '+') unary | power
///     power   := postfix ('^' unary)?          // right-assoc, -2^2 == -4
///     postfix := primary ('!')?
///     primary := number | '(' expr ')' | ident | ident '(' args ')'
public enum Calculator {
    public enum Error: Swift.Error { case syntax, unknown(String), domain }

    /// Returns a value only for inputs that look like math (more than a single
    /// number or name) so plain words and numbers don't trigger it.
    public static func evaluateIfExpression(_ input: String) -> Double? {
        guard let tokens = try? tokenize(input), tokens.count >= 2 else { return nil }
        // A lone signed number ("-5") isn't worth showing as a result.
        if tokens.count == 2, case .op(let o) = tokens[0], o == "-" || o == "+" { return nil }
        guard let v = try? evaluate(input), v.isFinite else { return nil }
        return v
    }

    public static func evaluate(_ input: String) throws -> Double {
        var p = Parser(tokens: try tokenize(input))
        let v = try p.expr()
        guard p.atEnd else { throw Error.syntax }
        return v
    }

    // MARK: - Lexer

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
                // scientific notation: 1e3, 2.5e-4
                if j < chars.count, chars[j] == "e" || chars[j] == "E" {
                    var k = j + 1
                    if k < chars.count, chars[k] == "-" || chars[k] == "+" { k += 1 }
                    if k < chars.count, chars[k].isNumber {
                        str.append("e")
                        if chars[j + 1] == "-" { str.append("-") }
                        j = (chars[j + 1] == "-" || chars[j + 1] == "+") ? j + 2 : j + 1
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
                // "2x3" → 2 * 3 ; standalone "x" is multiplication too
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

    // MARK: - Parser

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
                } else if startsPrimary(peek) {
                    v *= try unary() // implicit multiplication: 2(3+4), 2pi
                } else {
                    return v
                }
            }
        }

        func startsPrimary(_ t: Token?) -> Bool {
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
                guard v >= 0, v <= 170, v == v.rounded() else { throw Error.domain }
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
                default: throw Error.unknown(name)
                }
            default:
                throw Error.syntax
            }
        }

        func call(_ name: String, _ a: [Double]) throws -> Double {
            func one() throws -> Double { guard a.count == 1 else { throw Error.syntax }; return a[0] }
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
                if a.count == 2 { return log(a[0]) / log(a[1]) }
                return log10(try one())
            case "log2": return log2(try one())
            case "exp": return exp(try one())
            case "floor": return floor(try one())
            case "ceil": return ceil(try one())
            case "round":
                if a.count == 2 { let m = pow(10, a[1]); return (a[0] * m).rounded() / m }
                return (try one()).rounded()
            case "min": guard let m = a.min() else { throw Error.syntax }; return m
            case "max": guard let m = a.max() else { throw Error.syntax }; return m
            default: throw Error.unknown(name)
            }
        }
    }
}
