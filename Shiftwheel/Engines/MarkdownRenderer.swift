import Foundation

/// A small Markdown → HTML renderer (no dependencies): headings, paragraphs, emphasis, code, block quotes,
/// nested lists, GFM tables, links, images, rules. Enough to turn notes and READMEs into HTML / PDF / DOCX without pandoc.
enum MarkdownRenderer {
    /// Complete HTML document (UTF-8 declared, so textutil reads Czech text correctly).
    static func document(from markdown: String, title: String) -> String {
        """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><title>\(escape(title))</title>
        <style>
        body { font-family: Helvetica; font-size: 12px; }
        h1 { font-size: 24px; } h2 { font-size: 19px; } h3 { font-size: 16px; }
        code, pre { font-family: Menlo; font-size: 11px; }
        blockquote { margin-left: 18px; color: #555555; }
        table { border-collapse: collapse; } th, td { border: 1px solid #999999; padding: 3px 6px; }
        </style></head><body>
        \(body(from: markdown))
        </body></html>
        """
    }

    static func body(from markdown: String) -> String {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return blocks(normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
    }

    // MARK: - Blocks

    private static func blocks(_ lines: [String]) -> String {
        var html: [String] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            if line.trimmingCharacters(in: .whitespaces).isEmpty { index += 1; continue }

            if let fence = fenceMarker(line) {
                var code: [String] = []
                index += 1
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    code.append(lines[index])
                    index += 1
                }
                index += 1
                html.append("<pre><code>\(escape(code.joined(separator: "\n")))</code></pre>")
            } else if let (level, text) = heading(line) {
                html.append("<h\(level)>\(inline(text))</h\(level)>")
                index += 1
            } else if isRule(line) {
                html.append("<hr>")
                index += 1
            } else if line.hasPrefix("    ") || line.hasPrefix("\t") {
                var code: [String] = []
                while index < lines.count,
                      lines[index].hasPrefix("    ") || lines[index].hasPrefix("\t")
                        || lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                    code.append(lines[index].hasPrefix("\t") ? String(lines[index].dropFirst()) : String(lines[index].dropFirst(4)))
                    index += 1
                }
                while code.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { code.removeLast() }
                html.append("<pre><code>\(escape(code.joined(separator: "\n")))</code></pre>")
            } else if line.trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                var quoted: [String] = []
                while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    var text = lines[index].trimmingCharacters(in: .whitespaces).dropFirst()
                    if text.hasPrefix(" ") { text = text.dropFirst() }
                    quoted.append(String(text))
                    index += 1
                }
                html.append("<blockquote>\(blocks(quoted))</blockquote>")
            } else if listItem(line) != nil {
                let (markup, next) = list(lines, from: index)
                html.append(markup)
                index = next
            } else if isTableStart(lines, at: index) {
                let (markup, next) = table(lines, from: index)
                html.append(markup)
                index = next
            } else {
                let (markup, next) = paragraph(lines, from: index)
                html.append(markup)
                index = next
            }
        }
        return html.joined(separator: "\n")
    }

    private static func fenceMarker(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("```") { return "```" }
        if trimmed.hasPrefix("~~~") { return "~~~" }
        return nil
    }

    private static func heading(_ line: String) -> (Int, String)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let hashes = trimmed.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), trimmed.dropFirst(hashes).first == " " else { return nil }
        var text = trimmed.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
        while text.hasSuffix("#") { text.removeLast() }
        return (hashes, text.trimmingCharacters(in: .whitespaces))
    }

    private static func isRule(_ line: String) -> Bool {
        let compact = line.filter { $0 != " " && $0 != "\t" }
        guard compact.count >= 3, let first = compact.first, "-*_".contains(first) else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private static func paragraph(_ lines: [String], from start: Int) -> (String, Int) {
        var collected: [String] = []
        var index = start
        while index < lines.count {
            let line = lines[index]
            if line.trimmingCharacters(in: .whitespaces).isEmpty { break }
            if !collected.isEmpty {
                // Setext heading: the line above is the title.
                let marks = line.trimmingCharacters(in: .whitespaces)
                if !marks.isEmpty, marks.allSatisfy({ $0 == "=" }) || marks.allSatisfy({ $0 == "-" }) {
                    let level = marks.first == "=" ? 1 : 2
                    return ("<h\(level)>\(inline(collected.joined(separator: " ")))</h\(level)>", index + 1)
                }
                if fenceMarker(line) != nil || heading(line) != nil || isRule(line) || listItem(line) != nil
                    || line.trimmingCharacters(in: .whitespaces).hasPrefix(">") { break }
            }
            collected.append(line)
            index += 1
        }
        let text = collected.enumerated().map { offset, line -> String in
            // Two trailing spaces = hard line break.
            let isLast = offset == collected.count - 1
            return !isLast && line.hasSuffix("  ") ? inline(line.trimmingCharacters(in: .whitespaces)) + "<br>" : inline(line.trimmingCharacters(in: .whitespaces))
        }.joined(separator: "\n")
        return ("<p>\(text)</p>", index)
    }

    // MARK: Lists

    private struct ListItem {
        let indent: Int
        let ordered: Bool
        let text: String
    }

    private static func listItem(_ line: String) -> ListItem? {
        let indent = line.prefix { $0 == " " }.count
        let rest = line.dropFirst(indent)
        if let marker = rest.first, "-*+".contains(marker), rest.dropFirst().first == " ", !isRule(line) {
            return ListItem(indent: indent, ordered: false, text: String(rest.dropFirst(2)))
        }
        let digits = rest.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count <= 9 {
            let after = rest.dropFirst(digits.count)
            if let dot = after.first, ".)".contains(dot), after.dropFirst().first == " " {
                return ListItem(indent: indent, ordered: true, text: String(after.dropFirst(2)))
            }
        }
        return nil
    }

    private static func list(_ lines: [String], from start: Int) -> (String, Int) {
        guard let first = listItem(lines[start]) else { return ("", start + 1) }
        let baseIndent = first.indent
        var items: [[String]] = []
        var index = start
        while index < lines.count {
            let line = lines[index]
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                // A blank line ends the list unless the next line continues it.
                guard index + 1 < lines.count else { break }
                let next = lines[index + 1]
                let nextIndent = next.prefix { $0 == " " }.count
                if listItem(next) != nil && nextIndent >= baseIndent || nextIndent > baseIndent && !next.trimmingCharacters(in: .whitespaces).isEmpty {
                    if !items.isEmpty { items[items.count - 1].append("") }
                    index += 1
                    continue
                }
                break
            }
            let indent = line.prefix { $0 == " " }.count
            if let item = listItem(line), indent == baseIndent, item.ordered == first.ordered {
                items.append([item.text])
            } else if indent > baseIndent, !items.isEmpty {
                items[items.count - 1].append(String(line.dropFirst(min(indent, baseIndent + 2))))
            } else if listItem(line) == nil, !items.isEmpty, indent <= baseIndent, !isRule(line), heading(line) == nil, fenceMarker(line) == nil {
                items[items.count - 1].append(line.trimmingCharacters(in: .whitespaces))   // lazy continuation
            } else {
                break
            }
            index += 1
        }
        let tag = first.ordered ? "ol" : "ul"
        let rendered = items.map { item -> String in
            var content = blocks(item)
            // A tight item is just its text, not a paragraph.
            if item.allSatisfy({ listItem($0) == nil && !$0.hasPrefix(" ") }), content.hasPrefix("<p>"), content.hasSuffix("</p>"),
               content.components(separatedBy: "<p>").count == 2 {
                content = String(content.dropFirst(3).dropLast(4))
            }
            return "<li>\(content)</li>"
        }
        return ("<\(tag)>\n\(rendered.joined(separator: "\n"))\n</\(tag)>", index)
    }

    // MARK: Tables

    private static func isTableStart(_ lines: [String], at index: Int) -> Bool {
        guard index + 1 < lines.count, lines[index].contains("|") else { return false }
        let separator = lines[index + 1].trimmingCharacters(in: .whitespaces)
        guard separator.contains("-"), separator.contains("|") || separator.hasPrefix("-") else { return false }
        return separator.allSatisfy { "|-: ".contains($0) }
    }

    private static func cells(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func table(_ lines: [String], from start: Int) -> (String, Int) {
        var rows = ["<tr>" + cells(lines[start]).map { "<th>\(inline($0))</th>" }.joined() + "</tr>"]
        var index = start + 2
        while index < lines.count, lines[index].contains("|"), !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
            rows.append("<tr>" + cells(lines[index]).map { "<td>\(inline($0))</td>" }.joined() + "</tr>")
            index += 1
        }
        return ("<table>\n\(rows.joined(separator: "\n"))\n</table>", index)
    }

    // MARK: - Inline

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func isSafeLink(_ url: String) -> Bool {
        let lowered = url.lowercased()
        return !(lowered.hasPrefix("javascript:") || lowered.hasPrefix("data:") || lowered.hasPrefix("vbscript:"))
    }

    static func inline(_ text: String) -> String {
        // 1. Code spans are lifted out so nothing inside them is interpreted.
        var spans: [String] = []
        var work = text.replacing(/(`+)(.+?)\1/) { match in
            spans.append("<code>\(escape(String(match.2).trimmingCharacters(in: .whitespaces)))</code>")
            return "\u{E000}\(spans.count - 1)\u{E001}"
        }
        work = escape(work)
        work = work.replacing(/!\[([^\]]*)\]\(([^)\s]+)(?:\s+&quot;[^)]*?&quot;)?\)/) { match in
            isSafeLink(String(match.2)) ? "<img src=\"\(match.2)\" alt=\"\(match.1)\">" : String(match.1)
        }
        work = work.replacing(/\[([^\]]+)\]\(([^)\s]+)(?:\s+&quot;[^)]*?&quot;)?\)/) { match in
            isSafeLink(String(match.2)) ? "<a href=\"\(match.2)\">\(match.1)</a>" : String(match.1)
        }
        work = work.replacing(/&lt;(https?:\/\/[^\s&]+)&gt;/) { "<a href=\"\($0.1)\">\($0.1)</a>" }
        work = work.replacing(/\*\*(.+?)\*\*/) { "<b>\($0.1)</b>" }
        work = work.replacing(/__(.+?)__/) { "<b>\($0.1)</b>" }
        work = work.replacing(/~~(.+?)~~/) { "<s>\($0.1)</s>" }
        work = work.replacing(/\*([^*\s][^*]*?)\*/) { "<i>\($0.1)</i>" }
        work = work.replacing(/\b_([^_\s][^_]*?)_\b/) { "<i>\($0.1)</i>" }
        for (number, span) in spans.enumerated() {
            work = work.replacingOccurrences(of: "\u{E000}\(number)\u{E001}", with: span)
        }
        return work
    }
}
