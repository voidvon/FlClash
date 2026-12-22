import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
    private var hiddenAtLaunch = false
    private var flutterEngine: FlutterEngine?

    override func awakeFromNib() {
        let engine = FlutterEngine(
            name: "io.flutter",
            project: nil,
            allowHeadlessExecution: true
        )
        RegisterGeneratedPlugins(registry: engine)
        self.flutterEngine = engine

        let flutterViewController = FlutterViewController(
            engine: engine,
            nibName: nil,
            bundle: nil
        )
        let windowFrame = self.frame
        self.contentViewController = flutterViewController
        self.setFrame(windowFrame, display: true)

        super.awakeFromNib()
    }

    @objc func detachFlutterView() {
        guard let engine = flutterEngine else {
            return
        }
        let windowFrame = self.frame
        if let controller = engine.viewController {
            controller.view.removeFromSuperview()
            engine.viewController = nil
        }
        self.contentViewController = nil
        self.setFrame(windowFrame, display: false)
    }

    @objc func attachFlutterView() -> Bool {
        guard let engine = flutterEngine else {
            return false
        }
        if engine.viewController == nil {
            let windowFrame = self.frame
            let controller = FlutterViewController(
                engine: engine,
                nibName: nil,
                bundle: nil
            )
            self.contentViewController = controller
            self.setFrame(windowFrame, display: false)
        }
        return engine.viewController != nil
    }

    override public func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        super.order(place, relativeTo: otherWin)
        // Only the first order hides the window, which Dart shows once it is configured.
        if !hiddenAtLaunch {
            hiddenAtLaunch = true
            setIsVisible(false)
        }
    }
}
