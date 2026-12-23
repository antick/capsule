import CapsuleCore
import CapsuleUsage
import Foundation

/// Runs one of the Mac's own tools and returns what it printed, or nil if it
/// failed or ran past its time. Output is read while the tool runs, so a
/// long listing cannot fill the pipe and stall it.
func runTool(_ path: String, _ arguments: [String], timeout: Double = KeychainTool.timeoutSeconds) async -> String? {
  await withCheckedContinuation { continuation in
    DispatchQueue.global(qos: .utility).async {
      continuation.resume(returning: runToolNow(path, arguments, timeout: timeout))
    }
  }
}

private func runToolNow(_ path: String, _ arguments: [String], timeout: Double) -> String? {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: path)
  process.arguments = arguments
  let output = Pipe()
  process.standardOutput = output
  process.standardError = FileHandle.nullDevice
  process.standardInput = FileHandle.nullDevice
  let done = DispatchSemaphore(value: 0)
  process.terminationHandler = { _ in done.signal() }
  do { try process.run() } catch { return nil }
  var data = Data()
  let read = DispatchSemaphore(value: 0)
  DispatchQueue.global(qos: .utility).async {
    data = output.fileHandleForReading.readDataToEndOfFile()
    read.signal()
  }
  if done.wait(timeout: .now() + timeout) == .timedOut {
    process.terminate()
    _ = read.wait(timeout: .now() + 1)
    return nil
  }
  // A child still holding the pipe could leave the reader running; give up
  // rather than read what it is still writing.
  guard read.wait(timeout: .now() + timeout) == .success, process.terminationStatus == 0 else { return nil }
  return String(data: data, encoding: .utf8)
}

/// Runs a program for its effect alone. Its output goes nowhere, so a helper
/// it leaves running cannot hold a pipe open; it is stopped at the deadline.
func runCommand(_ path: String, _ arguments: [String], timeout: Double) async -> Bool {
  await withCheckedContinuation { continuation in
    DispatchQueue.global(qos: .utility).async {
      let process = Process()
      process.executableURL = URL(fileURLWithPath: path)
      process.arguments = arguments
      process.standardOutput = FileHandle.nullDevice
      process.standardError = FileHandle.nullDevice
      process.standardInput = FileHandle.nullDevice
      let done = DispatchSemaphore(value: 0)
      process.terminationHandler = { _ in done.signal() }
      do { try process.run() } catch {
        continuation.resume(returning: false)
        return
      }
      if done.wait(timeout: .now() + timeout) == .timedOut {
        process.terminate()
        continuation.resume(returning: false)
        return
      }
      continuation.resume(returning: process.terminationStatus == 0)
    }
  }
}

/// Runs a tool's documented command and collects what it printed. The run gets
/// an empty private folder, no input, and an `open` that does nothing ahead of
/// the real one, so a signed-out tool cannot open a login page by itself.
func runReport(_ path: String, _ arguments: [String], environment: [String: String], timeout: Double) async
  -> CommandReport?
{
  await withCheckedContinuation { continuation in
    DispatchQueue.global(qos: .utility).async {
      continuation.resume(returning: runReportNow(path, arguments, environment: environment, timeout: timeout))
    }
  }
}

private func runReportNow(_ path: String, _ arguments: [String], environment: [String: String], timeout: Double)
  -> CommandReport?
{
  let files = FileManager.default
  guard files.isExecutableFile(atPath: path) else { return nil }
  let unfinished = CommandReport(status: nil)
  let folder = files.temporaryDirectory.appendingPathComponent("capsule-\(UUID().uuidString)", isDirectory: true)
  defer { try? files.removeItem(at: folder) }
  let blocked = folder.appendingPathComponent("open")
  // Written to files, not pipes: a helper left running cannot hold them open.
  let output = folder.appendingPathComponent("output")
  let errors = folder.appendingPathComponent("errors")
  let owner: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
  guard (try? files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: owner)) != nil,
    files.createFile(atPath: blocked.path, contents: Data("#!/bin/sh\nexit 1\n".utf8), attributes: owner),
    files.createFile(atPath: output.path, contents: nil), files.createFile(atPath: errors.path, contents: nil),
    let outputHandle = try? FileHandle(forWritingTo: output), let errorHandle = try? FileHandle(forWritingTo: errors)
  else { return unfinished }
  defer {
    try? outputHandle.close()
    try? errorHandle.close()
  }
  var variables = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
  variables["PATH"] = [folder.path, variables["PATH"] ?? SystemTools.defaultPath].joined(separator: ":")
  variables["BROWSER"] = blocked.path
  let process = Process()
  process.executableURL = URL(fileURLWithPath: path)
  process.arguments = arguments
  process.environment = variables
  process.currentDirectoryURL = folder
  process.standardInput = FileHandle.nullDevice
  process.standardOutput = outputHandle
  process.standardError = errorHandle
  let done = DispatchSemaphore(value: 0)
  process.terminationHandler = { _ in done.signal() }
  do { try process.run() } catch { return unfinished }
  if done.wait(timeout: .now() + timeout) == .timedOut {
    process.terminate()
    if done.wait(timeout: .now() + SystemTools.stopGraceSeconds) == .timedOut { kill(process.processIdentifier, SIGKILL) }
    return unfinished
  }
  guard let printed = try? Data(contentsOf: output) else { return unfinished }
  let complaints = (try? Data(contentsOf: errors)) ?? Data()
  return CommandReport(
    status: Int(process.terminationStatus), output: String(decoding: printed, as: UTF8.self),
    errors: String(decoding: complaints, as: UTF8.self))
}

public enum SystemTools {
  public static let defaultPath = "/usr/bin:/bin:/usr/sbin:/sbin"
  /// How long a stopped program has to leave before it is killed.
  public static let stopGraceSeconds = 2.0
}
