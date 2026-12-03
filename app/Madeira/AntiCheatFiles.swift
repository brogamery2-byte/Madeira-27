// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright 2026 Madeira contributors
// Madeira Converter Exception: see LICENSE-EXCEPTION.md

import Foundation

/// Finds the anti-cheat that comes with an installed game by its files, so a game is
/// recognised whichever store it came from and without a list of titles. Only names are
/// looked at (three levels of folders, at most 4000 entries): nothing is opened or run.
enum AntiCheatFiles {
    /// In order of how sure it is that the game cannot run: EA's anti-cheat first.
    enum Kind: CaseIterable {
        case ea, battlEye, easyAntiCheat

        var name: String {
            switch self {
            case .ea: return "EA's anti-cheat"
            case .battlEye: return "BattlEye"
            case .easyAntiCheat: return "Easy Anti-Cheat"
            }
        }

        /// What to tell the player, as plain text.
        var note: String {
            switch self {
            case .ea:
                return "This game uses EA's anti-cheat, which cannot run in Madeira. It may not start, or may close soon after it does."
            case .battlEye, .easyAntiCheat:
                return "This game includes \(name). It may not start in Madeira, or may close soon after it does."
            }
        }

        /// Whether a file or folder name (lowercased) belongs to this anti-cheat: EA's launcher
        /// and installer programs (EAAntiCheat.GameServiceLauncher.exe), BattlEye's folder and
        /// BEClient/BEService files, and Easy Anti-Cheat's folder and setup programs.
        func matches(name: String, isDirectory: Bool) -> Bool {
            switch self {
            case .ea: return !isDirectory && name.hasPrefix("eaanticheat")
            case .battlEye: return name == "battleye" || name.hasPrefix("beclient") || name.hasPrefix("beservice")
            case .easyAntiCheat: return name.hasPrefix("easyanticheat")
            }
        }
    }

    nonisolated static func detect(in folder: URL, maxDepth: Int = 3, maxEntries: Int = 4000) -> Kind? {
        let fm = FileManager.default
        var queue: [(url: URL, depth: Int)] = [(folder, 1)]
        var found: Set<Kind> = []
        var seen = 0
        while !queue.isEmpty {
            let current = queue.removeFirst()
            guard let urls = try? fm.contentsOfDirectory(at: current.url, includingPropertiesForKeys: [.isDirectoryKey]) else { continue }
            for url in urls {
                seen += 1
                if seen > maxEntries { return Kind.allCases.first { found.contains($0) } }
                let name = url.lastPathComponent.lowercased()
                let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                for kind in Kind.allCases where kind.matches(name: name, isDirectory: isDirectory) { found.insert(kind) }
                if isDirectory, current.depth < maxDepth { queue.append((url, current.depth + 1)) }
            }
        }
        return Kind.allCases.first { found.contains($0) }
    }

    /// detect(in:) remembered for a minute: a cell or a details page asks again at every redraw.
    @MainActor private static var memo: [String: (kind: Kind?, at: Date)] = [:]

    @MainActor static func cached(in folder: URL) -> Kind? {
        let key = folder.path
        if let known = memo[key], Date().timeIntervalSince(known.at) < 60 { return known.kind }
        let kind = detect(in: folder)
        memo[key] = (kind, Date())
        return kind
    }
}
