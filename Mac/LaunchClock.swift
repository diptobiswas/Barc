import Foundation

// With BARC_LAUNCH_TEST unset this compiles away. No timestamps from normal
// windows or site data are written. Only event names enter the trace.
enum LaunchClock {
  #if BARC_LAUNCH_TEST
  static let enabled=fixture && CommandLine.arguments.contains("--time-start")
  #endif
  @inline(__always) static func tick(_ name:String) {
    #if BARC_LAUNCH_TEST
    if enabled {fputs("START \(DispatchTime.now().uptimeNanoseconds) \(name)\n",stderr)}
    #endif
  }
}
