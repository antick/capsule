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

  /// The command-line tool's host never runs another program.
  @Test func aHostWithCommandsOffRunsNothing() async {
    #expect(await MacUsageHost(runsCommands: false).runCommand("/usr/bin/true", [], timeout: 5) == false)
    #expect(await MacUsageHost().runCommand("/usr/bin/true", [], timeout: 5))
  }

  /// A reader's note survives a new host over the same store, as after a relaunch.
  @Test func marksSurviveANewHost() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let store = JSONStore(directory: folder)
    await MacUsageHost(marks: store).saveMark("grok.renewal", "abc")
    await MacUsageHost(marks: store).saveMark("other", "def")
    #expect(await MacUsageHost(marks: store).loadMark("grok.renewal") == "abc")
    #expect(await MacUsageHost().loadMark("grok.renewal") == nil)
  }
}
