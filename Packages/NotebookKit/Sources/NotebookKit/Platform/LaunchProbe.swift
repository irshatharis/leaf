#if os(iOS)
import UIKit

/// With `-NotebookLaunchProbe YES`, prints how long after the process started the first frame came, and the first
/// frame with a note's text on screen, for Tools/measure-ios.sh. Off, it costs one defaults read.
@MainActor
enum LaunchProbe {
    private static var link: CADisplayLink?
    private static var sawFrame = false

    static func startIfRequested(workspace: Workspace) {
        guard link == nil, !sawFrame, UserDefaults.standard.bool(forKey: "NotebookLaunchProbe") else { return }
        let target = Target(workspace: workspace)
        link = CADisplayLink(target: target, selector: #selector(Target.tick))
        link?.add(to: .main, forMode: .common)
    }

    private final class Target: NSObject {
        let workspace: Workspace
        init(workspace: Workspace) { self.workspace = workspace }

        @objc func tick() {
            MainActor.assumeIsolated {
                if !LaunchProbe.sawFrame {
                    LaunchProbe.sawFrame = true
                    LaunchProbe.report("frame")
                }
                let editor = workspace.editor
                guard workspace.note?.isLoaded == true, editor.textView.window != nil, !editor.isWaitingForText else { return }
                LaunchProbe.report("note")
                LaunchProbe.link?.invalidate()
                LaunchProbe.link = nil
            }
        }
    }

    private static func report(_ what: String) {
        let ms = Date().timeIntervalSince(processStart) * 1000
        print(String(format: "LEAF_LAUNCH %@ %.0f", what, ms))
        fflush(stdout)
    }

    private static let processStart: Date = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return Date() }
        let start = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000)
    }()
}
#endif
