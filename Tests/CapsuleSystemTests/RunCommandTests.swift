import CapsuleUsage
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

  @Test func aReportCarriesOutputErrorsAndStatus() async {
    let script = "echo said; echo complained >&2; echo $GIVEN; exit 3"
    let report = await runReport("/bin/sh", ["-c", script], environment: ["GIVEN": "value"], timeout: 5)
    #expect(report?.status == 3)
    #expect(report?.output == "said\nvalue\n")
    #expect(report?.errors == "complained\n")
  }

  /// A signed-out tool must not be able to open a login page by itself.
  @Test func aReportCannotOpenABrowserAndLeavesNothingBehind() async {
    let script = "command -v open; open https://example.invalid || echo refused; pwd -P"
    let report = await runReport("/bin/sh", ["-c", script], environment: [:], timeout: 5)
    let lines = report?.output.split(separator: "\n").map(String.init) ?? []
    #expect(lines.count == 3 && lines[0] != "/usr/bin/open" && lines[1] == "refused")
    #expect(!FileManager.default.fileExists(atPath: lines.last ?? "/"))
  }

  @Test func aHungReportIsUnfinishedAndAMissingOneIsNil() async {
    let started = Date()
    #expect(await runReport("/bin/sleep", ["10"], environment: [:], timeout: 0.5) == CommandReport(status: nil))
    #expect(Date().timeIntervalSince(started) < 5)
    #expect(await runReport("/nonexistent/agy", [], environment: [:], timeout: 5) == nil)
    #expect(await MacUsageHost(runsCommands: false).runReport("/bin/echo", [], environment: [:], timeout: 5) == nil)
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
