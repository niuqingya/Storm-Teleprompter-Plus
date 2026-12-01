import Cocoa
import CoreGraphics
import FlutterMacOS

final class ExternalDisplayController: NSObject {
  private static let channelName = "storm_teleprompter/external_display"

  private final class OutputPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
  }

  private final class Output {
    let id = UUID()
    let displayID: CGDirectDisplayID
    let panel: OutputPanel
    let engine: FlutterEngine
    let channel: FlutterMethodChannel
    var isReady = false
    var configuration: Any?
    var viewport: Any?

    init(
      displayID: CGDirectDisplayID, panel: OutputPanel, engine: FlutterEngine,
      channel: FlutterMethodChannel
    ) {
      self.displayID = displayID
      self.panel = panel
      self.engine = engine
      self.channel = channel
    }
  }

  private weak var mainWindow: NSWindow?
  private let mainChannel: FlutterMethodChannel
  private var output: Output?
  private var mainWindowIsClosing = false

  init(mainWindow: NSWindow, messenger: FlutterBinaryMessenger) {
    self.mainWindow = mainWindow
    mainChannel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    super.init()

    mainChannel.setMethodCallHandler { [weak self] call, result in
      DispatchQueue.main.async { [weak self] in
        guard let self = self else {
          result(FlutterMethodNotImplemented)
          return
        }
        self.handle(call, result: result)
      }
    }

    let notifications = NotificationCenter.default
    notifications.addObserver(
      self, selector: #selector(displayChanged),
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
    notifications.addObserver(
      self, selector: #selector(displayChanged),
      name: NSWindow.didChangeScreenNotification, object: mainWindow)
    notifications.addObserver(
      self, selector: #selector(mainWindowWillClose),
      name: NSWindow.willCloseNotification, object: mainWindow)
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "open":
      result(open())
    case "close":
      close()
      result(nil)
    case "update":
      if let payload = call.arguments as? [String: Any] {
        update(payload)
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func open() -> FlutterError? {
    guard !mainWindowIsClosing else {
      return FlutterError(code: "OPEN_FAILED", message: "The main window is closing.", details: nil)
    }
    let targets = extendedScreens()
    if let output = output,
       targets.contains(where: { $0.id == output.displayID }) {
      return nil
    }
    close()
    guard let target = targets.first else {
      return FlutterError(
        code: "NO_EXTERNAL_DISPLAY", message: "No extended display is available.", details: nil)
    }

    let panel = OutputPanel(
      contentRect: NSRect(origin: .zero, size: target.screen.frame.size),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false,
      screen: target.screen)
    panel.isReleasedWhenClosed = false
    panel.isExcludedFromWindowsMenu = true
    panel.hidesOnDeactivate = false
    panel.ignoresMouseEvents = true
    panel.hasShadow = false
    panel.backgroundColor = .black
    panel.isOpaque = true
    panel.animationBehavior = .none
    panel.level = .statusBar
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

    let engine = FlutterEngine(name: "storm-external-display", project: nil, allowHeadlessExecution: true)
    let content = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
    content.backgroundColor = .black
    let channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: engine.binaryMessenger)
    let next = Output(displayID: target.id, panel: panel, engine: engine, channel: channel)
    let outputID = next.id
    channel.setMethodCallHandler { [weak self] call, result in
      DispatchQueue.main.async { [weak self] in
        guard call.method == "ready" else {
          result(FlutterMethodNotImplemented)
          return
        }
        self?.ready(outputID: outputID)
        result(nil)
      }
    }
    output = next

    // Attaching the view to a visible panel before this would let viewWillAppear
    // start Flutter's default entrypoint instead of the read-only display isolate.
    guard engine.run(withEntrypoint: "externalDisplayMain") else {
      close()
      return FlutterError(code: "OPEN_FAILED", message: "Could not start the display engine.", details: nil)
    }
    panel.contentViewController = content
    panel.setFrame(target.screen.frame, display: true)
    panel.orderFrontRegardless()
    return nil
  }

  private func update(_ payload: [String: Any]) {
    guard let output = output, let viewport = payload["viewport"] else { return }
    output.viewport = viewport
    if let configuration = payload["configuration"] {
      output.configuration = configuration
    }
    if output.isReady {
      output.channel.invokeMethod("update", arguments: payload)
    }
  }

  private func ready(outputID: UUID) {
    guard let output = output, output.id == outputID, !output.isReady else { return }
    output.isReady = true
    guard let viewport = output.viewport else { return }
    var payload = ["viewport": viewport]
    if let configuration = output.configuration {
      payload["configuration"] = configuration
    }
    output.channel.invokeMethod("update", arguments: payload)
  }

  private func close() {
    guard let current = output else { return }
    output = nil
    current.channel.setMethodCallHandler(nil)
    current.panel.orderOut(nil)
    current.panel.contentViewController = nil
    current.panel.close()
    current.engine.shutDownEngine()
  }

  @objc private func mainWindowWillClose(_ notification: Notification) {
    mainWindowIsClosing = true
    close()
  }

  @objc private func displayChanged(_ notification: Notification) {
    guard let output = output else { return }
    guard let target = extendedScreens().first(where: { $0.id == output.displayID }) else {
      close()
      mainChannel.invokeMethod("closed", arguments: "displayUnavailable")
      return
    }
    if output.panel.frame != target.screen.frame {
      output.panel.setFrame(target.screen.frame, display: true)
    }
  }

  private func extendedScreens() -> [(screen: NSScreen, id: CGDirectDisplayID)] {
    guard let source = mainWindow?.screen, let sourceID = displayID(of: source) else { return [] }
    return NSScreen.screens.compactMap { screen in
      guard let id = displayID(of: screen), id != sourceID,
            CGDisplayIsActive(id) != 0, CGDisplayIsInMirrorSet(id) == 0 else { return nil }
      return (screen, id)
    }
  }

  private func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
    let key = NSDeviceDescriptionKey("NSScreenNumber")
    return (screen.deviceDescription[key] as? NSNumber)?.uint32Value
  }
}
