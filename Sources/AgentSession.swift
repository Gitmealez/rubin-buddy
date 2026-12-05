import Foundation

// Keep this file to Foundation: tests/check_models.py compiles everything from
// `struct AgentSession:` down on its own and exercises it.

struct AgentSession: Codable {
    let id: String
    let project: String
    let phase: String
    let detail: String
    let updated: Double
    let event: String
    let provider: String?
    /// When a command last failed in this session, and when one last worked
    /// after failing — written by session-event.py.
    var failedAt: Double? = nil
    var recoveredAt: Double? = nil
    /// Subagents running right now (2.0). Shown as little helpers beside him.
    var helpers: Int? = nil
    /// When the phase changed, oldest first, up to 48 marks (2.0).
    var timeline: [Mark]? = nil
    /// The bundle ID of the app the session runs in, for "Take me there" (2.0).
    var host: String? = nil

    /// One phase change: `[timestamp, phase]` in the file.
    struct Mark: Codable {
        let time: Double
        let phase: String

        init(time: Double, phase: String) {
            self.time = time
            self.phase = phase
        }

        init(from decoder: Decoder) throws {
            var pair = try decoder.unkeyedContainer()
            time = try pair.decode(Double.self)
            phase = try pair.decode(String.self)
        }

        func encode(to encoder: Encoder) throws {
            var pair = encoder.unkeyedContainer()
            try pair.encode(time)
            try pair.encode(phase)
        }
    }

    var agentName: String { provider == "codex" ? "Codex" : "Claude" }
    var helperCount: Int { max(0, min(helpers ?? 0, 20)) }

    func effectivePhase(at now: Double) -> String {
        // Silence is not evidence of completion. Keep an unresolved wait until
        // that session resumes/ends; label stale work as unknown rather than done.
        if phase == "working", now - updated > 1800 { return "unknown" }
        return phase
    }

    /// When the current phase began: its timeline mark, else the last update.
    var phaseSince: Double {
        if let last = timeline?.last, last.phase == phase { return last.time }
        return updated
    }

    /// The last `window` seconds as runs of one phase each, oldest first, for
    /// the panel's little timeline. Time before the first mark is left out
    /// rather than guessed; stale work past 30 minutes turns "unknown".
    func segments(endingAt now: Double, window: Double = 3600) -> [(start: Double, end: Double, phase: String)] {
        let start = now - window
        var marks = timeline ?? []
        if marks.isEmpty || marks.last?.phase != phase { marks.append(Mark(time: phaseSince, phase: phase)) }
        var runs: [(start: Double, end: Double, phase: String)] = []
        for (index, mark) in marks.enumerated() {
            let end = index + 1 < marks.count ? marks[index + 1].time : now
            var from = max(mark.time, start)
            guard end > from, mark.phase != "ended" else { continue }
            if mark.phase == "working", index + 1 == marks.count, end - mark.time > 1800 {
                // The same rule as effectivePhase: past half an hour of silence
                // the work is "unknown", not still going.
                let staleFrom = max(mark.time + 1800, start)
                if staleFrom > from { runs.append((from, staleFrom, "working")) }
                from = max(from, staleFrom)
                runs.append((from, end, "unknown"))
                continue
            }
            runs.append((from, end, mark.phase))
        }
        return runs
    }

    /// "4m", "2h", "now": how long it's been in this phase.
    static func shortDuration(_ seconds: Double) -> String {
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        if seconds < 86400 { return "\(Int(seconds / 3600))h" }
        return "\(Int(seconds / 86400))d"
    }

    static func ordered(_ sessions: [AgentSession], at now: Double,
                        acknowledged: [String: Double]) -> [AgentSession] {
        let priority = ["waiting": 5, "ready": 4, "working": 3, "unknown": 2, "idle": 1]
        return sessions.filter {
            $0.phase != "ended" && now - $0.updated < 7 * 86400
                && ($0.phase != "ready" || (acknowledged[$0.id] ?? 0) < $0.updated)
        }.sorted {
            let a = priority[$0.effectivePhase(at: now)] ?? 0
            let b = priority[$1.effectivePhase(at: now)] ?? 0
            return a == b ? $0.updated > $1.updated : a > b
        }
    }
}
