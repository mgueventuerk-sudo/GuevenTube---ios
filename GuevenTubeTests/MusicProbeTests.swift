import XCTest
import GuevenCore
@testable import GuevenTube

/// TEMPORÄR (Ursachensuche Musik): wird nach der Messung wieder entfernt.
final class MusicProbeTests: XCTestCase {
    func testProbeMusicResolve() async {
        let env = AppEnvironment.shared
        for round in 1...2 {
            for id in ["A2VpR8HahKc", "FGBhQbmPwH8", "dQw4w9WgXcQ"] {
                let t0 = Date()
                do {
                    let r = try await env.resolver.resolve(id, forceRefresh: true)
                    print("MUSICPROBE \(round) \(id) OK \(r.clientLabel) · \(r.summary)")
                } catch {
                    print("MUSICPROBE \(round) \(id) FAIL \(error)")
                    for a in (error as? PlaybackUnavailableError)?.attempts ?? [] { print("MUSICPROBE     \(a.displayLine())") }
                }
                let status = await env.poTokens.status
                print("MUSICPROBE \(round) \(id) token: \(status) · \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
            }
        }
    }
}
