import Foundation

public struct DiscoveredClaudeSession: Sendable, Equatable {
    public let pid: Int32
    public let sessionID: String
    public let cwd: String
    public let transcriptPath: String?
    public let status: String?

    public init(
        pid: Int32,
        sessionID: String,
        cwd: String,
        transcriptPath: String?,
        status: String?
    ) {
        self.pid = pid
        self.sessionID = sessionID
        self.cwd = cwd
        self.transcriptPath = transcriptPath
        self.status = status
    }
}

/// Discovers live Claude Code sessions from `~/.claude/sessions/*.json` so AIBar
/// stays aware of sessions that started before AIBar launched or restarted.
public enum ClaudeSessionDiscovery {
    public static var defaultSessionsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/sessions", isDirectory: true)
    }

    public static var defaultProjectsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects", isDirectory: true)
    }

    public static func discover(
        sessionsDirectory: URL? = nil,
        projectsDirectory: URL? = nil,
        isAlive: (Int32) -> Bool
    ) -> [DiscoveredClaudeSession] {
        let dir = sessionsDirectory ?? defaultSessionsDirectory
        let projDir = projectsDirectory ?? defaultProjectsDirectory
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil
        ) else {
            return []
        }

        var results: [DiscoveredClaudeSession] = []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let dto = try? JSONDecoder().decode(ClaudeSessionFileDTO.self, from: data),
                  dto.pid > 1,
                  !dto.sessionId.isEmpty,
                  isAlive(dto.pid) else {
                continue
            }

            let transcript = resolveTranscriptPath(
                cwd: dto.cwd,
                sessionID: dto.sessionId,
                projectsDirectory: projDir
            )
            results.append(DiscoveredClaudeSession(
                pid: dto.pid,
                sessionID: dto.sessionId,
                cwd: dto.cwd,
                transcriptPath: transcript,
                status: dto.status
            ))
        }
        return results.sorted { $0.pid < $1.pid }
    }

    public static func resolveTranscriptPath(
        cwd: String,
        sessionID: String,
        projectsDirectory: URL
    ) -> String? {
        guard !cwd.isEmpty else { return nil }
        let encodedCWD = cwd.replacingOccurrences(of: "/", with: "-")
        let candidate = projectsDirectory
            .appendingPathComponent(encodedCWD, isDirectory: true)
            .appendingPathComponent("\(sessionID).jsonl")
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate.path : nil
    }
}

private struct ClaudeSessionFileDTO: Decodable {
    let pid: Int32
    let sessionId: String
    let cwd: String
    let status: String?
}
