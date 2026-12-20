import Foundation

/// Serializador e parser YAML leve em Swift puro para round-trip completo de `MixPlan` (`mix.yaml`),
/// sem dependências externas no `Package.swift`.
public enum MixPlanYAML {
    private enum YAMLNode: Decodable {
        case null
        case bool(Bool)
        case int(Int)
        case double(Double)
        case string(String)
        case array([YAMLNode])
        case object([String: YAMLNode])

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if c.decodeNil() {
                self = .null
            } else if let b = try? c.decode(Bool.self) {
                self = .bool(b)
            } else if let i = try? c.decode(Int.self) {
                self = .int(i)
            } else if let d = try? c.decode(Double.self) {
                self = .double(d)
            } else if let s = try? c.decode(String.self) {
                self = .string(s)
            } else if let a = try? c.decode([YAMLNode].self) {
                self = .array(a)
            } else if let o = try? c.decode([String: YAMLNode].self) {
                self = .object(o)
            } else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "Valor JSON inválido")
            }
        }
    }

    public static func dump(_ plan: MixPlan) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(plan)
        let rootNode = try JSONDecoder().decode(YAMLNode.self, from: data)
        guard case let .object(root) = rootNode else {
            throw AutoMixDomainError.invalidValue("falha ao converter MixPlan para dicionário YAML")
        }
        var lines: [String] = [
            "# Roteiro AutoMix DJ (editável — ajuste cues, trechos, loops, estilos, FX ou curvas)"
        ]
        emitNodeDict(root, orderedKeys: ["master", "notes", "tracks", "transitions"], indent: 0, into: &lines)
        return lines.joined(separator: "\n") + "\n"
    }

    private static func emitNodeDict(_ dict: [String: YAMLNode], orderedKeys: [String] = [], indent: Int, into lines: inout [String]) {
        let pad = String(repeating: " ", count: indent)
        let rest = dict.keys.filter { !orderedKeys.contains($0) }.sorted()
        let keys = orderedKeys.filter { dict[$0] != nil } + rest
        for key in keys {
            guard let val = dict[key] else { continue }
            let encodedKey = needsQuoting(key) ? quote(key) : key
            switch val {
            case let .object(sub):
                if sub.isEmpty {
                    lines.append("\(pad)\(encodedKey): {}")
                } else {
                    lines.append("\(pad)\(encodedKey):")
                    emitNodeDict(sub, indent: indent + 2, into: &lines)
                }
            case let .array(arr):
                if arr.isEmpty {
                    lines.append("\(pad)\(encodedKey): []")
                } else if arr.allSatisfy(isScalarNode) {
                    let inline = arr.map(formatScalarNode).joined(separator: ", ")
                    lines.append("\(pad)\(encodedKey): [\(inline)]")
                } else {
                    lines.append("\(pad)\(encodedKey):")
                    emitNodeArray(arr, indent: indent + 2, into: &lines)
                }
            default:
                lines.append("\(pad)\(encodedKey): \(formatScalarNode(val))")
            }
        }
    }

    private static func emitNodeArray(_ arr: [YAMLNode], indent: Int, into lines: inout [String]) {
        let pad = String(repeating: " ", count: indent)
        for item in arr {
            switch item {
            case let .object(sub):
                if sub.isEmpty {
                    lines.append("\(pad)- {}")
                    continue
                }
                let sortedKeys = preferredItemKeyOrder(sub.keys)
                let firstKey = sortedKeys[0]
                let restKeys = Array(sortedKeys.dropFirst())
                var firstLines: [String] = []
                emitNodeDict([firstKey: sub[firstKey]!], indent: 0, into: &firstLines)
                lines.append("\(pad)- \(firstLines[0])")
                for fl in firstLines.dropFirst() {
                    lines.append("\(pad)  \(fl)")
                }
                if !restKeys.isEmpty {
                    var restDict: [String: YAMLNode] = [:]
                    for k in restKeys { restDict[k] = sub[k] }
                    emitNodeDict(restDict, orderedKeys: restKeys, indent: indent + 2, into: &lines)
                }
            case let .array(nested):
                if nested.allSatisfy(isScalarNode) {
                    let inline = nested.map(formatScalarNode).joined(separator: ", ")
                    lines.append("\(pad)- [\(inline)]")
                } else {
                    lines.append("\(pad)-")
                    emitNodeArray(nested, indent: indent + 2, into: &lines)
                }
            default:
                lines.append("\(pad)- \(formatScalarNode(item))")
            }
        }
    }

    private static func isScalarNode(_ node: YAMLNode) -> Bool {
        switch node {
        case .object, .array: return false
        default: return true
        }
    }

    private static func formatScalarNode(_ node: YAMLNode) -> String {
        switch node {
        case .null: return "null"
        case let .bool(b): return b ? "true" : "false"
        case let .int(i): return String(i)
        case let .double(d): return d.isFinite ? String(d) : "null"
        case let .string(s): return needsQuoting(s) ? quote(s) : s
        case .array, .object: return "null"
        }
    }

    public static func load(_ yaml: String) throws -> MixPlan {
        let obj = try parse(yaml)
        let jsonString = encodeJSON(obj)
        let decoder = JSONDecoder()
        let plan = try decoder.decode(MixPlan.self, from: Data(jsonString.utf8))
        try plan.validate()
        return plan
    }

    private static func encodeJSON(_ value: Any) -> String {
        if value is NSNull { return "null" }
        if let b = value as? Bool { return b ? "true" : "false" }
        if let i = value as? Int { return String(i) }
        if let d = value as? Double { return d.isFinite ? String(d) : "null" }
        if let s = value as? String { return quote(s) }
        if let arr = value as? [Any] { return "[" + arr.map(encodeJSON).joined(separator: ",") + "]" }
        if let dict = value as? [String: Any] {
            let pairs = dict.map { quote($0.key) + ":" + encodeJSON($0.value) }
            return "{" + pairs.joined(separator: ",") + "}"
        }
        return quote("\(value)")
    }

    // MARK: - Emitter

    private static func emitDict(_ dict: [String: Any], orderedKeys: [String] = [], indent: Int, into lines: inout [String]) {
        let pad = String(repeating: " ", count: indent)
        let rest = dict.keys.filter { !orderedKeys.contains($0) }.sorted()
        let keys = orderedKeys.filter { dict[$0] != nil } + rest
        for key in keys {
            guard let val = dict[key] else { continue }
            let encodedKey = needsQuoting(key) ? quote(key) : key
            if let sub = val as? [String: Any] {
                if sub.isEmpty {
                    lines.append("\(pad)\(encodedKey): {}")
                } else {
                    lines.append("\(pad)\(encodedKey):")
                    emitDict(sub, indent: indent + 2, into: &lines)
                }
            } else if let arr = val as? [Any] {
                if arr.isEmpty {
                    lines.append("\(pad)\(encodedKey): []")
                } else if arr.allSatisfy({ isScalar($0) }) {
                    let inline = arr.map(formatScalar).joined(separator: ", ")
                    lines.append("\(pad)\(encodedKey): [\(inline)]")
                } else {
                    lines.append("\(pad)\(encodedKey):")
                    emitArray(arr, indent: indent + 2, into: &lines)
                }
            } else {
                lines.append("\(pad)\(encodedKey): \(formatScalar(val))")
            }
        }
    }

    private static func emitArray(_ arr: [Any], indent: Int, into lines: inout [String]) {
        let pad = String(repeating: " ", count: indent)
        for item in arr {
            if let sub = item as? [String: Any] {
                if sub.isEmpty {
                    lines.append("\(pad)- {}")
                    continue
                }
                let sortedKeys = preferredItemKeyOrder(sub.keys)
                let firstKey = sortedKeys[0]
                let restKeys = Array(sortedKeys.dropFirst())
                var firstLines: [String] = []
                emitDict([firstKey: sub[firstKey]!], indent: 0, into: &firstLines)
                lines.append("\(pad)- \(firstLines[0])")
                for fl in firstLines.dropFirst() {
                    lines.append("\(pad)  \(fl)")
                }
                if !restKeys.isEmpty {
                    var restDict: [String: Any] = [:]
                    for k in restKeys { restDict[k] = sub[k] }
                    emitDict(restDict, orderedKeys: restKeys, indent: indent + 2, into: &lines)
                }
            } else if let nested = item as? [Any] {
                if nested.allSatisfy({ isScalar($0) }) {
                    let inline = nested.map(formatScalar).joined(separator: ", ")
                    lines.append("\(pad)- [\(inline)]")
                } else {
                    lines.append("\(pad)-")
                    emitArray(nested, indent: indent + 2, into: &lines)
                }
            } else {
                lines.append("\(pad)- \(formatScalar(item))")
            }
        }
    }

    private static func preferredItemKeyOrder<C: Collection>(_ keys: C) -> [String] where C.Element == String {
        let priority = ["id", "from", "to", "file", "kind", "style", "bpm", "key", "beats", "at_beat", "duration_beats", "start_beat", "end_beat"]
        let head = priority.filter { keys.contains($0) }
        let tail = keys.filter { !priority.contains($0) }.sorted()
        return head + tail
    }

    private static func isScalar(_ v: Any) -> Bool {
        !(v is [String: Any]) && !(v is [Any])
    }

    private static func formatScalar(_ v: Any) -> String {
        if v is NSNull { return "null" }
        if let n = v as? NSNumber {
            // Diferencia Bool de Int/Double em NSNumber do Foundation
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                return n.boolValue ? "true" : "false"
            }
            let objCType = String(cString: n.objCType)
            if objCType == "d" || objCType == "f" {
                return String(n.doubleValue)
            }
            return n.stringValue
        }
        if let s = v as? String {
            return needsQuoting(s) ? quote(s) : s
        }
        return quote("\(v)")
    }

    private static func needsQuoting(_ s: String) -> Bool {
        if s.isEmpty { return true }
        let lower = s.lowercased()
        if ["true", "false", "null", "~", "yes", "no"].contains(lower) { return true }
        if Double(s) != nil { return true }
        if s.hasPrefix(" ") || s.hasSuffix(" ") { return true }
        let specials = CharacterSet(charactersIn: ":#[]{},&*!|>'\"%@`\n\r\t")
        return s.rangeOfCharacter(from: specials) != nil
    }

    private static func quote(_ s: String) -> String {
        let escaped = s
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
        return "\"\(escaped)\""
    }

    // MARK: - Parser

    private struct Line {
        let indent: Int
        let content: String
        let rawNumber: Int
    }

    private static func parse(_ text: String) throws -> Any {
        let rawLines = text.components(separatedBy: .newlines)
        var lines: [Line] = []
        for (i, raw) in rawLines.enumerated() {
            let stripped = stripComment(raw)
            let trimmed = stripped.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            let indent = stripped.prefix(while: { $0 == " " }).count
            lines.append(Line(indent: indent, content: trimmed, rawNumber: i + 1))
        }
        guard !lines.isEmpty else {
            throw AutoMixDomainError.invalidValue("YAML vazio")
        }
        var idx = 0
        return try parseBlock(lines, idx: &idx, minIndent: lines[0].indent)
    }

    private static func stripComment(_ line: String) -> String {
        var inSingle = false
        var inDouble = false
        var escaped = false
        var out = ""
        for ch in line {
            if escaped {
                out.append(ch)
                escaped = false
                continue
            }
            if inDouble && ch == "\\" {
                out.append(ch)
                escaped = true
                continue
            }
            if ch == "\"" && !inSingle { inDouble.toggle() }
            else if ch == "'" && !inDouble { inSingle.toggle() }
            else if ch == "#" && !inSingle && !inDouble { break }
            out.append(ch)
        }
        return out
    }

    private static func parseBlock(_ lines: [Line], idx: inout Int, minIndent: Int) throws -> Any {
        if idx >= lines.count { return [String: Any]() }
        if lines[idx].content.hasPrefix("- ") || lines[idx].content == "-" {
            return try parseSeq(lines, idx: &idx, indent: lines[idx].indent)
        }
        return try parseMap(lines, idx: &idx, indent: minIndent)
    }

    private static func parseSeq(_ lines: [Line], idx: inout Int, indent: Int) throws -> [Any] {
        var arr: [Any] = []
        while idx < lines.count {
            let line = lines[idx]
            if line.indent < indent { break }
            if line.indent > indent {
                throw AutoMixDomainError.invalidValue("indentação YAML inválida na linha \(line.rawNumber)")
            }
            guard line.content == "-" || line.content.hasPrefix("- ") else { break }
            let rest = line.content == "-" ? "" : String(line.content.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            idx += 1
            if rest.isEmpty {
                if idx < lines.count && lines[idx].indent > indent {
                    arr.append(try parseBlock(lines, idx: &idx, minIndent: lines[idx].indent))
                } else {
                    arr.append(NSNull())
                }
            } else if let (k, v) = splitKeyValue(rest) {
                var item: [String: Any] = [:]
                if v.isEmpty {
                    if idx < lines.count && lines[idx].indent > indent + 2 {
                        item[k] = try parseBlock(lines, idx: &idx, minIndent: lines[idx].indent)
                    } else if idx < lines.count && lines[idx].indent == indent + 2 &&
                                (lines[idx].content.hasPrefix("- ") || lines[idx].content == "-") {
                        item[k] = try parseSeq(lines, idx: &idx, indent: lines[idx].indent)
                    } else {
                        item[k] = NSNull()
                    }
                } else {
                    item[k] = try parseInlineValue(v)
                }
                while idx < lines.count && lines[idx].indent == indent + 2 && !lines[idx].content.hasPrefix("- ") && lines[idx].content != "-" {
                    let subLine = lines[idx]
                    guard let (sk, sv) = splitKeyValue(subLine.content) else {
                        throw AutoMixDomainError.invalidValue("esperado 'chave: valor' na linha \(subLine.rawNumber)")
                    }
                    idx += 1
                    if sv.isEmpty {
                        if idx < lines.count && lines[idx].indent > subLine.indent {
                            item[sk] = try parseBlock(lines, idx: &idx, minIndent: lines[idx].indent)
                        } else if idx < lines.count && lines[idx].indent == subLine.indent &&
                                    (lines[idx].content.hasPrefix("- ") || lines[idx].content == "-") {
                            item[sk] = try parseSeq(lines, idx: &idx, indent: lines[idx].indent)
                        } else {
                            item[sk] = NSNull()
                        }
                    } else {
                        item[sk] = try parseInlineValue(sv)
                    }
                }
                arr.append(item)
            } else {
                arr.append(try parseInlineValue(rest))
            }
        }
        return arr
    }

    private static func parseMap(_ lines: [Line], idx: inout Int, indent: Int) throws -> [String: Any] {
        var dict: [String: Any] = [:]
        while idx < lines.count {
            let line = lines[idx]
            if line.indent < indent { break }
            if line.indent > indent {
                throw AutoMixDomainError.invalidValue("indentação YAML inválida na linha \(line.rawNumber)")
            }
            if line.content.hasPrefix("- ") || line.content == "-" { break }
            guard let (k, v) = splitKeyValue(line.content) else {
                throw AutoMixDomainError.invalidValue("esperado 'chave: valor' na linha \(line.rawNumber)")
            }
            idx += 1
            if v.isEmpty {
                if idx < lines.count && lines[idx].indent > indent {
                    dict[k] = try parseBlock(lines, idx: &idx, minIndent: lines[idx].indent)
                } else if idx < lines.count && lines[idx].indent == indent &&
                            (lines[idx].content.hasPrefix("- ") || lines[idx].content == "-") {
                    dict[k] = try parseSeq(lines, idx: &idx, indent: lines[idx].indent)
                } else {
                    dict[k] = NSNull()
                }
            } else {
                dict[k] = try parseInlineValue(v)
            }
        }
        return dict
    }

    private static func splitKeyValue(_ s: String) -> (String, String)? {
        var inSingle = false
        var inDouble = false
        var escaped = false
        var colonIndex: String.Index?
        for i in s.indices {
            let ch = s[i]
            if escaped { escaped = false; continue }
            if inDouble && ch == "\\" { escaped = true; continue }
            if ch == "\"" && !inSingle { inDouble.toggle(); continue }
            if ch == "'" && !inDouble { inSingle.toggle(); continue }
            if ch == ":" && !inSingle && !inDouble {
                let next = s.index(after: i)
                if next == s.endIndex || s[next] == " " {
                    colonIndex = i
                    break
                }
            }
        }
        guard let ci = colonIndex else { return nil }
        let rawKey = String(s[..<ci]).trimmingCharacters(in: .whitespaces)
        let key = unquote(rawKey)
        let val = String(s[s.index(after: ci)...]).trimmingCharacters(in: .whitespaces)
        return (key, val)
    }

    private static func parseInlineValue(_ s: String) throws -> Any {
        if s == "{}" { return [String: Any]() }
        if s == "[]" { return [Any]() }
        if s.hasPrefix("[") && s.hasSuffix("]") {
            let inner = String(s.dropFirst().dropLast())
            return try splitFlow(inner).map { try parseInlineValue($0) }
        }
        if s.hasPrefix("{") && s.hasSuffix("}") {
            let inner = String(s.dropFirst().dropLast())
            var dict: [String: Any] = [:]
            for pair in splitFlow(inner) {
                guard let (k, v) = splitKeyValue(pair) else {
                    throw AutoMixDomainError.invalidValue("par inválido em mapa inline YAML: '\(pair)'")
                }
                dict[k] = v.isEmpty ? NSNull() : try parseInlineValue(v)
            }
            return dict
        }
        if (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
            return unquote(s)
        }
        let lower = s.lowercased()
        if lower == "null" || lower == "~" { return NSNull() }
        if lower == "true" || lower == "yes" { return true }
        if lower == "false" || lower == "no" { return false }
        if let i = Int(s) { return i }
        if let d = Double(s) { return d }
        return s
    }

    private static func splitFlow(_ inner: String) -> [String] {
        var result: [String] = []
        var buf = ""
        var depth = 0
        var inSingle = false
        var inDouble = false
        var escaped = false
        for ch in inner {
            if escaped { buf.append(ch); escaped = false; continue }
            if inDouble && ch == "\\" { buf.append(ch); escaped = true; continue }
            if ch == "\"" && !inSingle { inDouble.toggle() }
            else if ch == "'" && !inDouble { inSingle.toggle() }
            else if !inSingle && !inDouble {
                if ch == "[" || ch == "{" { depth += 1 }
                else if ch == "]" || ch == "}" { depth -= 1 }
                else if ch == "," && depth == 0 {
                    let t = buf.trimmingCharacters(in: .whitespaces)
                    if !t.isEmpty { result.append(t) }
                    buf = ""
                    continue
                }
            }
            buf.append(ch)
        }
        let t = buf.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { result.append(t) }
        return result
    }

    private static func unquote(_ s: String) -> String {
        if s.count >= 2 && s.hasPrefix("\"") && s.hasSuffix("\"") {
            let inner = String(s.dropFirst().dropLast())
            var out = ""
            var escaped = false
            for ch in inner {
                if escaped {
                    switch ch {
                    case "n": out.append("\n")
                    case "r": out.append("\r")
                    case "t": out.append("\t")
                    case "\"": out.append("\"")
                    case "\\": out.append("\\")
                    default: out.append(ch)
                    }
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else {
                    out.append(ch)
                }
            }
            return out
        }
        if s.count >= 2 && s.hasPrefix("'") && s.hasSuffix("'") {
            return String(s.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        return s
    }
}
