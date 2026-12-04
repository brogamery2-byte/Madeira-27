// SPDX-License-Identifier: GPL-3.0-or-later
// Madeira Converter Exception: see LICENSE-EXCEPTION.md
//
//  CrashLens: the offline rule-based analyzer from CrashLens (MIT, engine/
//  crashlens-engine.js in this folder) with Madeira's own pattern pack, run in
//  JavaScriptCore. Settings › Advanced › Diagnostics › "Analyze last session"
//  reads the last session log, lets the engine recognize what it already knows
//  from Madeira's log lines ([thunk-slot] WEDGE, [jit-pool] EXHAUSTED,
//  [no-footprint], AV EXEC, wine: Unhandled page fault, err:module, …) and says
//  what happened and what to try. Everything is local: no network, no AI.
//
//  The engine's rules are data (CrashLens/madeira-patterns.json, checked by
//  tests/host/check-crashlens-madeira.py with the fixtures beside it); the
//  bundle is built by CrashLens/engine/build.mjs from the pinned upstream
//  commit. This file only loads it and shows what it returns.

import Foundation
import JavaScriptCore
import SwiftUI
import UIKit

enum CrashLens {
    /// The bundle in the app: CrashLens/engine/crashlens-engine.js.
    static let engineResource = "crashlens-engine"
    /// The upstream commit the bundle was built from.
    static let engineCommit = "fb53aa8"

    enum Failure: LocalizedError {
        case noLog
        case unreadable(String)
        case engineMissing
        case engineFailed(String)

        var errorDescription: String? {
            switch self {
            case .noLog:
                return "Madeira has no session log yet. Start a game once, then analyze the session."
            case .unreadable(let name):
                return "Madeira could not read \(name)."
            case .engineMissing:
                return "This build is missing the CrashLens engine (\(CrashLens.engineResource).js)."
            case .engineFailed(let reason):
                return "The CrashLens engine stopped: \(reason)"
            }
        }
    }

    /// A log to analyze: Documents/madeira-last-game-log.txt (the last session
    /// with a game in it, kept by LogSummary.swift), else the previous run's log,
    /// else this run's. Same order Get Help from Claude shares them in.
    struct Source {
        let url: URL
        let name: String
    }

    /// What the sheet shows: which log, how big, and the engine's answer (nil
    /// when the engine knows no rule for these lines).
    struct Report: Identifiable {
        let id = UUID()
        let source: String
        let bytes: Int
        let note: String?
        let analysis: CrashLensAnalysis?

        /// The footer under the log's name.
        var footer: String {
            var parts = ["\(bytes.formatted()) bytes from Documents/\(source)."]
            if let note { parts.append(note) }
            return parts.joined(separator: " ")
        }

        /// For "Copy report": plain text, so it can be pasted into a bug report.
        var text: String {
            var out = ["# CrashLens: Documents/\(source)"]
            if let analysis {
                out.append("\(analysis.title) — confidence \(analysis.conf.score)%")
                out.append("Pattern: \(analysis.pattern), language: \(analysis.language), platform: \(analysis.platform)")
                out.append("")
                out.append("What happened: \(analysis.summary)")
                out.append("Why: \(analysis.why)")
                if !analysis.fixes.isEmpty {
                    out.append("")
                    out.append("What to try:")
                    for fix in analysis.fixes {
                        var line = "- \(fix.t) (\(fix.d), risk \(fix.r)): \(fix.w)"
                        if let command = fix.c { line += " — \(command)" }
                        out.append(line)
                    }
                }
                if !analysis.avoid.isEmpty {
                    out.append("")
                    out.append("What not to do:")
                    for line in analysis.avoid { out.append("- \(line)") }
                }
                if !analysis.evidence.isEmpty {
                    out.append("")
                    out.append("Lines in the log:")
                    for line in analysis.evidence { out.append("  \(line.n): \(line.t)") }
                }
            } else {
                out.append("No CrashLens rule matches this log's last lines.")
            }
            if let note { out.append(""); out.append(note) }
            return out.joined(separator: "\n") + "\n"
        }
    }

    // MARK: - Reading the log

    static func lastSessionLog() throws -> Source {
        let fm = FileManager.default
        guard let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { throw Failure.noLog }
        for name in [LogSummary.gameLogName, "madeira-log.prev.txt", "madeira-log.txt"] {
            let url = documents.appendingPathComponent(name)
            let size = ((try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
            if size > 0 { return Source(url: url, name: name) }
        }
        throw Failure.noLog
    }

    /// The last session, analyzed. The log is read and the engine run off the
    /// main thread; call it from a background queue.
    static func analyzeLastSession() throws -> Report {
        let source = try lastSessionLog()
        guard let text = try? String(contentsOf: source.url, encoding: .utf8) else {
            throw Failure.unreadable(source.name)
        }
        let (trimmed, note) = try trim(text)
        let analysis = try analyze(trimmed)
        let answer = analysis.map { "\($0.pattern) (\($0.conf.score)%)" } ?? "no known pattern"
        LogStore.shared.log("[crashlens] \(source.name): \(answer)")
        return Report(source: source.name, bytes: text.utf8.count, note: note, analysis: analysis)
    }

    // MARK: - The engine

    /// JavaScriptCore is not thread safe: every call goes through one queue.
    private static let queue = DispatchQueue(label: "madeira.crashlens.engine")
    private static var context: JSContext?

    private static func engine() throws -> JSContext {
        if let context { return context }
        guard let url = Bundle.main.url(forResource: engineResource, withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8) else { throw Failure.engineMissing }
        guard let fresh = JSContext() else { throw Failure.engineMissing }
        let box = CrashLensEngineError()
        fresh.exceptionHandler = { _, exception in box.message = exception?.toString() ?? "unknown error" }
        fresh.evaluateScript(source, withSourceURL: url)
        if let message = box.message { throw Failure.engineFailed(message) }
        guard let api = fresh.objectForKeyedSubscript("CrashLensEngine"), api.isObject else {
            throw Failure.engineMissing
        }
        context = fresh
        return fresh
    }

    private static func api(_ name: String) throws -> JSValue {
        guard let function = try engine().objectForKeyedSubscript("CrashLensEngine")?
            .objectForKeyedSubscript(name), function.isObject else { throw Failure.engineMissing }
        return function
    }

    /// reduceLog: a log over 1,000,000 characters or 8000 lines is cut down to
    /// the lines around errors first. Returns the text and why it was cut.
    static func trim(_ text: String) throws -> (String, String?) {
        try queue.sync { () -> (String, String?) in
            guard let result = try api("shrink").call(withArguments: [text]), result.isArray,
                  let reduced = result.atIndex(0)?.toString() else { throw Failure.engineMissing }
            let noteValue = result.atIndex(1)
            let note: String? = noteValue == nil || noteValue!.isNull ? nil : noteValue!.toString()
            return (reduced, note)
        }
    }

    /// nil when no rule matched and the log has no Exception/Error line: the
    /// same `null` the CrashLens analyzer returns.
    static func analyze(_ text: String) throws -> CrashLensAnalysis? {
        try queue.sync { () -> CrashLensAnalysis? in
            guard let json = try api("analyzeJSON").call(withArguments: [text])?.toString() else {
                throw Failure.engineMissing
            }
            if json == "null" { return nil }
            guard let data = json.data(using: .utf8) else { throw Failure.engineFailed("the answer was not text") }
            return try JSONDecoder().decode(CrashLensAnalysis.self, from: data)
        }
    }
}

/// Carries a JavaScript exception out of the engine's exception handler.
private final class CrashLensEngineError {
    var message: String?
}

// MARK: - What the engine returns

/// The fields of CrashLens' AnalysisResult the app shows (src/analyzer/types.ts).
struct CrashLensAnalysis: Decodable, Identifiable {
    let title: String
    let language: String
    let platform: String
    let summary: String
    let why: String
    let pattern: String
    let evidence: [Evidence]
    let fixes: [Fix]
    let avoid: [String]
    let doc: String?
    let conf: Confidence

    var id: String { pattern + "|" + title }

    struct Evidence: Decodable, Identifiable {
        let n: Int
        let t: String
        var id: Int { n }
    }

    struct Fix: Decodable, Identifiable {
        let t: String
        let d: String
        let r: String
        let w: String
        let c: String?
        var id: String { t }
    }

    struct Confidence: Decodable {
        let score: Int
        let items: [Item]

        struct Item: Decodable, Identifiable {
            let label: String
            let points: Int
            let ok: Bool
            var id: String { label }
        }
    }
}

// MARK: - Settings › Diagnostics

/// "Analyze last session": reads the last log, shows what CrashLens makes of it.
struct CrashLensButton: View {
    @State private var report: CrashLens.Report?
    @State private var message: String?
    @State private var running = false

    var body: some View {
        Button {
            run()
        } label: {
            HStack {
                Label("Analyze last session", systemImage: "waveform.path.ecg")
                Spacer()
                if running { ProgressView() }
            }
        }
        .disabled(running)
        .sheet(item: $report) { report in
            NavigationStack { CrashLensReportView(report: report) }
        }
        .alert("Could not analyze the log", isPresented: showingMessage) {
            Button("OK", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private var showingMessage: Binding<Bool> {
        Binding(get: { message != nil }, set: { if !$0 { message = nil } })
    }

    private func run() {
        running = true
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let report = try CrashLens.analyzeLastSession()
                DispatchQueue.main.async {
                    self.report = report
                    self.running = false
                }
            } catch {
                let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                DispatchQueue.main.async {
                    self.message = text
                    self.running = false
                }
            }
        }
    }
}

/// One analysis: what happened, why, what to try, the lines it read and how sure it is.
struct CrashLensReportView: View {
    let report: CrashLens.Report
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        Form {
            Section {
                if let analysis = report.analysis {
                    LabeledContent("Known problem", value: analysis.title)
                    LabeledContent("Language", value: analysis.language)
                    LabeledContent("Confidence", value: "\(analysis.conf.score)%")
                } else {
                    Text("No CrashLens rule matches these lines. The log may be from a session that ended normally, or a failure no rule describes yet.")
                }
            } header: {
                Text(report.source)
            } footer: {
                Text(report.footer)
            }

            if let analysis = report.analysis {
                Section("What happened") { Text(analysis.summary) }
                Section("Why") { Text(analysis.why) }

                if !analysis.fixes.isEmpty {
                    Section("What to try") {
                        ForEach(analysis.fixes) { fix in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(fix.t).font(.headline)
                                Text(fix.w)
                                HStack(spacing: 6) {
                                    Text(fix.d)
                                    Text("·")
                                    Text("Risk \(fix.r.lowercased())")
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                if let command = fix.c {
                                    Text(command)
                                        .font(.system(.caption, design: .monospaced))
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }
                }

                if !analysis.avoid.isEmpty {
                    Section("What not to do") {
                        ForEach(analysis.avoid, id: \.self) { line in
                            Text(line)
                        }
                    }
                }

                if !analysis.evidence.isEmpty {
                    Section {
                        ForEach(analysis.evidence) { line in
                            Text("\(line.n): \(line.t)")
                                .font(.system(.caption, design: .monospaced))
                        }
                    } header: {
                        Text("Lines it read")
                    } footer: {
                        Text("Line numbers are in the analyzed log.")
                    }
                }

                Section("Confidence") {
                    ForEach(analysis.conf.items) { item in
                        HStack {
                            Image(systemName: item.ok ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(item.ok ? Color.green : Color.secondary)
                            Text(item.label)
                            Spacer()
                            Text("+\(item.points)").foregroundStyle(.secondary)
                        }
                    }
                }

                if let doc = analysis.doc, let url = URL(string: doc) {
                    Section { Link("More about this error", destination: url) }
                }
            }

            Section {
                Button(copied ? "Copied" : "Copy report", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = report.text
                    copied = true
                }
            }
        }
        .navigationTitle("Last session")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
    }
}
