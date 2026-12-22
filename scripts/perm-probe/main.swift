import AppKit
// Tries what Local Lyrics does (a file inside Spotify.app) once a second, optionally asking macOS for App Management.
let args = CommandLine.arguments
let ask = args.contains("ask")
let log = URL(fileURLWithPath: "/tmp/probe/\(args.last!).txt")
FileManager.default.createFile(atPath: log.path, contents: nil)
let h = try! FileHandle(forWritingTo: log)
let t0 = Date()
func say(_ s: String) { h.write("\(String(format: "%.1f", Date().timeIntervalSince(t0))) \(s)\n".data(using: .utf8)!) }
func tryWrite() -> String {
  let p = "/Applications/Spotify.app/Contents/Resources/Apps/.probe"
  let fd = open(p, O_CREAT | O_WRONLY, 0o644)
  if fd < 0 { return "errno \(errno)" }
  close(fd); unlink(p); return "ok"
}
let service = "kTCCServiceSystemPolicyAppBundles" as CFString
let lib = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_NOW)
typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32
typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void
let app = NSApplication.shared
app.setActivationPolicy(.regular)
class D: NSObject, NSApplicationDelegate {
  var last = ""
  func applicationDidFinishLaunching(_ n: Notification) {
    if let s = dlsym(lib, "TCCAccessPreflight") { say("preflight \(unsafeBitCast(s, to: Preflight.self)(service, nil)) (0 allowed, 1 denied, 2 not asked)") } else { say("no TCCAccessPreflight") }
    if ask {
      if let s = dlsym(lib, "TCCAccessRequest") { say("asking"); unsafeBitCast(s, to: Request.self)(service, nil) { say("answer \($0)") } } else { say("no TCCAccessRequest") }
    }
    Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
      if ask && Date().timeIntervalSince(t0) < 12 { return }
      let r = tryWrite(); if r != self.last { say("write: \(r)"); self.last = r }
    }
  }
}
let d = D(); app.delegate = d; app.run()
