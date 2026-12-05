import Foundation
import Testing

@testable import CapsuleSystem

@Suite("Running a program for its effect")
struct RunCommandTests {
  @Test func aCleanExitIsSuccess() async {
    #expect(await runCommand("/usr/bin/true", [], timeout: 5))
  }

  @Test func aFailingExitIsNot() async {
    #expect(await runCommand("/usr/bin/false", [], timeout: 5) == false)
  }

  @Test func aMissingProgramIsNot() async {
    #expect(await runCommand("/nonexistent/grok", ["models"], timeout: 5) == false)
  }

  /// A program that hangs is stopped at the deadline, not waited on.
  @Test func aHangIsStoppedAtTheDeadline() async {
    let started = Date()
    #expect(await runCommand("/bin/sleep", ["10"], timeout: 0.5) == false)
    #expect(Date().timeIntervalSince(started) < 5)
  }
}
