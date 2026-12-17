// Trains Search's on-device route classifier (Create ML, maximum entropy over words) and writes it
// compiled to Resources/RouterModel.mlmodelc, which RouteClassifier.swift loads with NLModel.
//
//   swiftc -O scripts/routing/train.swift -o build/train-router && build/train-router
//
// Data: scripts/routing/train.jsonl ({"q","label"}; gen.sh writes most of it). Scored on
// bench.jsonl ({"q","route","fresh"}), which it never trains on. Tried and dropped (2026-12-17): a
// small network on Apple's contextual embeddings (47/56) and Create ML's BERT transfer learning
// (51/56, ~7 ms); this one got 53/56 in well under a millisecond, and its misses are less sure.
import CoreML
import CreateML
import Foundation
import NaturalLanguage

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath)
let dir = root.appendingPathComponent("scripts/routing")
func rows(_ name: String) -> [[String: Any]] {
    let text = (try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)) ?? ""
    return text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
}
let train = rows("train.jsonl"), bench = rows("bench.jsonl")
let table = try MLDataTable(dictionary: ["text": train.map { ($0["q"] as! String).lowercased() },
                                         "label": train.map { $0["label"] as! String }])
let params = MLTextClassifier.ModelParameters(validation: .split(strategy: .automatic),
                                              algorithm: .maxEnt(revision: 1), language: .english)
let model = try MLTextClassifier(trainingData: table, textColumn: "text", labelColumn: "label", parameters: params)
print("trained on \(train.count): held-out accuracy \(String(format: "%.1f%%", (1 - model.validationMetrics.classificationError) * 100))")

let raw = root.appendingPathComponent("build/RouterModel.mlmodel")
try model.write(to: raw, metadata: MLModelMetadata(author: "NotchApp", shortDescription: "Search route classifier", version: "1"))
let compiled = try MLModel.compileModel(at: raw)
let dest = root.appendingPathComponent("Resources/RouterModel.mlmodelc")
try? FileManager.default.removeItem(at: dest)
try FileManager.default.copyItem(at: compiled, to: dest)
let nl = try NLModel(contentsOf: dest)

// Benchmark: route accuracy, needs-web accuracy, and what each confidence threshold would leave
// to the classifier (the rest go to the LLM router).
var results: [(ok: Bool, score: Double)] = []
var freshRight = 0, freshTotal = 0
for r in bench {
    let q = (r["q"] as! String).lowercased(), want = r["route"] as! String
    let h = nl.predictedLabelHypotheses(for: q, maximumCount: 20)
    var byRoute: [String: Double] = [:]
    for (label, p) in h { byRoute[label.hasPrefix("web") ? "web" : label, default: 0] += p }
    let best = byRoute.max { $0.value < $1.value }!
    results.append((best.key == want, best.value))
    if best.key != want { print("  ✗ \(q) → \(best.key) \(String(format: "%.2f", best.value)) (want \(want))") }
    if want == "web" {
        freshTotal += 1
        let fresh = (h["web_fresh"] ?? 0) / max((h["web_fresh"] ?? 0) + (h["web_known"] ?? 0), 1e-9)
        if (fresh >= 0.5) == (r["fresh"] as! Bool) { freshRight += 1 } else { print("  ✗ needs-web: \(q) \(String(format: "%.2f", fresh))") }
    }
}
print("benchmark: route \(results.filter(\.ok).count)/\(bench.count), needs-web \(freshRight)/\(freshTotal)")
for t in [0.5, 0.6, 0.7, 0.8, 0.9] {
    let sure = results.filter { $0.score >= t }
    print("  threshold \(t): classifier decides \(sure.count)/\(bench.count), \(sure.filter(\.ok).count) of them right")
}
print("wrote \(dest.path)")
