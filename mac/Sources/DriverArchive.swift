// 1401
// Copyright (c) 2026 NullMoth Systems. SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation

/// "Install a driver archive": any NullMoth-format driver package (NullMoth's own nullmoth-nvidia-X.tar.gz or a fork's
/// build such as HighDelay's nvidia-macos-driver-X-nvk.tar.gz) picked by the user, installed with the options its own
/// pkgroot/install.sh accepts. The options are read from that install.sh, so a newer package's new switches show up
/// without an app update, and whatever the page sends back is checked against that same list before it reaches root.
enum DriverArchive {
    struct Option: Equatable {
        enum Kind: Equatable { case choice([String]), value, flag }
        let name: String      // "--dlss"
        let kind: Kind
    }

    /// Switches 1401 itself sets, or that make no sense from the app.
    static let reserved: Set<String> = ["--payload", "--help", "-h", "--check", "--dry-run"]

    /// The options in an install.sh's argument loop: case arms such as `--dlss=yes)`, `--a=x|--a=y)`, `--audio-only)`
    /// and `--efi-target)` (an arm that reads "$2" takes a value). Patterns with glob characters are skipped.
    static func options(installScript s: String) -> [Option] {
        var order: [String] = []
        var choices: [String: [String]] = [:]
        var kinds: [String: Option.Kind] = [:]
        let lines = s.components(separatedBy: "\n")
        for (i, raw) in lines.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("--"), let close = line.firstIndex(of: ")") else { continue }
            let pattern = String(line[..<close])
            guard !pattern.contains(where: { "*?[] \t\"'$".contains($0) }) else { continue }
            // the arm's body: the rest of this line and, for multi-line arms, up to the closing ";;"
            var body = String(line[line.index(after: close)...])
            var j = i + 1
            while !body.contains(";;") && j < lines.count && j < i + 12 { body += "\n" + lines[j]; j += 1 }
            for alt in pattern.split(separator: "|").map(String.init) {
                guard alt.range(of: #"^--[a-z0-9][a-z0-9-]*(=[A-Za-z0-9._-]+)?$"#, options: .regularExpression) != nil else { continue }
                let parts = alt.split(separator: "=", maxSplits: 1).map(String.init)
                let name = parts[0]
                guard !reserved.contains(name) else { continue }
                if !order.contains(name) { order.append(name) }
                if parts.count == 2 {
                    if !(choices[name]?.contains(parts[1]) ?? false) { choices[name, default: []].append(parts[1]) }
                } else if kinds[name] == nil {
                    kinds[name] = body.contains("$2") ? .value : .flag
                }
            }
        }
        return order.map { n in
            if let c = choices[n] { return Option(name: n, kind: .choice(c)) }
            return Option(name: n, kind: kinds[n] ?? .flag)
        }
    }

    /// A value for a value-taking option (an EFI target such as disk0s1 or /Volumes/EFI/EFI/OC): one argument, no
    /// shell or option syntax.
    static func plainValue(_ v: String) -> Bool {
        !v.isEmpty && v.count <= 200 && !v.hasPrefix("-") && v.range(of: #"^[A-Za-z0-9 ._/-]+$"#, options: .regularExpression) != nil
            && !v.contains("..")
    }

    /// The page's selection -> install.sh arguments, or nil if any of it is not one of `options`. The selection maps an
    /// option name to: a choice value, "on" for a flag, or the value text; an empty string means "leave it to the
    /// installer's default". The arguments come out in the order the installer lists its options.
    static func arguments(selection: [String: String], options: [Option]) -> [String]? {
        let known = Dictionary(uniqueKeysWithValues: options.map { ($0.name, $0) })
        for k in selection.keys where known[k] == nil { return nil }
        var out: [String] = []
        for o in options {
            guard let v = selection[o.name], !v.isEmpty else { continue }
            switch o.kind {
            case .choice(let values): guard values.contains(v) else { return nil }; out.append("\(o.name)=\(v)")
            case .flag: guard v == "on" else { return nil }; out.append(o.name)
            case .value: guard plainValue(v) else { return nil }; out += [o.name, v]
            }
        }
        return out
    }

    /// What the page shows about the archive: its options, and the package's own VERSION and identity when present.
    static func describe(options: [Option]) -> [[String: Any]] {
        options.map { o in
            switch o.kind {
            case .choice(let v): return ["name": o.name, "kind": "choice", "values": v]
            case .value: return ["name": o.name, "kind": "value"]
            case .flag: return ["name": o.name, "kind": "flag"]
            }
        }
    }

    /// One file out of a .tar.gz, read with the system tar; nil when it is missing or larger than `limit` bytes.
    static func member(_ archive: String, _ path: String, limit: Int = 2 << 20) -> String? {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        p.arguments = ["-xzOf", archive, path]
        let o = Pipe(); p.standardOutput = o; p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        guard p.terminationStatus == 0, !d.isEmpty, d.count <= limit else { return nil }
        return String(data: d, encoding: .utf8)
    }

    /// Every entry sits under pkgroot/ (what the setup script unpacks and runs).
    static func layoutOK(_ archive: String) -> Bool {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        p.arguments = ["-tzf", archive]
        let o = Pipe(); p.standardOutput = o; p.standardError = Pipe()
        do { try p.run() } catch { return false }
        let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { return false }
        let names = String(decoding: d, as: UTF8.self).split(separator: "\n")
        return !names.isEmpty && names.allSatisfy { ($0.hasPrefix("pkgroot/") || $0 == "pkgroot") && !$0.contains("/../") }
            && names.contains("pkgroot/install.sh")
    }

    /// The version in a package's file name or, failing that, its VERSION file.
    static func version(name: String, versionFile: String?) -> String {
        for re in [#"^nullmoth-nvidia-([0-9]+(\.[0-9]+)*)\.tar\.gz$"#, #"^nvidia-macos-driver-([0-9]+(\.[0-9]+)*)(-[a-z0-9]+)*\.tar\.gz$"#] {
            if let r = name.range(of: re, options: .regularExpression) {
                let s = String(name[r])
                if let v = s.range(of: #"[0-9]+(\.[0-9]+)*"#, options: .regularExpression) { return String(s[v]) }
            }
        }
        let v = versionFile?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return v.range(of: #"^[0-9]+(\.[0-9]+)*"#, options: .regularExpression).map { String(v[$0]) } ?? ""
    }
}
