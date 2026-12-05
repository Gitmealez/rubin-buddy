import AppKit
import CoreAudio
import Darwin
import ImageIO
import UniformTypeIdentifiers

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
    var agentName: String { provider == "codex" ? "Codex" : "Claude" }

    func effectivePhase(at now: Double) -> String {
        // Silence is not evidence of completion. Keep an unresolved wait until
        // that session resumes/ends; label stale work as unknown rather than done.
        if phase == "working", now - updated > 1800 { return "unknown" }
        return phase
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
