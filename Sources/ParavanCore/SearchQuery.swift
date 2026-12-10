// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Arama metni: boşlukla ayrılmış terimler (hepsi uymalı), "tırnaklı ifadeler" ve `kapsam:değer` önekleri
/// (app, host, ip, port, country, path, bundle, notes, state, pid, local …). Noktalı bir terim alan adı etiketleriyle eşleşir
/// ("bar.com" → foo.bar.com evet, foobar.com hayır); IP adresi içeren aralıklarla da eşleşebilir.
public struct SearchQuery: Equatable, Sendable {
    public struct Term: Equatable, Sendable {
        public var scope: String?
        public var value: String
    }

    public static let scopes: Set<String> = ["app", "host", "ip", "port", "country", "path", "bundle", "notes", "via", "user", "service", "org", "iface", "category", "proto", "state", "pid", "local"]

    /// Değeri tam eşleşen kapsamlar: `pid:12`, 123 numaralı süreçle eşleşmez.
    public static let exactScopes: Set<String> = ["pid"]

    /// Yalnızca kapsamlı terimle aranan alanlar: kapsamsız "192.168" ya da "443" her kaydın yerel ucuyla eşleşmesin.
    public static let scopedOnlyFields: Set<String> = ["state", "pid", "local"]

    public let terms: [Term]

    public init(_ text: String) {
        var terms: [Term] = []
        var current = ""
        var quoted = false
        func flush() {
            let word = current.trimmingCharacters(in: .whitespaces)
            current = ""
            guard !word.isEmpty else { return }
            if !quoted, let colon = word.firstIndex(of: ":"), Self.scopes.contains(String(word[..<colon]).lowercased()) {
                let value = String(word[word.index(after: colon)...])
                if !value.isEmpty { terms.append(Term(scope: String(word[..<colon]).lowercased(), value: value.lowercased())) }
            } else {
                terms.append(Term(scope: nil, value: word.lowercased()))
            }
        }
        for character in text {
            if character == "\"" {
                if quoted { flush() }
                quoted.toggle()
            } else if character == " ", !quoted {
                flush()
            } else {
                current.append(character)
            }
        }
        flush()
        self.terms = terms
    }

    public var isEmpty: Bool { terms.isEmpty }

    /// Kapsam menüsü: son terimin kapsamını `scope` yapar (varsa eskisinin yerine); metin boşsa ya da boşlukla
    /// bitiyorsa yeni bir `scope:` terimi başlatır. `scope` nil ise son terimin kapsamı kaldırılır.
    public static func applyingScope(_ scope: String?, to text: String) -> String {
        let prefix = scope.map { $0 + ":" } ?? ""
        if text.isEmpty || text.hasSuffix(" ") { return text + prefix }
        var head = ""
        var last = text
        if let space = text.lastIndex(of: " ") {
            head = String(text[...space])
            last = String(text[text.index(after: space)...])
        }
        if let colon = last.firstIndex(of: ":"), scopes.contains(String(last[..<colon]).lowercased()) {
            last = String(last[last.index(after: colon)...])
        }
        return head + prefix + last
    }

    /// Alanlara göre eşleşme: her terim, kapsamındaki (kapsamsızsa herhangi bir) alanda bulunmalı.
    public func matches(_ fields: [String: [String]]) -> Bool {
        terms.allSatisfy { term in
            let values = term.scope.map { fields[$0] ?? [] } ?? fields.flatMap { Self.scopedOnlyFields.contains($0.key) ? [] : $0.value }
            if let scope = term.scope, Self.exactScopes.contains(scope) { return values.contains { $0.lowercased() == term.value } }
            return values.contains { Self.value($0.lowercased(), matches: term.value) }
        }
    }

    /// Noktalı terim alan adı etiketleriyle, öteki terimler alt dizeyle eşleşir; IP terimi CIDR aralığına da uyar.
    public static func value(_ value: String, matches term: String) -> Bool {
        if let address = IPAddress.parse(term), let range = IPAddress.parseCIDR(value) { return range.contains(address) }
        if term.contains("."), IPAddress.parse(term) == nil, DomainName.isValid(term), DomainName.isValid(value) {
            return DomainName.host(value, isUnder: term)
        }
        return value.contains(term)
    }
}
