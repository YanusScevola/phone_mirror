import AVFoundation
import Cocoa
import CoreMedia
import CoreImage
import CoreVideo
import FlutterMacOS
import MetalKit
import VideoToolbox

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    let registrar = flutterViewController.registrar(forPlugin: "NativeMirrorPlugin")
    NativeMirrorPlugin.shared.register(
      engine: flutterViewController.engine,
      registrar: registrar
    )

    super.awakeFromNib()
  }
}

private enum PreviewChromePalette {
  static let bg1 = NSColor(red: 15 / 255, green: 18 / 255, blue: 22 / 255, alpha: 1)
  static let bg3 = NSColor(red: 26 / 255, green: 31 / 255, blue: 38 / 255, alpha: 1)
  static let line1 = NSColor(red: 30 / 255, green: 36 / 255, blue: 44 / 255, alpha: 1)
  static let ink1 = NSColor(red: 230 / 255, green: 233 / 255, blue: 238 / 255, alpha: 1)
  static let ink2 = NSColor(red: 169 / 255, green: 177 / 255, blue: 189 / 255, alpha: 1)
}

private protocol NativeMirrorPreviewBackend: AnyObject {
  func start()
  func stop()
  func statsSnapshot() -> [String: Any]
}

private final class WeakNativeMirrorPlatformView {
  weak var value: NativeMirrorPlatformView?

  init(_ value: NativeMirrorPlatformView) {
    self.value = value
  }
}

fileprivate final class DetachedNativeMirrorPreview {
  let contentView: NSView
  private var backend: NativeMirrorPreviewBackend?

  init(contentView: NSView, backend: NativeMirrorPreviewBackend) {
    self.contentView = contentView
    self.backend = backend
  }

  deinit {
    backend?.stop()
  }

  func statsSnapshot() -> [String: Any] {
    backend?.statsSnapshot() ?? [:]
  }

  func renderedVideoRectInContentView() -> CGRect? {
    guard let metalView = contentView as? NativeMirrorMetalView else {
      return nil
    }

    let rect = metalView.renderedVideoRectInViewBounds()
    return rect.width > 0 && rect.height > 0 ? rect : nil
  }

  fileprivate func renderGeometryInContentView() -> NativeMirrorRenderGeometry? {
    guard let metalView = contentView as? NativeMirrorMetalView else {
      return nil
    }

    let geometry = metalView.renderGeometryInViewBounds()
    return geometry.isValid ? geometry : nil
  }
}

final class NativeMirrorPlugin {
  static let shared = NativeMirrorPlugin()

  private var engine: FlutterEngine?
  private var callbacksChannel: FlutterMethodChannel?
  private var textures: [Int64: NativeMirrorTexture] = [:]
  private var previewViews: [Int64: WeakNativeMirrorPlatformView] = [:]
  private var detachedPreviewWindowController: DetachedPreviewWindowController?

  func register(
    engine: FlutterEngine,
    registrar: FlutterPluginRegistrar
  ) {
    self.engine = engine
    let channel = FlutterMethodChannel(
      name: "phone_mirror/native_mirror",
      binaryMessenger: registrar.messenger
    )
    callbacksChannel = FlutterMethodChannel(
      name: "phone_mirror/native_mirror_callbacks",
      binaryMessenger: registrar.messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call: call, result: result)
    }
    registrar.register(
      NativeMirrorViewFactory(plugin: self),
      withId: NativeMirrorPlatformView.viewType
    )
  }

  private func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "start":
      guard
        let engine = engine,
        let args = call.arguments as? [String: Any],
        let host = args["host"] as? String,
        let port = args["port"] as? Int
      else {
        result(FlutterError(code: "bad_args", message: "Missing host or port", details: nil))
        return
      }

      let texture = NativeMirrorTexture(
        registry: engine,
        host: host,
        port: UInt32(port)
      )
      let textureId = engine.register(texture)
      guard textureId != 0 else {
        result(FlutterError(code: "texture_failed", message: "Could not register texture", details: nil))
        return
      }
      texture.textureId = textureId
      textures[textureId] = texture
      texture.start()
      result(textureId)

    case "stop":
      guard
        let engine = engine,
        let args = call.arguments as? [String: Any],
        let textureId = args["textureId"] as? Int64
      else {
        result(FlutterError(code: "bad_args", message: "Missing textureId", details: nil))
        return
      }
      if let texture = textures.removeValue(forKey: textureId) {
        texture.stop()
        engine.unregisterTexture(textureId)
      }
      result(nil)

    case "getStats":
      guard
        let args = call.arguments as? [String: Any],
        let id = args["textureId"] as? Int64 ?? args["viewId"] as? Int64
      else {
        result(FlutterError(code: "bad_args", message: "Missing view identifier", details: nil))
        return
      }
      if let texture = textures[id] {
        result(texture.statsSnapshot())
      } else if let previewView = previewViews[id]?.value {
        result(previewView.statsSnapshot())
      } else {
        previewViews.removeValue(forKey: id)
        result(FlutterError(code: "not_found", message: "Preview not found", details: nil))
      }

    case "showDetachedWindow":
      guard
        let args = call.arguments as? [String: Any]
      else {
        result(FlutterError(code: "bad_args", message: "Missing detached preview arguments", details: nil))
        return
      }
      let title = args["title"] as? String ?? "Device Preview"
      let rotationTurns = args["rotationTurns"] as? Double ?? 0
      guard let preview = activePreviewForDetaching() else {
        result(FlutterError(
          code: "no_active_preview",
          message: "No active native preview view is available to float.",
          details: nil
        ))
        return
      }
      detachedPreviewWindowController?.close()
      let controller = DetachedPreviewWindowController(
        plugin: self,
        title: title,
        rotationTurns: rotationTurns,
        preview: preview
      )
      detachedPreviewWindowController = controller
      controller.showWindow(nil)
      controller.window?.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
      result(nil)

    case "closeDetachedWindow":
      detachedPreviewWindowController?.close()
      detachedPreviewWindowController = nil
      result(nil)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  fileprivate func nativePreviewVideoConnected(host: String, port: Int) {
    DispatchQueue.main.async { [weak self] in
      self?.callbacksChannel?.invokeMethod(
        "nativePreviewVideoConnected",
        arguments: [
          "host": host,
          "port": port,
        ]
      )
    }
  }

  fileprivate func sendPreviewPointer(
    phase: String,
    x: CGFloat,
    y: CGFloat,
    stats: [String: Any],
    inputSize explicitInputSize: NativeMirrorPreviewInputSize? = nil
  ) {
    let inputSize = resolvedPreviewInputSize(explicitInputSize, stats: stats)
    DispatchQueue.main.async { [weak self] in
      self?.callbacksChannel?.invokeMethod(
        "previewPointer",
        arguments: [
          "phase": phase,
          "x": Double(x),
          "y": Double(y),
          "inputWidth": inputSize.width,
          "inputHeight": inputSize.height,
          "videoWidth": positiveInt(stats["width"]) ?? inputSize.width,
          "videoHeight": positiveInt(stats["height"]) ?? inputSize.height,
        ]
      )
    }
  }

  fileprivate func sendPreviewScroll(
    x: CGFloat,
    y: CGFloat,
    hScroll: CGFloat,
    vScroll: CGFloat,
    stats: [String: Any],
    inputSize explicitInputSize: NativeMirrorPreviewInputSize? = nil
  ) {
    let inputSize = resolvedPreviewInputSize(explicitInputSize, stats: stats)
    DispatchQueue.main.async { [weak self] in
      self?.callbacksChannel?.invokeMethod(
        "previewPointer",
        arguments: [
          "phase": "scroll",
          "x": Double(x),
          "y": Double(y),
          "hScroll": Double(hScroll),
          "vScroll": Double(vScroll),
          "inputWidth": inputSize.width,
          "inputHeight": inputSize.height,
          "videoWidth": positiveInt(stats["width"]) ?? inputSize.width,
          "videoHeight": positiveInt(stats["height"]) ?? inputSize.height,
        ]
      )
    }
  }

  fileprivate func registerPreviewView(_ previewView: NativeMirrorPlatformView, id: Int64) {
    previewViews[id] = WeakNativeMirrorPlatformView(previewView)
  }

  fileprivate func unregisterPreviewView(id: Int64) {
    previewViews.removeValue(forKey: id)
  }

  fileprivate func detachedWindowDidClose() {
    detachedPreviewWindowController = nil
    callbacksChannel?.invokeMethod("detachedWindowClosed", arguments: nil)
  }

  private func activePreviewForDetaching() -> DetachedNativeMirrorPreview? {
    for (id, weakView) in previewViews {
      guard let view = weakView.value else {
        previewViews.removeValue(forKey: id)
        continue
      }
      if !view.isDetached, let preview = view.detachPreviewContent() {
        return preview
      }
    }
    return nil
  }
}

final class NativeMirrorViewFactory: NSObject, FlutterPlatformViewFactory {
  private weak var plugin: NativeMirrorPlugin?

  init(plugin: NativeMirrorPlugin) {
    self.plugin = plugin
    super.init()
  }

  func create(
    withViewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> NSView {
    let previewView = NativeMirrorPlatformView(
      viewIdentifier: viewId,
      arguments: args,
      plugin: plugin
    )
    plugin?.registerPreviewView(previewView, id: viewId)
    return previewView
  }

  func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? {
    FlutterStandardMessageCodec.sharedInstance()
  }
}

final class NativeMirrorPlatformView: NSView {
  static let viewType = "phone_mirror/native_mirror_view"

  private let viewId: Int64
  private weak var plugin: NativeMirrorPlugin?
  private var contentView: NSView?
  private var backend: NativeMirrorPreviewBackend?
  private let pointerCaptureView = NativeMirrorPointerCaptureView(frame: .zero)
  private let bootstrapError: String?
  fileprivate var isDetached = false

  fileprivate init(
    viewIdentifier viewId: Int64,
    arguments args: Any?,
    plugin: NativeMirrorPlugin?
  ) {
    self.viewId = viewId
    self.plugin = plugin

    let arguments = args as? [String: Any]
    let host = arguments?["host"] as? String
    let port = arguments?["port"] as? Int
    let backendName = arguments?["backendName"] as? String ?? "scrcpy/metal"
    let rawStream = arguments?["rawStream"] as? Bool ?? false
    let capturePointers = arguments?["capturePointers"] as? Bool ?? true
    let preferredVideoWidth = positiveInt(arguments?["videoWidth"]) ?? 0
    let preferredVideoHeight = positiveInt(arguments?["videoHeight"]) ?? 0

    if let host, let port, let metalView = NativeMirrorMetalView.make(frame: .zero) {
      self.contentView = metalView
      self.backend = NativeMirrorTexture(
        registry: nil,
        host: host,
        port: UInt32(port),
        backendName: "metal \(backendName)",
        rawStream: rawStream,
        expectDummyByte: rawStream,
        preferredDisplayWidth: preferredVideoWidth,
        preferredDisplayHeight: preferredVideoHeight,
        onStreamConnected: { [weak plugin] in
          plugin?.nativePreviewVideoConnected(host: host, port: port)
        },
        onFrame: { [weak metalView] pixelBuffer, visibleRect in
          metalView?.enqueue(pixelBuffer: pixelBuffer, visibleRect: visibleRect)
        }
      )
      bootstrapError = nil
    } else if let host, let port, !rawStream {
      let displayView = NativeMirrorDisplayView(frame: .zero)
      self.contentView = displayView
      self.backend = NativeMirrorDisplayRenderer(
        host: host,
        port: UInt32(port),
        backendName: backendName,
        onStreamConnected: { [weak plugin] in
          plugin?.nativePreviewVideoConnected(host: host, port: port)
        },
        displayLayer: displayView.displayLayer
      )
      bootstrapError = nil
    } else {
      contentView = nil
      backend = nil
      bootstrapError = rawStream
        ? "Native raw preview requires Metal on macOS."
        : "Missing host or port for native preview."
    }

    super.init(frame: .zero)
    wantsLayer = true
    layer = CALayer()
    layer?.backgroundColor = NSColor.black.cgColor
    pointerCaptureView.translatesAutoresizingMaskIntoConstraints = true
    pointerCaptureView.autoresizingMask = [.width, .height]
    pointerCaptureView.wantsLayer = true
    pointerCaptureView.layer?.backgroundColor = NSColor.clear.cgColor
    if let contentView {
      addSubview(contentView)
      if capturePointers {
        pointerCaptureView.onPointerPoint = { [weak self] phase, point in
          guard let self, let backend = self.backend else {
            return
          }

          let stats = backend.statsSnapshot()

          let mappedPoint: NativeMirrorMappedPoint?
          if let metalView = self.contentView as? NativeMirrorMetalView {
            let geometry = metalView.renderGeometryInViewBounds()
            mappedPoint = normalizedPointInRenderedVideoGeometry(
              from: point,
              geometry: geometry,
              debugPhase: phase,
              stats: stats
            ) ?? normalizedVideoPoint(
              from: point,
              in: self.pointerCaptureView.bounds,
              stats: stats,
              debugPhase: phase
            ).map { NativeMirrorMappedPoint(normalizedPoint: $0, inputSize: nil) }
          } else {
            mappedPoint = normalizedVideoPoint(
              from: point,
              in: self.pointerCaptureView.bounds,
              stats: stats,
              debugPhase: phase
            ).map { NativeMirrorMappedPoint(normalizedPoint: $0, inputSize: nil) }
          }

          guard let mappedPoint else {
            return
          }

          self.plugin?.sendPreviewPointer(
            phase: phase,
            x: mappedPoint.normalizedPoint.x,
            y: mappedPoint.normalizedPoint.y,
            stats: stats,
            inputSize: mappedPoint.inputSize
          )
        }
        pointerCaptureView.onScrollPoint = { [weak self] point, hScroll, vScroll in
          guard let self, let backend = self.backend else {
            return
          }

          let stats = backend.statsSnapshot()

          let mappedPoint: NativeMirrorMappedPoint?
          if let metalView = self.contentView as? NativeMirrorMetalView {
            let geometry = metalView.renderGeometryInViewBounds()
            mappedPoint = normalizedPointInRenderedVideoGeometry(
              from: point,
              geometry: geometry,
              debugPhase: "scroll",
              stats: stats
            ) ?? normalizedVideoPoint(
              from: point,
              in: self.pointerCaptureView.bounds,
              stats: stats,
              debugPhase: "scroll"
            ).map { NativeMirrorMappedPoint(normalizedPoint: $0, inputSize: nil) }
          } else {
            mappedPoint = normalizedVideoPoint(
              from: point,
              in: self.pointerCaptureView.bounds,
              stats: stats,
              debugPhase: "scroll"
            ).map { NativeMirrorMappedPoint(normalizedPoint: $0, inputSize: nil) }
          }

          guard let mappedPoint else {
            return
          }

          self.plugin?.sendPreviewScroll(
            x: mappedPoint.normalizedPoint.x,
            y: mappedPoint.normalizedPoint.y,
            hScroll: hScroll,
            vScroll: vScroll,
            stats: stats,
            inputSize: mappedPoint.inputSize
          )
        }
        addSubview(pointerCaptureView)
      }
      backend?.start()
    }
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func layout() {
    super.layout()
    contentView?.frame = bounds
    if pointerCaptureView.superview != nil {
      pointerCaptureView.frame = bounds
    }
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard pointerCaptureView.superview != nil else {
      return nil
    }
    if bounds.contains(point) {
      let pointerPoint = pointerCaptureView.convert(point, from: self)
      if pointerCaptureView.bounds.contains(pointerPoint) {
        return pointerCaptureView
      }
    }
    return super.hitTest(point)
  }

  deinit {
    backend?.stop()
  }

  fileprivate func detachPreviewContent() -> DetachedNativeMirrorPreview? {
    guard let contentView, let backend else {
      return nil
    }
    isDetached = true
    contentView.removeFromSuperview()
    self.contentView = nil
    self.backend = nil
    return DetachedNativeMirrorPreview(contentView: contentView, backend: backend)
  }

  func statsSnapshot() -> [String: Any] {
    if let backend {
      return backend.statsSnapshot()
    }
    return [
      "backend": "scrcpy/metal",
      "packetFps": 0.0,
      "displayFps": 0.0,
      "throughputMbps": 0.0,
      "receivedPackets": 0,
      "decodedFrames": 0,
      "presentedFrames": 0,
      "droppedPackets": 0,
      "pendingDecodeFrames": 0,
      "width": Int(bounds.width.rounded()),
      "height": Int(bounds.height.rounded()),
      "displayWidth": Int(bounds.width.rounded()),
      "displayHeight": Int(bounds.height.rounded()),
      "lastError": bootstrapError ?? "",
    ]
  }
}

fileprivate struct NativeMirrorPreviewInputSize {
  let width: Int
  let height: Int

  static let zero = NativeMirrorPreviewInputSize(width: 0, height: 0)

  var isValid: Bool {
    width > 0 && height > 0
  }
}

fileprivate struct NativeMirrorRenderGeometry {
  let renderedRectInViewBounds: CGRect
  let inputSize: NativeMirrorPreviewInputSize

  static let zero = NativeMirrorRenderGeometry(
    renderedRectInViewBounds: .zero,
    inputSize: .zero
  )

  var isValid: Bool {
    renderedRectInViewBounds.width > 0 &&
      renderedRectInViewBounds.height > 0 &&
      inputSize.isValid
  }
}

fileprivate struct NativeMirrorMappedPoint {
  let normalizedPoint: CGPoint
  let inputSize: NativeMirrorPreviewInputSize?
}

private func normalizedVideoPoint(
  from point: CGPoint,
  in bounds: CGRect,
  stats: [String: Any],
  debugPhase: String? = nil
) -> CGPoint? {
  guard bounds.width > 0, bounds.height > 0 else {
    return nil
  }

  let videoWidth = stats["width"] as? Int ?? 0
  let videoHeight = stats["height"] as? Int ?? 0
  let displayWidth = positiveInt(stats["displayWidth"]) ?? videoWidth
  let displayHeight = positiveInt(stats["displayHeight"]) ?? videoHeight
  let videoRect = fittedVideoRect(
    in: bounds,
    videoWidth: displayWidth,
    videoHeight: displayHeight
  )
  guard videoRect.width > 0, videoRect.height > 0 else {
    return nil
  }

  guard videoRect.contains(point) else {
    return nil
  }
  let normalizedPoint = CGPoint(
    x: (point.x - videoRect.minX) / videoRect.width,
    y: 1 - ((point.y - videoRect.minY) / videoRect.height)
  )
  debugPreviewCoordinateMapping(
    phase: debugPhase,
    point: point,
    previewRect: bounds,
    visibleRect: videoRect,
    normalizedPoint: normalizedPoint,
    stats: stats
  )
  return normalizedPoint
}

private func normalizedPointInRenderedVideoGeometry(
  from point: CGPoint,
  geometry: NativeMirrorRenderGeometry,
  debugPhase: String? = nil,
  stats: [String: Any]
) -> NativeMirrorMappedPoint? {
  guard geometry.isValid else {
    return nil
  }

  let renderedRect = geometry.renderedRectInViewBounds
  guard renderedRect.contains(point) else {
    return nil
  }

  let normalizedPoint = CGPoint(
    x: (point.x - renderedRect.minX) / renderedRect.width,
    y: 1 - ((point.y - renderedRect.minY) / renderedRect.height)
  )

  debugPreviewCoordinateMapping(
    phase: debugPhase,
    point: point,
    previewRect: renderedRect,
    visibleRect: renderedRect,
    normalizedPoint: normalizedPoint,
    stats: stats,
    inputSize: geometry.inputSize
  )

  return NativeMirrorMappedPoint(
    normalizedPoint: normalizedPoint,
    inputSize: geometry.inputSize
  )
}

private func positiveInt(_ value: Any?) -> Int? {
  guard let intValue = value as? Int, intValue > 0 else {
    return nil
  }
  return intValue
}

private func previewInputSize(_ stats: [String: Any]) -> NativeMirrorPreviewInputSize {
  let width = positiveInt(stats["displayWidth"]) ?? positiveInt(stats["width"]) ?? 0
  let height = positiveInt(stats["displayHeight"]) ?? positiveInt(stats["height"]) ?? 0
  return NativeMirrorPreviewInputSize(width: width, height: height)
}

private func resolvedPreviewInputSize(
  _ explicitInputSize: NativeMirrorPreviewInputSize?,
  stats: [String: Any]
) -> NativeMirrorPreviewInputSize {
  if let explicitInputSize, explicitInputSize.isValid {
    return explicitInputSize
  }
  return previewInputSize(stats)
}

private func fittedVideoRect(
  in bounds: CGRect,
  videoWidth: Int,
  videoHeight: Int
) -> CGRect {
  guard bounds.width > 0, bounds.height > 0, videoWidth > 0, videoHeight > 0 else {
    return bounds
  }

  let videoAspect = CGFloat(videoWidth) / CGFloat(videoHeight)
  let boundsAspect = bounds.width / bounds.height
  if boundsAspect > videoAspect {
    let width = bounds.height * videoAspect
    return CGRect(
      x: bounds.minX + (bounds.width - width) / 2,
      y: bounds.minY,
      width: width,
      height: bounds.height
    )
  }

  let height = bounds.width / videoAspect
  return CGRect(
    x: bounds.minX,
    y: bounds.minY + (bounds.height - height) / 2,
    width: bounds.width,
    height: height
  )
}

private func visiblePixelBufferRect(
  _ pixelBuffer: CVPixelBuffer,
  preferredWidth: Int = 0,
  preferredHeight: Int = 0
) -> CGRect {
  let pixelRect = CGRect(
    x: 0,
    y: 0,
    width: CGFloat(CVPixelBufferGetWidth(pixelBuffer)),
    height: CGFloat(CVPixelBufferGetHeight(pixelBuffer))
  )
  guard pixelRect.width > 0, pixelRect.height > 0 else {
    return .zero
  }

  let cleanRect = CVImageBufferGetCleanRect(pixelBuffer).standardized
  if cleanRect.width > 0, cleanRect.height > 0 {
    let clippedCleanRect = cleanRect.intersection(pixelRect)
    if clippedCleanRect.width > 0,
       clippedCleanRect.height > 0,
       !nearlyEqualRects(clippedCleanRect, pixelRect) {
      return clippedCleanRect
    }
  }

  if preferredWidth > 0,
     preferredHeight > 0,
     CGFloat(preferredWidth) <= pixelRect.width,
     CGFloat(preferredHeight) <= pixelRect.height {
    return CGRect(
      x: pixelRect.minX,
      y: pixelRect.minY,
      width: CGFloat(preferredWidth),
      height: CGFloat(preferredHeight)
    )
  }

  if cleanRect.width > 0, cleanRect.height > 0 {
    let clippedCleanRect = cleanRect.intersection(pixelRect)
    if clippedCleanRect.width > 0, clippedCleanRect.height > 0 {
      return clippedCleanRect
    }
  }

  return pixelRect
}

private func nearlyEqualRects(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
  abs(lhs.minX - rhs.minX) < 0.5
    && abs(lhs.minY - rhs.minY) < 0.5
    && abs(lhs.width - rhs.width) < 0.5
    && abs(lhs.height - rhs.height) < 0.5
}

private func roundedPositiveInt(_ value: CGFloat) -> Int {
  guard value.isFinite, value > 0 else {
    return 0
  }
  return max(1, Int(value.rounded()))
}

private func debugPreviewCoordinateMapping(
  phase: String?,
  point: CGPoint,
  previewRect: CGRect,
  visibleRect: CGRect,
  normalizedPoint: CGPoint,
  stats: [String: Any],
  inputSize explicitInputSize: NativeMirrorPreviewInputSize? = nil
) {
#if DEBUG
  let inputSize = resolvedPreviewInputSize(explicitInputSize, stats: stats)
  let inputWidth = inputSize.width
  let inputHeight = inputSize.height
  let rawInputWidth = positiveInt(stats["width"]) ?? 0
  let rawInputHeight = positiveInt(stats["height"]) ?? 0
  let displayWidth = positiveInt(stats["displayWidth"]) ?? 0
  let displayHeight = positiveInt(stats["displayHeight"]) ?? 0
  let adbX = inputWidth > 0
    ? min(max(Int((normalizedPoint.x * CGFloat(inputWidth - 1)).rounded()), 0), inputWidth - 1)
    : 0
  let adbY = inputHeight > 0
    ? min(max(Int((normalizedPoint.y * CGFloat(inputHeight - 1)).rounded()), 0), inputHeight - 1)
    : 0
  let phaseLabel = phase ?? "unknown"
  print(
    "[DevicePreviewInput] phase=\(phaseLabel) " +
      "point=(\(format(point.x)),\(format(point.y))) " +
      "previewRect=(x:\(format(previewRect.minX)),y:\(format(previewRect.minY)),w:\(format(previewRect.width)),h:\(format(previewRect.height))) " +
      "visibleRect=(x:\(format(visibleRect.minX)),y:\(format(visibleRect.minY)),w:\(format(visibleRect.width)),h:\(format(visibleRect.height))) " +
      "normalized=(\(format(normalizedPoint.x)),\(format(normalizedPoint.y))) " +
      "adb=(\(adbX),\(adbY)) " +
      "callbackInput=(\(inputWidth),\(inputHeight)) " +
      "rawInput=(\(rawInputWidth),\(rawInputHeight)) display=(\(displayWidth),\(displayHeight))"
  )
#endif
}

private func format(_ value: CGFloat) -> String {
  String(format: "%.3f", Double(value))
}

final class DetachedPreviewWindowController: NSWindowController, NSWindowDelegate {
  private weak var plugin: NativeMirrorPlugin?
  private let detachedContentView: DetachedPreviewWindowView

  fileprivate init(
    plugin: NativeMirrorPlugin,
    title: String,
    rotationTurns: Double,
    preview: DetachedNativeMirrorPreview
  ) {
    self.plugin = plugin
    self.detachedContentView = DetachedPreviewWindowView(
      preview: preview,
      rotationTurns: rotationTurns
    )
    let initialContentSize = DetachedPreviewWindowView.preferredContentSize(
      rotationTurns: rotationTurns
    )
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: initialContentSize),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false
    )
    window.title = title
    window.isReleasedWhenClosed = false
    window.backgroundColor = .windowBackgroundColor
    window.minSize = NSSize(width: 360, height: 360)
    window.level = .floating
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.isMovableByWindowBackground = true
    window.collectionBehavior = [.moveToActiveSpace]
    window.contentView = detachedContentView
    super.init(window: window)
    window.delegate = self
    window.center()
  }

  required init?(coder: NSCoder) {
    nil
  }

  func windowWillClose(_ notification: Notification) {
    plugin?.detachedWindowDidClose()
  }
}

final class DetachedPreviewWindowView: NSView {
  private static let phoneBaseSize = CGSize(width: 300, height: 623.33)
  private static let contentInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
  private static let viewportPadding: CGFloat = 24
  private static let controlsHeight: CGFloat = 44
  private static let stackSpacing: CGFloat = 14
  private static let minContentSize = CGSize(width: 392, height: 392)
  private static let rotationAnimationDuration: TimeInterval = 0.28

  private let viewportView = NSView(frame: .zero)
  private let phoneFitView = NSView(frame: .zero)
  private let phoneCanvasView = NSView(frame: .zero)
  private let phoneShellView = NSView(frame: .zero)
  private let previewClipView = NSView(frame: .zero)
  private let pointerCaptureView = NativeMirrorPointerCaptureView(frame: .zero)
  private let preview: DetachedNativeMirrorPreview
  private var rotationTurns: Double
  private var isAnimatingRotation = false
  private var rotationAnimationGeneration = 0
  private var minimumScaleDuringRotation: CGFloat?

  static func preferredContentSize(rotationTurns: Double) -> CGSize {
    let phoneSize = orientedPhoneSize(rotationTurns: rotationTurns)
    return CGSize(
      width: max(
        minContentSize.width,
        phoneSize.width + contentInsets.left + contentInsets.right + viewportPadding
      ),
      height: max(
        minContentSize.height,
        phoneSize.height + contentInsets.top + contentInsets.bottom + controlsHeight
          + stackSpacing + viewportPadding
      )
    )
  }

  private static func orientedPhoneSize(rotationTurns: Double) -> CGSize {
    let quarterTurns = normalizedQuarterTurns(rotationTurns)
    let isLandscape = quarterTurns % 2 == 1
    return isLandscape
      ? CGSize(width: phoneBaseSize.height, height: phoneBaseSize.width)
      : phoneBaseSize
  }

  private static func normalizedQuarterTurns(_ rotationTurns: Double) -> Int {
    let turns = Int((rotationTurns * 4).rounded()) % 4
    return turns >= 0 ? turns : turns + 4
  }

  fileprivate init(
    preview: DetachedNativeMirrorPreview,
    rotationTurns: Double
  ) {
    self.rotationTurns = rotationTurns
    self.preview = preview
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

    let controlsBar = makeControlsBar()
    addSubview(controlsBar)

    viewportView.translatesAutoresizingMaskIntoConstraints = false
    viewportView.wantsLayer = true
    viewportView.layer?.backgroundColor = NSColor.clear.cgColor
    addSubview(viewportView)

    phoneFitView.translatesAutoresizingMaskIntoConstraints = true
    phoneFitView.wantsLayer = true
    phoneFitView.layer = CALayer()
    phoneFitView.layer?.masksToBounds = false
    viewportView.addSubview(phoneFitView)

    phoneCanvasView.translatesAutoresizingMaskIntoConstraints = true
    phoneCanvasView.wantsLayer = true
    phoneCanvasView.layer = CALayer()
    phoneCanvasView.layer?.masksToBounds = false
    phoneFitView.addSubview(phoneCanvasView)

    phoneShellView.translatesAutoresizingMaskIntoConstraints = true
    phoneShellView.wantsLayer = true
    phoneShellView.layer = CALayer()
    phoneShellView.layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
    phoneShellView.layer?.backgroundColor = NSColor(calibratedWhite: 0.06, alpha: 1).cgColor
    phoneShellView.layer?.cornerRadius = 24
    phoneShellView.layer?.borderWidth = 1
    phoneShellView.layer?.borderColor = NSColor(calibratedWhite: 0.26, alpha: 1).cgColor
    phoneShellView.layer?.shadowColor = NSColor.black.cgColor
    phoneShellView.layer?.shadowOpacity = 0.26
    phoneShellView.layer?.shadowRadius = 18
    phoneShellView.layer?.shadowOffset = CGSize(width: 0, height: 8)
    phoneCanvasView.addSubview(phoneShellView)

    previewClipView.translatesAutoresizingMaskIntoConstraints = false
    previewClipView.wantsLayer = true
    previewClipView.layer = CALayer()
    previewClipView.layer?.backgroundColor = NSColor.black.cgColor
    previewClipView.layer?.cornerRadius = 18
    previewClipView.layer?.masksToBounds = true
    phoneShellView.addSubview(previewClipView)

    preview.contentView.translatesAutoresizingMaskIntoConstraints = false
    previewClipView.addSubview(preview.contentView)

    pointerCaptureView.translatesAutoresizingMaskIntoConstraints = true
    pointerCaptureView.onPointerPoint = { [weak self] phase, point in
      guard let self else {
        return
      }
      let stats = self.preview.statsSnapshot()
      guard let mappedPoint = self.normalizedPreviewPoint(
        fromCanvasPoint: point,
        stats: stats,
        debugPhase: phase
      ) else {
        return
      }
      self.window?.makeKey()
      NativeMirrorPlugin.shared.sendPreviewPointer(
        phase: phase,
        x: mappedPoint.normalizedPoint.x,
        y: mappedPoint.normalizedPoint.y,
        stats: stats,
        inputSize: mappedPoint.inputSize
      )
    }
    pointerCaptureView.onScrollPoint = { [weak self] point, hScroll, vScroll in
      guard let self else {
        return
      }
      let stats = self.preview.statsSnapshot()
      guard let mappedPoint = self.normalizedPreviewPoint(
        fromCanvasPoint: point,
        stats: stats,
        debugPhase: "scroll"
      ) else {
        return
      }
      self.window?.makeKey()
      NativeMirrorPlugin.shared.sendPreviewScroll(
        x: mappedPoint.normalizedPoint.x,
        y: mappedPoint.normalizedPoint.y,
        hScroll: hScroll,
        vScroll: vScroll,
        stats: stats,
        inputSize: mappedPoint.inputSize
      )
    }
    phoneCanvasView.addSubview(pointerCaptureView)

    NSLayoutConstraint.activate([
      controlsBar.centerXAnchor.constraint(equalTo: centerXAnchor),
      controlsBar.topAnchor.constraint(equalTo: topAnchor, constant: 16),
      controlsBar.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
      controlsBar.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),

      viewportView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      viewportView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      viewportView.topAnchor.constraint(equalTo: controlsBar.bottomAnchor, constant: Self.stackSpacing),
      viewportView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),

      previewClipView.leadingAnchor.constraint(equalTo: phoneShellView.leadingAnchor, constant: 10),
      previewClipView.trailingAnchor.constraint(equalTo: phoneShellView.trailingAnchor, constant: -10),
      previewClipView.topAnchor.constraint(equalTo: phoneShellView.topAnchor, constant: 6),
      previewClipView.bottomAnchor.constraint(equalTo: phoneShellView.bottomAnchor, constant: -6),

      preview.contentView.leadingAnchor.constraint(equalTo: previewClipView.leadingAnchor),
      preview.contentView.trailingAnchor.constraint(equalTo: previewClipView.trailingAnchor),
      preview.contentView.topAnchor.constraint(equalTo: previewClipView.topAnchor),
      preview.contentView.bottomAnchor.constraint(equalTo: previewClipView.bottomAnchor),
    ])

    layoutPreviewCanvas(animated: false)
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func layout() {
    super.layout()
    layoutPreviewCanvas(animated: isAnimatingRotation)
  }

  private func makeControlsBar() -> NSView {
    let rotateLeftButton = PreviewToolbarButton(
      title: "Left",
      image: NSImage(named: NSImage.refreshTemplateName),
      action: { [weak self] in self?.rotateLeft() }
    )
    let rotateRightButton = PreviewToolbarButton(
      title: "Right",
      image: NSImage(named: NSImage.refreshTemplateName),
      action: { [weak self] in self?.rotateRight() }
    )
    let actionsStack = NSStackView(views: [rotateLeftButton, rotateRightButton])
    actionsStack.orientation = .horizontal
    actionsStack.spacing = 8
    actionsStack.alignment = .centerY

    let controlsStack = NSStackView(views: [actionsStack])
    controlsStack.orientation = .horizontal
    controlsStack.distribution = .fill
    controlsStack.alignment = .centerY
    controlsStack.spacing = 0
    controlsStack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
    let dragSurface = DetachedPreviewDragSurfaceView(frame: .zero)
    dragSurface.translatesAutoresizingMaskIntoConstraints = false
    dragSurface.wantsLayer = true
    dragSurface.layer = CALayer()
    dragSurface.layer?.backgroundColor = PreviewChromePalette.bg1.cgColor
    dragSurface.layer?.cornerRadius = 12
    dragSurface.layer?.borderWidth = 1
    dragSurface.layer?.borderColor = PreviewChromePalette.line1.cgColor
    controlsStack.translatesAutoresizingMaskIntoConstraints = false
    dragSurface.addSubview(controlsStack)
    NSLayoutConstraint.activate([
      controlsStack.leadingAnchor.constraint(equalTo: dragSurface.leadingAnchor),
      controlsStack.trailingAnchor.constraint(lessThanOrEqualTo: dragSurface.trailingAnchor),
      controlsStack.topAnchor.constraint(equalTo: dragSurface.topAnchor),
      controlsStack.bottomAnchor.constraint(equalTo: dragSurface.bottomAnchor),
    ])
    return dragSurface
  }

  @objc private func rotateLeft() {
    rotatePreview(by: -0.25)
  }

  @objc private func rotateRight() {
    rotatePreview(by: 0.25)
  }

  private func rotatePreview(by delta: Double) {
    let previousRotationTurns = rotationTurns
    minimumScaleDuringRotation = currentPhoneScale()
    rotationTurns += delta
    rotationAnimationGeneration += 1
    let generation = rotationAnimationGeneration
    isAnimatingRotation = true
    layoutPreviewCanvas(animated: true, fromRotationTurns: previousRotationTurns)
    CATransaction.flush()
    resizeWindowForCurrentRotation(animated: true)
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.rotationAnimationDuration) { [weak self] in
      guard let self, self.rotationAnimationGeneration == generation else {
        return
      }
      self.isAnimatingRotation = false
      self.minimumScaleDuringRotation = nil
      self.layoutPreviewCanvas(animated: false)
    }
  }

  private func currentPhoneScale() -> CGFloat {
    let widthScale = phoneShellView.bounds.width / Self.phoneBaseSize.width
    let heightScale = phoneShellView.bounds.height / Self.phoneBaseSize.height
    let scale = min(widthScale, heightScale)
    return scale.isFinite && scale > 0 ? scale : 1
  }

  private func layoutPreviewCanvas(animated: Bool, fromRotationTurns: Double? = nil) {
    let baseSize = Self.phoneBaseSize
    let orientedSize = Self.orientedPhoneSize(rotationTurns: rotationTurns)
    let viewportSize = viewportView.bounds.size
    let availableWidth = max(viewportSize.width - Self.viewportPadding, 1)
    let availableHeight = max(viewportSize.height - Self.viewportPadding, 1)
    var scale = max(
      min(
        availableWidth / orientedSize.width,
        availableHeight / orientedSize.height
      ),
      0.1
    )
    if let minimumScaleDuringRotation {
      scale = max(scale, minimumScaleDuringRotation)
    }
    let fitSize = CGSize(
      width: orientedSize.width * scale,
      height: orientedSize.height * scale
    )
    let shellSize = CGSize(
      width: baseSize.width * scale,
      height: baseSize.height * scale
    )
    let fitFrame = CGRect(
      x: (viewportSize.width - fitSize.width) / 2,
      y: (viewportSize.height - fitSize.height) / 2,
      width: fitSize.width,
      height: fitSize.height
    )
    let canvasFrame = CGRect(origin: .zero, size: fitFrame.size)
    let shellFrame = CGRect(
      x: (canvasFrame.width - shellSize.width) / 2,
      y: (canvasFrame.height - shellSize.height) / 2,
      width: shellSize.width,
      height: shellSize.height
    )
    let rotationAngle = CGFloat(-rotationTurns) * .pi * 2

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    phoneFitView.frame = fitFrame
    phoneCanvasView.frame = canvasFrame
    pointerCaptureView.frame = CGRect(origin: .zero, size: canvasFrame.size)
    phoneShellView.frame = shellFrame
    phoneShellView.layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
    phoneShellView.layer?.bounds = CGRect(origin: .zero, size: shellFrame.size)
    phoneShellView.layer?.position = CGPoint(x: shellFrame.midX, y: shellFrame.midY)
    phoneCanvasView.layoutSubtreeIfNeeded()
    CATransaction.commit()

    let transform = CATransform3DMakeRotation(rotationAngle, 0, 0, 1)
    if animated, let fromRotationTurns {
      let startAngle = CGFloat(-fromRotationTurns) * .pi * 2
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      phoneShellView.layer?.transform = transform
      CATransaction.commit()

      let animation = CABasicAnimation(keyPath: "transform.rotation.z")
      animation.fromValue = startAngle
      animation.toValue = rotationAngle
      animation.duration = Self.rotationAnimationDuration
      animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      phoneShellView.layer?.add(animation, forKey: "detachedPreviewRotation")
    } else {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      phoneShellView.layer?.transform = transform
      CATransaction.commit()
    }
  }

  private func normalizedPreviewPoint(
    fromCanvasPoint point: CGPoint,
    stats: [String: Any],
    debugPhase: String? = nil
  ) -> NativeMirrorMappedPoint? {
    phoneShellView.layoutSubtreeIfNeeded()
    guard let shellLayer = phoneShellView.layer else {
      return nil
    }
    let shellBounds = phoneShellView.bounds
    let previewFrame = previewClipView.frame
    guard shellBounds.width > 0,
          shellBounds.height > 0,
          previewFrame.width > 0,
          previewFrame.height > 0
    else {
      return nil
    }

    let angle = CGFloat(-rotationTurns) * .pi * 2
    let dx = point.x - shellLayer.position.x
    let dy = point.y - shellLayer.position.y
    let cosAngle = cos(angle)
    let sinAngle = sin(angle)
    let localX = shellBounds.midX + dx * cosAngle + dy * sinAngle
    let localY = shellBounds.midY - dx * sinAngle + dy * cosAngle
    guard previewFrame.contains(CGPoint(x: localX, y: localY)) else {
      return nil
    }

    let pointInShell = CGPoint(x: localX, y: localY)

    if let geometry = preview.renderGeometryInContentView() {
      let renderedRect = geometry.renderedRectInViewBounds
      let renderedRectInShell = CGRect(
        x: previewFrame.minX + renderedRect.minX,
        y: previewFrame.minY + renderedRect.minY,
        width: renderedRect.width,
        height: renderedRect.height
      )

      let translatedGeometry = NativeMirrorRenderGeometry(
        renderedRectInViewBounds: renderedRectInShell,
        inputSize: geometry.inputSize
      )

      return normalizedPointInRenderedVideoGeometry(
        from: pointInShell,
        geometry: translatedGeometry,
        debugPhase: debugPhase,
        stats: stats
      )
    }

    return normalizedVideoPoint(
      from: pointInShell,
      in: previewFrame,
      stats: stats,
      debugPhase: debugPhase
    ).map { NativeMirrorMappedPoint(normalizedPoint: $0, inputSize: nil) }
  }

  private func resizeWindowForCurrentRotation(animated: Bool) {
    guard let window else {
      return
    }
    let contentSize = Self.preferredContentSize(rotationTurns: rotationTurns)
    let contentRect = NSRect(origin: .zero, size: contentSize)
    let frameSize = window.frameRect(forContentRect: contentRect).size
    let currentFrame = window.frame
    let nextFrame = NSRect(
      x: currentFrame.midX - frameSize.width / 2,
      y: currentFrame.midY - frameSize.height / 2,
      width: frameSize.width,
      height: frameSize.height
    )
    window.setFrame(nextFrame, display: true, animate: animated)
  }
}

final class DetachedPreviewDragSurfaceView: NSView {
  override var mouseDownCanMoveWindow: Bool {
    true
  }
}

final class NativeMirrorPointerCaptureView: NSView {
  var onPointer: ((String, CGFloat, CGFloat) -> Void)?
  var onPointerPoint: ((String, CGPoint) -> Void)?
  var onScrollPoint: ((CGPoint, CGFloat, CGFloat) -> Void)?

  override var acceptsFirstResponder: Bool {
    true
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    true
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    bounds.contains(point) ? self : nil
  }

  override func mouseDown(with event: NSEvent) {
    window?.makeFirstResponder(self)
    sendPointer("down", event: event)
  }

  override func mouseDragged(with event: NSEvent) {
    sendPointer("move", event: event)
  }

  override func mouseUp(with event: NSEvent) {
    sendPointer("up", event: event)
  }

  override func rightMouseDown(with event: NSEvent) {}
  override func rightMouseDragged(with event: NSEvent) {}
  override func rightMouseUp(with event: NSEvent) {}

  override func scrollWheel(with event: NSEvent) {
    guard bounds.width > 0, bounds.height > 0 else {
      return
    }
    let point = convert(event.locationInWindow, from: nil)
    let hScroll = Self.scrollAxisValue(
      event.scrollingDeltaX,
      precise: event.hasPreciseScrollingDeltas
    )
    let vScroll = Self.scrollAxisValue(
      event.scrollingDeltaY,
      precise: event.hasPreciseScrollingDeltas
    )
    guard hScroll != 0 || vScroll != 0 else {
      return
    }
    onScrollPoint?(point, hScroll, vScroll)
  }

  private func sendPointer(_ phase: String, event: NSEvent) {
    guard bounds.width > 0, bounds.height > 0 else {
      return
    }
    let point = convert(event.locationInWindow, from: nil)
    if let onPointerPoint {
      onPointerPoint(phase, point)
      return
    }
    let x = max(0, min(1, point.x / bounds.width))
    let rawY = point.y / bounds.height
    let y = max(0, min(1, isFlipped ? rawY : 1 - rawY))
    onPointer?(phase, x, y)
  }

  private static func scrollAxisValue(_ delta: CGFloat, precise: Bool) -> CGFloat {
    guard delta.isFinite, delta != 0 else {
      return 0
    }
    let divisor: CGFloat = precise ? 60 : 1
    let magnitude = min(16, max(0.25, abs(delta) / divisor))
    return delta < 0 ? -magnitude : magnitude
  }
}

final class PreviewToolbarButton: NSView {
  private let action: () -> Void
  private let iconView: NSImageView
  private let titleLabel: NSTextField
  private var trackingAreaRef: NSTrackingArea?
  private var hovered = false {
    didSet { updateAppearance() }
  }
  private var pressed = false {
    didSet { updateAppearance() }
  }

  init(title: String, image: NSImage?, action: @escaping () -> Void) {
    self.action = action
    self.iconView = NSImageView(image: image ?? NSImage())
    self.titleLabel = NSTextField(labelWithString: title)
    super.init(frame: .zero)

    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    layer = CALayer()
    layer?.cornerRadius = 6

    iconView.translatesAutoresizingMaskIntoConstraints = false
    iconView.imageScaling = .scaleProportionallyDown
    iconView.contentTintColor = PreviewChromePalette.ink2.withAlphaComponent(0.85)

    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
    titleLabel.textColor = PreviewChromePalette.ink2
    titleLabel.alignment = .center

    let stack = NSStackView(views: [iconView, titleLabel])
    stack.orientation = .horizontal
    stack.alignment = .centerY
    stack.spacing = 6
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)

    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: 28),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
      iconView.widthAnchor.constraint(equalToConstant: 13),
      iconView.heightAnchor.constraint(equalToConstant: 13),
    ])

    updateAppearance()
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingAreaRef {
      removeTrackingArea(trackingAreaRef)
    }
    let trackingArea = NSTrackingArea(
      rect: bounds,
      options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(trackingArea)
    trackingAreaRef = trackingArea
  }

  override func mouseEntered(with event: NSEvent) {
    hovered = true
  }

  override func mouseExited(with event: NSEvent) {
    hovered = false
    pressed = false
  }

  override func mouseDown(with event: NSEvent) {
    pressed = true
  }

  override func mouseUp(with event: NSEvent) {
    let location = convert(event.locationInWindow, from: nil)
    let shouldTrigger = bounds.contains(location)
    pressed = false
    if shouldTrigger {
      action()
    }
  }

  private func updateAppearance() {
    let isHighlighted = hovered || pressed
    layer?.backgroundColor = (isHighlighted ? PreviewChromePalette.bg3 : .clear).cgColor
    titleLabel.textColor = isHighlighted ? PreviewChromePalette.ink1 : PreviewChromePalette.ink2
    iconView.contentTintColor = (isHighlighted ? PreviewChromePalette.ink1 : PreviewChromePalette.ink2)
      .withAlphaComponent(0.85)
  }
}

final class NativeMirrorDisplayView: NSView {
  let displayLayer = AVSampleBufferDisplayLayer()

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer = CALayer()
    layer?.backgroundColor = NSColor.black.cgColor
    displayLayer.videoGravity = .resizeAspect
    displayLayer.backgroundColor = NSColor.black.cgColor
    displayLayer.preventsDisplaySleepDuringVideoPlayback = false
    layer?.addSublayer(displayLayer)
  }

  required init?(coder: NSCoder) {
    nil
  }

  override func layout() {
    super.layout()
    displayLayer.frame = bounds
  }
}

final class NativeMirrorMetalView: MTKView, MTKViewDelegate {
  private let ciContext: CIContext
  private let commandQueue: MTLCommandQueue
  private let frameLock = NSLock()
  private let renderGeometryLock = NSLock()
  private let colorSpace = CGColorSpaceCreateDeviceRGB()
  private var latestFrame: (pixelBuffer: CVPixelBuffer, visibleRect: CGRect)?
  private var latestRenderGeometry = NativeMirrorRenderGeometry.zero

  static func make(frame: CGRect) -> NativeMirrorMetalView? {
    guard
      let device = MTLCreateSystemDefaultDevice(),
      let commandQueue = device.makeCommandQueue()
    else {
      return nil
    }
    return NativeMirrorMetalView(
      frame: frame,
      device: device,
      commandQueue: commandQueue
    )
  }

  private init(frame: CGRect, device: MTLDevice, commandQueue: MTLCommandQueue) {
    self.ciContext = CIContext(mtlDevice: device)
    self.commandQueue = commandQueue
    super.init(frame: frame, device: device)
    framebufferOnly = false
    autoResizeDrawable = true
    isPaused = false
    enableSetNeedsDisplay = false
    preferredFramesPerSecond = 120
    colorPixelFormat = .bgra8Unorm
    clearColor = MTLClearColorMake(0, 0, 0, 1)
    delegate = self
  }

  required init(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func enqueue(pixelBuffer: CVPixelBuffer, visibleRect: CGRect) {
    frameLock.lock()
    latestFrame = (pixelBuffer: pixelBuffer, visibleRect: visibleRect)
    frameLock.unlock()
  }

  func renderedVideoRectInViewBounds() -> CGRect {
    renderGeometryLock.lock()
    let rect = latestRenderGeometry.renderedRectInViewBounds
    renderGeometryLock.unlock()
    return rect
  }

  fileprivate func renderGeometryInViewBounds() -> NativeMirrorRenderGeometry {
    renderGeometryLock.lock()
    let geometry = latestRenderGeometry
    renderGeometryLock.unlock()
    return geometry
  }

  func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

  func draw(in view: MTKView) {
    guard
      let drawable = currentDrawable,
      let commandBuffer = commandQueue.makeCommandBuffer()
    else {
      return
    }

    let frame: (pixelBuffer: CVPixelBuffer, visibleRect: CGRect)? = {
      frameLock.lock()
      defer { frameLock.unlock() }
      return latestFrame
    }()

    if let frame {
      let pixelBuffer = frame.pixelBuffer
      let image = CIImage(cvPixelBuffer: pixelBuffer)
      var imageRect = frame.visibleRect.intersection(image.extent)
      if imageRect.width <= 0 || imageRect.height <= 0 {
        imageRect = image.extent
      }
      let targetRect = CGRect(origin: .zero, size: drawableSize)
      let scale = min(
        targetRect.width / imageRect.width,
        targetRect.height / imageRect.height
      )
      let width = imageRect.width * scale
      let height = imageRect.height * scale
      let drawRect = CGRect(
        x: (targetRect.width - width) / 2,
        y: (targetRect.height - height) / 2,
        width: width,
        height: height
      )

      let viewWidth = max(bounds.width, 1)
      let viewHeight = max(bounds.height, 1)
      let drawableWidth = max(drawableSize.width, 1)
      let drawableHeight = max(drawableSize.height, 1)

      let renderedRectInViewBounds = CGRect(
        x: drawRect.minX * viewWidth / drawableWidth,
        y: drawRect.minY * viewHeight / drawableHeight,
        width: drawRect.width * viewWidth / drawableWidth,
        height: drawRect.height * viewHeight / drawableHeight
      )

      let renderGeometry = NativeMirrorRenderGeometry(
        renderedRectInViewBounds: renderedRectInViewBounds,
        inputSize: NativeMirrorPreviewInputSize(
          width: roundedPositiveInt(imageRect.width),
          height: roundedPositiveInt(imageRect.height)
        )
      )

      renderGeometryLock.lock()
      latestRenderGeometry = renderGeometry
      renderGeometryLock.unlock()

      let visibleImage = image
        .cropped(to: imageRect)
        .transformed(
          by: CGAffineTransform(
            translationX: -imageRect.minX,
            y: -imageRect.minY
          )
        )
      let transformedImage = visibleImage
        .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        .transformed(
          by: CGAffineTransform(
            translationX: drawRect.minX,
            y: drawRect.minY
          )
        )

      ciContext.render(
        transformedImage,
        to: drawable.texture,
        commandBuffer: commandBuffer,
        bounds: targetRect,
        colorSpace: colorSpace
      )
    }

    commandBuffer.present(drawable)
    commandBuffer.commit()
  }
}

final class NativeMirrorDisplayRenderer: NativeMirrorPreviewBackend {
  private let host: String
  private let port: UInt32
  private let backendName: String
  private let onStreamConnected: (() -> Void)?
  private weak var displayLayer: AVSampleBufferDisplayLayer?
  private let readQueue = DispatchQueue(label: "phone_mirror.native_mirror.platform.read")
  private let renderQueue = DispatchQueue(label: "phone_mirror.native_mirror.platform.render")
  private let statsLock = NSLock()
  private let stateLock = NSLock()

  private var running = false
  private var inputStream: InputStream?
  private var sps: [UInt8]?
  private var pps: [UInt8]?
  private var formatDescription: CMVideoFormatDescription?
  private var queuedSamples: [QueuedDisplaySample] = []
  private let maxQueuedSamples = 2
  private var lastPresentationTimestampUs: Int64 = 0
  private var receivedPackets = 0
  private var decodedFrames = 0
  private var presentedFrames = 0
  private var droppedPackets = 0
  private var receivedBytes = 0
  private var streamWidth = 0
  private var streamHeight = 0
  private var displayWidth = 0
  private var displayHeight = 0
  private var lastStatsAt = Date()
  private var lastReceivedPackets = 0
  private var lastPresentedFrames = 0
  private var lastReceivedBytes = 0
  private var currentPacketFps = 0.0
  private var currentDisplayFps = 0.0
  private var currentThroughputMbps = 0.0
  private var lastError: String?
  private var didNotifyStreamConnected = false

  init(
    host: String,
    port: UInt32,
    backendName: String,
    onStreamConnected: (() -> Void)? = nil,
    displayLayer: AVSampleBufferDisplayLayer
  ) {
    self.host = host
    self.port = port
    self.backendName = backendName
    self.onStreamConnected = onStreamConnected
    self.displayLayer = displayLayer
  }

  deinit {
    stop()
  }

  func start() {
    running = true
    readQueue.async { [weak self] in
      self?.readLoop()
    }
  }

  func stop() {
    running = false
    inputStream?.close()
    inputStream = nil
    stateLock.lock()
    queuedSamples.removeAll(keepingCapacity: false)
    stateLock.unlock()
    renderQueue.async { [weak self] in
      self?.displayLayer?.stopRequestingMediaData()
    }
    DispatchQueue.main.async { [weak self] in
      self?.displayLayer?.stopRequestingMediaData()
      self?.displayLayer?.flushAndRemoveImage()
    }
  }

  func statsSnapshot() -> [String: Any] {
    stateLock.lock()
    let pendingSamples = queuedSamples.count
    stateLock.unlock()

    statsLock.lock()
    let snapshot: [String: Any] = [
      "backend": "appkit \(backendName)",
      "packetFps": currentPacketFps,
      "displayFps": currentDisplayFps,
      "throughputMbps": currentThroughputMbps,
      "receivedPackets": receivedPackets,
      "decodedFrames": decodedFrames,
      "presentedFrames": presentedFrames,
      "droppedPackets": droppedPackets,
      "pendingDecodeFrames": pendingSamples,
      "width": streamWidth,
      "height": streamHeight,
      "displayWidth": displayWidth > 0 ? displayWidth : streamWidth,
      "displayHeight": displayHeight > 0 ? displayHeight : streamHeight,
      "lastError": lastError ?? "",
    ]
    statsLock.unlock()
    return snapshot
  }

  private func readLoop() {
    configureDisplayLayer()
    do {
      let input = try openRetriedInputStream(
        host: host,
        port: port,
        timeout: 5
      )
      inputStream = input
      notifyStreamConnected()
      defer {
        input.close()
        inputStream = nil
      }
      try readCodecMetadata(from: input)

      while running {
        let header = try readExact(12, from: input)
        let ptsAndFlags = readUInt64BE(header, offset: 0)
        let packetSize = Int(readUInt32BE(header, offset: 8))
        if packetSize <= 0 || packetSize > 8 * 1024 * 1024 {
          throw NativeMirrorError.invalidPacketSize(packetSize)
        }

        let isConfig = (ptsAndFlags & (1 << 63)) != 0
        let isKeyFrame = (ptsAndFlags & (1 << 62)) != 0
        let presentationTimestampUs = Int64(ptsAndFlags & 0x3fffffffffffffff)
        let packet = try readExact(packetSize, from: input)
        recordPacket(bytes: packetSize)
        processVideoPacket(
          packet,
          presentationTimestampUs: presentationTimestampUs,
          isConfig: isConfig,
          isKeyFrame: isKeyFrame
        )
      }
    } catch {
      setLastError(error.localizedDescription)
    }
  }

  private func notifyStreamConnected() {
    guard !didNotifyStreamConnected else {
      return
    }
    didNotifyStreamConnected = true
    onStreamConnected?()
  }

  private func readCodecMetadata(from input: InputStream) throws {
    let metadata = try readExact(12, from: input)
    let codecId = readUInt32BE(metadata, offset: 0)
    let width = Int(readUInt32BE(metadata, offset: 4))
    let height = Int(readUInt32BE(metadata, offset: 8))
    guard codecId == 0x68323634 else {
      throw NativeMirrorError.unsupportedCodec(codecId)
    }
    statsLock.lock()
    streamWidth = width
    streamHeight = height
    displayWidth = width
    displayHeight = height
    statsLock.unlock()
  }

  private func readExact(_ byteCount: Int, from input: InputStream) throws -> [UInt8] {
    var result = [UInt8](repeating: 0, count: byteCount)
    var offset = 0
    while running && offset < byteCount {
      let readCount = result.withUnsafeMutableBytes { rawBuffer -> Int in
        guard let base = rawBuffer.baseAddress else {
          return -1
        }
        return input.read(
          base.advanced(by: offset).assumingMemoryBound(to: UInt8.self),
          maxLength: byteCount - offset
        )
      }
      if readCount > 0 {
        offset += readCount
      } else if readCount == 0 {
        throw NativeMirrorError.endOfStream
      } else {
        throw input.streamError ?? NativeMirrorError.readFailed
      }
    }
    return result
  }

  private func processVideoPacket(
    _ packet: [UInt8],
    presentationTimestampUs: Int64,
    isConfig: Bool,
    isKeyFrame: Bool
  ) {
    let parsedPacket = parseH264Packet(packet)
    updateParameterSets(sps: parsedPacket.sps, pps: parsedPacket.pps)

    if isConfig {
      return
    }

    let timestampUs = sanitizePresentationTimestampUs(presentationTimestampUs)
    guard let sample = parsedPacket.videoSample else {
      return
    }
    enqueueAvccSample(
      sample,
      presentationTimestampUs: timestampUs,
      isKeyFrame: isKeyFrame || parsedPacket.containsIdr
    )
  }

  private func sanitizePresentationTimestampUs(_ ptsUs: Int64) -> Int64 {
    stateLock.lock()
    defer { stateLock.unlock() }
    if ptsUs <= lastPresentationTimestampUs {
      lastPresentationTimestampUs += 16_667
    } else {
      lastPresentationTimestampUs = ptsUs
    }
    return lastPresentationTimestampUs
  }

  private func enqueueAvccSample(
    _ sample: [UInt8],
    presentationTimestampUs: Int64,
    isKeyFrame: Bool
  ) {
    guard let formatDescription else {
      return
    }

    var blockBuffer: CMBlockBuffer?
    let blockStatus = CMBlockBufferCreateWithMemoryBlock(
      allocator: kCFAllocatorDefault,
      memoryBlock: nil,
      blockLength: sample.count,
      blockAllocator: kCFAllocatorDefault,
      customBlockSource: nil,
      offsetToData: 0,
      dataLength: sample.count,
      flags: 0,
      blockBufferOut: &blockBuffer
    )
    guard blockStatus == kCMBlockBufferNoErr, let blockBuffer else {
      setLastError("Unable to create video block buffer.")
      return
    }

    sample.withUnsafeBytes { rawBuffer in
      guard let baseAddress = rawBuffer.baseAddress else {
        return
      }
      CMBlockBufferReplaceDataBytes(
        with: baseAddress,
        blockBuffer: blockBuffer,
        offsetIntoDestination: 0,
        dataLength: sample.count
      )
    }

    var timing = CMSampleTimingInfo(
      duration: CMTime.invalid,
      presentationTimeStamp: CMTime(value: presentationTimestampUs, timescale: 1_000_000),
      decodeTimeStamp: CMTime.invalid
    )
    var sampleBuffer: CMSampleBuffer?
    var sampleSize = sample.count
    let sampleStatus = CMSampleBufferCreateReady(
      allocator: kCFAllocatorDefault,
      dataBuffer: blockBuffer,
      formatDescription: formatDescription,
      sampleCount: 1,
      sampleTimingEntryCount: 1,
      sampleTimingArray: &timing,
      sampleSizeEntryCount: 1,
      sampleSizeArray: &sampleSize,
      sampleBufferOut: &sampleBuffer
    )
    guard sampleStatus == noErr, let sampleBuffer else {
      setLastError("Unable to create video sample buffer.")
      return
    }

    if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true),
       CFArrayGetCount(attachments) > 0,
       let rawDictionary = CFArrayGetValueAtIndex(attachments, 0) {
      let dictionary = unsafeBitCast(rawDictionary, to: CFMutableDictionary.self)
      CFDictionarySetValue(
        dictionary,
        Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
        Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
      )
    }

    enqueueSample(sampleBuffer, isKeyFrame: isKeyFrame)
  }

  private func configureDisplayLayer() {
    DispatchQueue.main.async { [weak self] in
      guard let self, let displayLayer = self.displayLayer else {
        return
      }
      displayLayer.videoGravity = .resizeAspect
      displayLayer.preventsDisplaySleepDuringVideoPlayback = false
      displayLayer.flushAndRemoveImage()
      displayLayer.requestMediaDataWhenReady(on: self.renderQueue) { [weak self] in
        self?.drainQueuedSamples()
      }
    }
  }

  private func enqueueSample(_ sampleBuffer: CMSampleBuffer, isKeyFrame: Bool) {
    stateLock.lock()
    if queuedSamples.count >= maxQueuedSamples {
      if isKeyFrame {
        let dropped = queuedSamples.count
        queuedSamples.removeAll(keepingCapacity: true)
        if dropped > 0 {
          recordDrop(count: dropped)
        }
      } else {
        queuedSamples.removeFirst()
        recordDrop()
      }
    }
    queuedSamples.append(QueuedDisplaySample(sampleBuffer: sampleBuffer, isKeyFrame: isKeyFrame))
    stateLock.unlock()
    drainQueuedSamples()
  }

  private func drainQueuedSamples() {
    guard running, let displayLayer = displayLayer else {
      return
    }

    while running && displayLayer.isReadyForMoreMediaData {
      let nextSample: QueuedDisplaySample? = {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard !queuedSamples.isEmpty else {
          return nil
        }
        return queuedSamples.removeFirst()
      }()

      guard let nextSample else {
        return
      }

      if nextSample.isKeyFrame && displayLayer.status == .failed {
        displayLayer.flushAndRemoveImage()
      }

      displayLayer.enqueue(nextSample.sampleBuffer)
      recordPresentedFrame()

      if displayLayer.status == .failed {
        setLastError(displayLayer.error?.localizedDescription ?? "Display layer failed.")
        displayLayer.flushAndRemoveImage()
      }
    }
  }

  private func updateParameterSets(sps newSps: [UInt8]?, pps newPps: [UInt8]?) {
    var changed = false
    if let newSps, sps != newSps {
      sps = newSps
      changed = true
    }
    if let newPps, pps != newPps {
      pps = newPps
      changed = true
    }
    if changed {
      createFormatDescriptionIfPossible()
    }
  }

  private func createFormatDescriptionIfPossible() {
    guard let sps, let pps else {
      return
    }

    sps.withUnsafeBytes { spsRaw in
      pps.withUnsafeBytes { ppsRaw in
        guard
          let spsBase = spsRaw.bindMemory(to: UInt8.self).baseAddress,
          let ppsBase = ppsRaw.bindMemory(to: UInt8.self).baseAddress
        else {
          return
        }

        let parameterSetPointers: [UnsafePointer<UInt8>] = [spsBase, ppsBase]
        let parameterSetSizes = [sps.count, pps.count]
        parameterSetPointers.withUnsafeBufferPointer { pointerBuffer in
          parameterSetSizes.withUnsafeBufferPointer { sizeBuffer in
            var description: CMVideoFormatDescription?
            let status = CMVideoFormatDescriptionCreateFromH264ParameterSets(
              allocator: kCFAllocatorDefault,
              parameterSetCount: 2,
              parameterSetPointers: pointerBuffer.baseAddress!,
              parameterSetSizes: sizeBuffer.baseAddress!,
              nalUnitHeaderLength: 4,
              formatDescriptionOut: &description
            )

            if status == noErr, let description {
              formatDescription = description
              stateLock.lock()
              let dropped = queuedSamples.count
              queuedSamples.removeAll(keepingCapacity: true)
              stateLock.unlock()
              if dropped > 0 {
                recordDrop(count: dropped)
              }
              DispatchQueue.main.async { [weak self] in
                self?.displayLayer?.flushAndRemoveImage()
              }
            }
          }
        }
      }
    }
  }

  private func readUInt32BE(_ bytes: [UInt8], offset: Int) -> UInt32 {
    (UInt32(bytes[offset]) << 24)
      | (UInt32(bytes[offset + 1]) << 16)
      | (UInt32(bytes[offset + 2]) << 8)
      | UInt32(bytes[offset + 3])
  }

  private func readUInt64BE(_ bytes: [UInt8], offset: Int) -> UInt64 {
    var value: UInt64 = 0
    for index in offset..<(offset + 8) {
      value = (value << 8) | UInt64(bytes[index])
    }
    return value
  }

  private func recordPacket(bytes: Int) {
    statsLock.lock()
    receivedPackets += 1
    receivedBytes += bytes
    updateRollingStatsLocked()
    statsLock.unlock()
  }

  private func recordPresentedFrame() {
    statsLock.lock()
    decodedFrames += 1
    presentedFrames += 1
    updateRollingStatsLocked()
    statsLock.unlock()
  }

  private func recordDrop(count: Int = 1) {
    statsLock.lock()
    droppedPackets += count
    updateRollingStatsLocked()
    statsLock.unlock()
  }

  private func updateRollingStatsLocked() {
    let now = Date()
    let elapsed = now.timeIntervalSince(lastStatsAt)
    guard elapsed >= 1.0 else {
      return
    }

    currentPacketFps = Double(receivedPackets - lastReceivedPackets) / elapsed
    currentDisplayFps = Double(presentedFrames - lastPresentedFrames) / elapsed
    currentThroughputMbps =
      Double(receivedBytes - lastReceivedBytes) * 8.0 / elapsed / 1_000_000.0
    lastReceivedPackets = receivedPackets
    lastPresentedFrames = presentedFrames
    lastReceivedBytes = receivedBytes
    lastStatsAt = now
  }

  private func setLastError(_ message: String) {
    statsLock.lock()
    lastError = message
    statsLock.unlock()
  }
}

private struct QueuedDisplaySample {
  let sampleBuffer: CMSampleBuffer
  let isKeyFrame: Bool
}

private struct ParsedH264Packet {
  let videoSample: [UInt8]?
  let containsIdr: Bool
  let sps: [UInt8]?
  let pps: [UInt8]?
}

private func parseH264Packet(_ packet: [UInt8]) -> ParsedH264Packet {
  if let parsed = parseAnnexBH264Packet(packet) {
    return parsed
  }
  if let parsed = parseAvccH264Packet(packet) {
    return parsed
  }
  return ParsedH264Packet(videoSample: packet.isEmpty ? nil : packet, containsIdr: false, sps: nil, pps: nil)
}

private func parseAnnexBH264Packet(_ packet: [UInt8]) -> ParsedH264Packet? {
  guard let firstStartCode = findStartCode(in: packet, from: 0) else {
    return nil
  }

  var sample = [UInt8]()
  sample.reserveCapacity(packet.count)
  var containsIdr = false
  var sps: [UInt8]?
  var pps: [UInt8]?
  var hasVideoNal = false

  var currentStartCode: (index: Int, length: Int)? = firstStartCode
  while let startCode = currentStartCode {
    let nalStart = startCode.index + startCode.length
    let nextStartCode = findStartCode(in: packet, from: nalStart)
    let nalEnd = nextStartCode?.index ?? packet.count
    guard nalEnd > nalStart else {
      currentStartCode = nextStartCode
      continue
    }

    let type = packet[nalStart] & 0x1F
    switch type {
    case 7:
      sps = Array(packet[nalStart..<nalEnd])
    case 8:
      pps = Array(packet[nalStart..<nalEnd])
    case 5:
      containsIdr = true
      hasVideoNal = true
      appendAvccNal(packet, start: nalStart, end: nalEnd, to: &sample)
    case 1:
      hasVideoNal = true
      appendAvccNal(packet, start: nalStart, end: nalEnd, to: &sample)
    default:
      break
    }

    currentStartCode = nextStartCode
  }

  return ParsedH264Packet(
    videoSample: hasVideoNal ? sample : nil,
    containsIdr: containsIdr,
    sps: sps,
    pps: pps
  )
}

private func parseAvccH264Packet(_ packet: [UInt8]) -> ParsedH264Packet? {
  var offset = 0
  var sample = [UInt8]()
  sample.reserveCapacity(packet.count)
  var containsIdr = false
  var sps: [UInt8]?
  var pps: [UInt8]?
  var hasVideoNal = false
  var canReusePacket = true

  while offset + 4 <= packet.count {
    let length = Int(readUInt32BE(packet, offset: offset))
    offset += 4
    guard length > 0 && offset + length <= packet.count else {
      return nil
    }
    let nal = Array(packet[offset..<(offset + length)])
    offset += length
    guard let first = nal.first else {
      continue
    }
    let type = first & 0x1F
    switch type {
    case 7:
      canReusePacket = false
      sps = nal
    case 8:
      canReusePacket = false
      pps = nal
    case 5:
      containsIdr = true
      hasVideoNal = true
      if !canReusePacket {
        appendAvccNal(nal, to: &sample)
      }
    case 1:
      hasVideoNal = true
      if !canReusePacket {
        appendAvccNal(nal, to: &sample)
      }
    default:
      canReusePacket = false
      break
    }
  }

  guard offset == packet.count else {
    return nil
  }

  return ParsedH264Packet(
    videoSample: hasVideoNal ? (canReusePacket ? packet : sample) : nil,
    containsIdr: containsIdr,
    sps: sps,
    pps: pps
  )
}

private func appendAvccNal(_ nal: [UInt8], to sample: inout [UInt8]) {
  var length = UInt32(nal.count).bigEndian
  withUnsafeBytes(of: &length) { sample.append(contentsOf: $0) }
  sample.append(contentsOf: nal)
}

private func appendAvccNal(
  _ packet: [UInt8],
  start: Int,
  end: Int,
  to sample: inout [UInt8]
) {
  let length = end - start
  var bigEndianLength = UInt32(length).bigEndian
  withUnsafeBytes(of: &bigEndianLength) { sample.append(contentsOf: $0) }
  sample.append(contentsOf: packet[start..<end])
}

private func findStartCode(in data: [UInt8], from offset: Int) -> (index: Int, length: Int)? {
  guard data.count >= 4 else {
    return nil
  }
  var i = max(0, offset)
  while i <= data.count - 3 {
    if data[i] == 0 && data[i + 1] == 0 {
      if data[i + 2] == 1 {
        return (i, 3)
      }
      if i <= data.count - 4 && data[i + 2] == 0 && data[i + 3] == 1 {
        return (i, 4)
      }
    }
    i += 1
  }
  return nil
}

private func readUInt32BE(_ bytes: [UInt8], offset: Int) -> UInt32 {
  (UInt32(bytes[offset]) << 24)
    | (UInt32(bytes[offset + 1]) << 16)
    | (UInt32(bytes[offset + 2]) << 8)
    | UInt32(bytes[offset + 3])
}

private func readUInt64BE(_ bytes: [UInt8], offset: Int) -> UInt64 {
  var value: UInt64 = 0
  for index in offset..<(offset + 8) {
    value = (value << 8) | UInt64(bytes[index])
  }
  return value
}

final class NativeMirrorTexture: NSObject, FlutterTexture, NativeMirrorPreviewBackend {
  private weak var registry: FlutterTextureRegistry?
  private let host: String
  private let port: UInt32
  private let backendName: String
  private let rawStream: Bool
  private let expectDummyByte: Bool
  private let preferredDisplayWidth: Int
  private let preferredDisplayHeight: Int
  private let onStreamConnected: (() -> Void)?
  private let onFrame: ((CVPixelBuffer, CGRect) -> Void)?
  private let readQueue = DispatchQueue(label: "phone_mirror.native_mirror.read")
  private let frameLock = NSLock()
  private let decodeStateLock = NSLock()
  private let statsLock = NSLock()

  private var running = false
  private var inputStream: InputStream?
  private var sps: [UInt8]?
  private var pps: [UInt8]?
  private var formatDescription: CMVideoFormatDescription?
  private var decompressionSession: VTDecompressionSession?
  private var latestPixelBuffer: CVPixelBuffer?
  private var pendingDecodeFrames = 0
  private let maxPendingDecodeFrames = 6
  private var receivedPackets = 0
  private var decodedFrames = 0
  private var presentedFrames = 0
  private var droppedPackets = 0
  private var receivedBytes = 0
  private var streamWidth = 0
  private var streamHeight = 0
  private var displayWidth = 0
  private var displayHeight = 0
  private var lastStatsAt = Date()
  private var lastReceivedPackets = 0
  private var lastPresentedFrames = 0
  private var lastReceivedBytes = 0
  private var currentPacketFps = 0.0
  private var currentDisplayFps = 0.0
  private var currentThroughputMbps = 0.0
  private var lastError: String?
  private var didNotifyStreamConnected = false

  var textureId: Int64 = 0

  init(
    registry: FlutterTextureRegistry?,
    host: String,
    port: UInt32,
    backendName: String = "scrcpy-native-protocol",
    rawStream: Bool = false,
    expectDummyByte: Bool = false,
    preferredDisplayWidth: Int = 0,
    preferredDisplayHeight: Int = 0,
    onStreamConnected: (() -> Void)? = nil,
    onFrame: ((CVPixelBuffer, CGRect) -> Void)? = nil
  ) {
    self.registry = registry
    self.host = host
    self.port = port
    self.backendName = backendName
    self.rawStream = rawStream
    self.expectDummyByte = expectDummyByte
    self.preferredDisplayWidth = max(0, preferredDisplayWidth)
    self.preferredDisplayHeight = max(0, preferredDisplayHeight)
    self.onStreamConnected = onStreamConnected
    self.onFrame = onFrame
    super.init()
  }

  deinit {
    stop()
  }

  func start() {
    running = true
    readQueue.async { [weak self] in
      self?.readLoop()
    }
  }

  func stop() {
    running = false
    inputStream?.close()
    inputStream = nil
    if let session = decompressionSession {
      VTDecompressionSessionInvalidate(session)
    }
    decompressionSession = nil
    resetPendingDecodeFrames()
    frameLock.lock()
    latestPixelBuffer = nil
    frameLock.unlock()
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    frameLock.lock()
    let buffer = latestPixelBuffer
    frameLock.unlock()
    guard let buffer else {
      return nil
    }
    return Unmanaged.passRetained(buffer)
  }

  func statsSnapshot() -> [String: Any] {
    decodeStateLock.lock()
    let pendingFrames = pendingDecodeFrames
    decodeStateLock.unlock()

    statsLock.lock()
    let snapshot: [String: Any] = [
      "backend": backendName,
      "packetFps": currentPacketFps,
      "displayFps": currentDisplayFps,
      "throughputMbps": currentThroughputMbps,
      "receivedPackets": receivedPackets,
      "decodedFrames": decodedFrames,
      "presentedFrames": presentedFrames,
      "droppedPackets": droppedPackets,
      "pendingDecodeFrames": pendingFrames,
      "width": streamWidth,
      "height": streamHeight,
      "displayWidth": displayWidth > 0 ? displayWidth : streamWidth,
      "displayHeight": displayHeight > 0 ? displayHeight : streamHeight,
      "lastError": lastError ?? "",
    ]
    statsLock.unlock()
    return snapshot
  }

  private func readLoop() {
    do {
      if rawStream {
        try readRawStreamWithRetry(timeout: 5)
      } else {
        let input = try openRetriedInputStream(
          host: host,
          port: port,
          timeout: 5
        )
        inputStream = input
        notifyStreamConnected()
        defer {
          input.close()
          inputStream = nil
        }
        try readCodecMetadata(from: input)
        while running {
          let header = try readExact(12, from: input)
          let ptsAndFlags = readUInt64BE(header, offset: 0)
          let packetSize = Int(readUInt32BE(header, offset: 8))
          if packetSize <= 0 || packetSize > 8 * 1024 * 1024 {
            throw NativeMirrorError.invalidPacketSize(packetSize)
          }

          let isConfig = (ptsAndFlags & (1 << 63)) != 0
          let isKeyFrame = (ptsAndFlags & (1 << 62)) != 0
          let packet = try readExact(packetSize, from: input)
          recordPacket(bytes: packetSize)
          processVideoPacket(packet, isConfig: isConfig, isKeyFrame: isKeyFrame)
        }
      }
    } catch {
      setLastError(error.localizedDescription)
    }
  }

  private func notifyStreamConnected() {
    guard !didNotifyStreamConnected else {
      return
    }
    didNotifyStreamConnected = true
    onStreamConnected?()
  }

  private func readRawStreamWithRetry(timeout: TimeInterval) throws {
    let deadline = Date().addingTimeInterval(timeout)
    var lastError: Error?

    while running && Date() < deadline {
      let remaining = deadline.timeIntervalSinceNow
      let input = try openRetriedInputStream(
        host: host,
        port: port,
        timeout: max(0.5, min(remaining, 1.5)),
        bootstrap: expectDummyByte ? { input in
          try Self.readDummyByte(from: input)
        } : nil
      )
      inputStream = input
      notifyStreamConnected()
      do {
        try readRawStream(from: input)
        input.close()
        inputStream = nil
        return
      } catch let error as NativeMirrorError
        where error == .endOfStreamBeforeFirstPacket || error == .readFailed {
        lastError = error
        input.close()
        inputStream = nil
        Thread.sleep(forTimeInterval: 0.12)
        continue
      } catch {
        input.close()
        inputStream = nil
        throw error
      }
    }

    if let lastError {
      throw lastError
    }
    throw NativeMirrorError.connectionTimedOut
  }

  private static func readDummyByte(from input: InputStream) throws {
    var byte = [UInt8](repeating: 0, count: 1)
    let readCount = input.read(&byte, maxLength: 1)
    if readCount == 1 {
      return
    }
    if readCount == 0 {
      throw NativeMirrorError.endOfStreamBeforeFirstPacket
    }
    throw input.streamError ?? NativeMirrorError.readFailed
  }

  private func readRawStream(from input: InputStream) throws {
    var streamBuffer = [UInt8]()
    streamBuffer.reserveCapacity(256 * 1024)
    var currentAccessUnit = [[UInt8]]()
    var sawFirstByte = false

    while running {
      var chunk = [UInt8](repeating: 0, count: 64 * 1024)
      let readCount = input.read(&chunk, maxLength: chunk.count)
      if readCount > 0 {
        sawFirstByte = true
        streamBuffer.append(contentsOf: chunk[0..<readCount])
        while let nalUnit = extractNextAnnexBNal(from: &streamBuffer) {
          processRawNalUnit(
            nalUnit,
            currentAccessUnit: &currentAccessUnit
          )
        }
      } else if readCount == 0 {
        drainRemainingAnnexBNals(
          from: &streamBuffer,
          currentAccessUnit: &currentAccessUnit
        )
        if !currentAccessUnit.isEmpty {
          flushRawAccessUnit(&currentAccessUnit)
        }
        throw sawFirstByte
          ? NativeMirrorError.endOfStream
          : NativeMirrorError.endOfStreamBeforeFirstPacket
      } else {
        throw input.streamError ?? NativeMirrorError.readFailed
      }
    }
  }

  private func drainRemainingAnnexBNals(
    from buffer: inout [UInt8],
    currentAccessUnit: inout [[UInt8]]
  ) {
    while let start = findStartCode(in: buffer, from: 0) {
      let nalStart = start.index + start.length
      let nextStart = findStartCode(in: buffer, from: nalStart)
      let nalEnd = nextStart?.index ?? buffer.count
      guard nalEnd > nalStart else {
        if let nextStart {
          buffer.removeFirst(nextStart.index)
          continue
        }
        break
      }
      let nalUnit = Array(buffer[nalStart..<nalEnd])
      processRawNalUnit(nalUnit, currentAccessUnit: &currentAccessUnit)
      if let nextStart {
        buffer.removeFirst(nextStart.index)
      } else {
        buffer.removeAll(keepingCapacity: false)
      }
    }
  }

  private func readCodecMetadata(from input: InputStream) throws {
    let metadata = try readExact(12, from: input)
    let codecId = readUInt32BE(metadata, offset: 0)
    let width = Int(readUInt32BE(metadata, offset: 4))
    let height = Int(readUInt32BE(metadata, offset: 8))
    guard codecId == 0x68323634 else {
      throw NativeMirrorError.unsupportedCodec(codecId)
    }
    statsLock.lock()
    streamWidth = width
    streamHeight = height
    displayWidth = width
    displayHeight = height
    statsLock.unlock()
  }

  private func readExact(_ byteCount: Int, from input: InputStream) throws -> [UInt8] {
    var result = [UInt8](repeating: 0, count: byteCount)
    var offset = 0
    while running && offset < byteCount {
      let readCount = result.withUnsafeMutableBytes { rawBuffer -> Int in
        guard let base = rawBuffer.baseAddress else {
          return -1
        }
        return input.read(
          base.advanced(by: offset).assumingMemoryBound(to: UInt8.self),
          maxLength: byteCount - offset
        )
      }
      if readCount > 0 {
        offset += readCount
      } else if readCount == 0 {
        throw NativeMirrorError.endOfStream
      } else {
        throw input.streamError ?? NativeMirrorError.readFailed
      }
    }
    return result
  }

  private func readUInt32BE(_ bytes: [UInt8], offset: Int) -> UInt32 {
    return (UInt32(bytes[offset]) << 24)
      | (UInt32(bytes[offset + 1]) << 16)
      | (UInt32(bytes[offset + 2]) << 8)
      | UInt32(bytes[offset + 3])
  }

  private func readUInt64BE(_ bytes: [UInt8], offset: Int) -> UInt64 {
    var value: UInt64 = 0
    for index in offset..<(offset + 8) {
      value = (value << 8) | UInt64(bytes[index])
    }
    return value
  }

  private func processVideoPacket(
    _ packet: [UInt8],
    isConfig: Bool,
    isKeyFrame: Bool
  ) {
    let nalUnits = extractNalUnits(from: packet)
    updateParameterSets(from: nalUnits)

    if isConfig {
      return
    }

    guard !nalUnits.isEmpty else {
      decodeAvccSample(packet, isKeyFrame: isKeyFrame)
      return
    }

    let videoNalUnits = nalUnits.filter {
      let type = $0[0] & 0x1F
      return type == 1 || type == 5
    }
    guard !videoNalUnits.isEmpty else {
      return
    }
    let containsIdr = videoNalUnits.contains { ($0[0] & 0x1F) == 5 }
    decodeNalUnits(videoNalUnits, isKeyFrame: isKeyFrame || containsIdr)
  }

  private func processRawNalUnit(
    _ nalUnit: [UInt8],
    currentAccessUnit: inout [[UInt8]]
  ) {
    guard !nalUnit.isEmpty else {
      return
    }

    let type = nalUnit[0] & 0x1F
    switch type {
    case 7, 8:
      updateParameterSets(from: [nalUnit])
    case 9:
      flushRawAccessUnit(&currentAccessUnit)
    case 1, 5:
      if !currentAccessUnit.isEmpty && isFirstSliceOfPicture(nalUnit) {
        flushRawAccessUnit(&currentAccessUnit)
      }
      currentAccessUnit.append(nalUnit)
    case 6:
      if !currentAccessUnit.isEmpty {
        currentAccessUnit.append(nalUnit)
      }
    default:
      break
    }
  }

  private func flushRawAccessUnit(_ accessUnit: inout [[UInt8]]) {
    guard !accessUnit.isEmpty else {
      return
    }
    let containsIdr = accessUnit.contains { ($0.first ?? 0) & 0x1F == 5 }
    let totalBytes = accessUnit.reduce(0) { $0 + $1.count }
    recordPacket(bytes: totalBytes)
    decodeNalUnits(accessUnit, isKeyFrame: containsIdr)
    accessUnit.removeAll(keepingCapacity: true)
  }

  private func extractNextAnnexBNal(from buffer: inout [UInt8]) -> [UInt8]? {
    guard let start = findStartCode(in: buffer, from: 0) else {
      if buffer.count > 1_048_576 {
        buffer.removeAll(keepingCapacity: true)
      }
      return nil
    }

    if start.index > 0 {
      buffer.removeFirst(start.index)
    }

    guard let nextStart = findStartCode(in: buffer, from: start.length) else {
      return nil
    }

    let nalStart = start.length
    let nalEnd = nextStart.index
    guard nalEnd > nalStart else {
      buffer.removeFirst(nextStart.index)
      return nil
    }

    let nal = Array(buffer[nalStart..<nalEnd])
    buffer.removeFirst(nextStart.index)
    return nal
  }

  private func isFirstSliceOfPicture(_ nalUnit: [UInt8]) -> Bool {
    guard !nalUnit.isEmpty else {
      return false
    }
    let type = nalUnit[0] & 0x1F
    guard type == 1 || type == 5 else {
      return false
    }
    let rbsp = removeEmulationPreventionBytes(from: Array(nalUnit.dropFirst()))
    var reader = H264BitReader(bytes: rbsp)
    guard let firstMbInSlice = reader.readUE() else {
      return false
    }
    return firstMbInSlice == 0
  }

  private func removeEmulationPreventionBytes(from bytes: [UInt8]) -> [UInt8] {
    var result = [UInt8]()
    result.reserveCapacity(bytes.count)
    var zeroCount = 0
    for byte in bytes {
      if zeroCount >= 2 && byte == 0x03 {
        zeroCount = 0
        continue
      }
      result.append(byte)
      if byte == 0 {
        zeroCount += 1
      } else {
        zeroCount = 0
      }
    }
    return result
  }

  private func extractNalUnits(from packet: [UInt8]) -> [[UInt8]] {
    var units = [[UInt8]]()
    var searchIndex = 0

    while let start = findStartCode(in: packet, from: searchIndex) {
      let nalStart = start.index + start.length
      let nextStart = findStartCode(in: packet, from: nalStart)
      let nalEnd = nextStart?.index ?? packet.count
      if nalEnd > nalStart {
        units.append(Array(packet[nalStart..<nalEnd]))
      }
      guard let nextStart else {
        break
      }
      searchIndex = nextStart.index
    }

    if units.isEmpty, let avccUnits = extractAvccNalUnits(from: packet) {
      return avccUnits
    }
    return units
  }

  private func extractAvccNalUnits(from packet: [UInt8]) -> [[UInt8]]? {
    var units = [[UInt8]]()
    var offset = 0
    while offset + 4 <= packet.count {
      let length = Int(readUInt32BE(packet, offset: offset))
      offset += 4
      guard length > 0 && offset + length <= packet.count else {
        return nil
      }
      units.append(Array(packet[offset..<(offset + length)]))
      offset += length
    }
    return offset == packet.count && !units.isEmpty ? units : nil
  }

  private func findStartCode(in data: [UInt8], from offset: Int) -> (index: Int, length: Int)? {
    guard data.count >= 4 else {
      return nil
    }
    var i = max(0, offset)
    while i <= data.count - 3 {
      if data[i] == 0 && data[i + 1] == 0 {
        if data[i + 2] == 1 {
          return (i, 3)
        }
        if i <= data.count - 4 && data[i + 2] == 0 && data[i + 3] == 1 {
          return (i, 4)
        }
      }
      i += 1
    }
    return nil
  }

  private func updateParameterSets(from nalUnits: [[UInt8]]) {
    var changed = false
    for nal in nalUnits where !nal.isEmpty {
      let type = nal[0] & 0x1F
      if type == 7 {
        sps = nal
        changed = true
      } else if type == 8 {
        pps = nal
        changed = true
      }
    }
    if changed {
      createFormatDescriptionIfPossible()
    }
  }

  private func createFormatDescriptionIfPossible() {
    guard let sps, let pps else {
      return
    }

    sps.withUnsafeBytes { spsRaw in
      pps.withUnsafeBytes { ppsRaw in
        guard
          let spsBase = spsRaw.bindMemory(to: UInt8.self).baseAddress,
          let ppsBase = ppsRaw.bindMemory(to: UInt8.self).baseAddress
        else {
          return
        }

        let parameterSetPointers: [UnsafePointer<UInt8>] = [spsBase, ppsBase]
        let parameterSetSizes = [sps.count, pps.count]
        parameterSetPointers.withUnsafeBufferPointer { pointerBuffer in
          parameterSetSizes.withUnsafeBufferPointer { sizeBuffer in
            var description: CMVideoFormatDescription?
            let status = CMVideoFormatDescriptionCreateFromH264ParameterSets(
              allocator: kCFAllocatorDefault,
              parameterSetCount: 2,
              parameterSetPointers: pointerBuffer.baseAddress!,
              parameterSetSizes: sizeBuffer.baseAddress!,
              nalUnitHeaderLength: 4,
              formatDescriptionOut: &description
            )

            if status == noErr, let description {
              formatDescription = description
              recreateDecompressionSession()
            }
          }
        }
      }
    }
  }

  private func recreateDecompressionSession() {
    if let session = decompressionSession {
      VTDecompressionSessionInvalidate(session)
      decompressionSession = nil
    }
    resetPendingDecodeFrames()
    guard let formatDescription else {
      return
    }

    let attributes: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String:
        kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
      kCVPixelBufferMetalCompatibilityKey as String: true,
      kCVPixelBufferIOSurfacePropertiesKey as String: [:],
    ]

    var callback = VTDecompressionOutputCallbackRecord(
      decompressionOutputCallback: decompressionOutputCallback,
      decompressionOutputRefCon: UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
    )

    VTDecompressionSessionCreate(
      allocator: kCFAllocatorDefault,
      formatDescription: formatDescription,
      decoderSpecification: nil,
      imageBufferAttributes: attributes as CFDictionary,
      outputCallback: &callback,
      decompressionSessionOut: &decompressionSession
    )

    if let session = decompressionSession {
      VTSessionSetProperty(
        session,
        key: kVTDecompressionPropertyKey_RealTime,
        value: kCFBooleanTrue
      )
    }
  }

  private func decodeNalUnits(_ nalUnits: [[UInt8]], isKeyFrame: Bool) {
    var sample = [UInt8]()
    let totalSize = nalUnits.reduce(0) { $0 + 4 + $1.count }
    sample.reserveCapacity(totalSize)
    for nal in nalUnits {
      var length = UInt32(nal.count).bigEndian
      withUnsafeBytes(of: &length) { sample.append(contentsOf: $0) }
      sample.append(contentsOf: nal)
    }
    decodeAvccSample(sample, isKeyFrame: isKeyFrame)
  }

  private func decodeAvccSample(_ sample: [UInt8], isKeyFrame: Bool) {
    guard let session = decompressionSession, let formatDescription else {
      return
    }
    guard shouldDecodePacket(isKeyFrame: isKeyFrame) else {
      return
    }

    var blockBuffer: CMBlockBuffer?
    let blockStatus = CMBlockBufferCreateWithMemoryBlock(
      allocator: kCFAllocatorDefault,
      memoryBlock: nil,
      blockLength: sample.count,
      blockAllocator: kCFAllocatorDefault,
      customBlockSource: nil,
      offsetToData: 0,
      dataLength: sample.count,
      flags: 0,
      blockBufferOut: &blockBuffer
    )
    guard blockStatus == kCMBlockBufferNoErr, let blockBuffer else {
      completeDecodeFrame()
      return
    }

    sample.withUnsafeBytes { rawBuffer in
      guard let baseAddress = rawBuffer.baseAddress else {
        return
      }
      CMBlockBufferReplaceDataBytes(
        with: baseAddress,
        blockBuffer: blockBuffer,
        offsetIntoDestination: 0,
        dataLength: sample.count
      )
    }

    var sampleBuffer: CMSampleBuffer?
    var sampleSize = sample.count
    let sampleStatus = CMSampleBufferCreateReady(
      allocator: kCFAllocatorDefault,
      dataBuffer: blockBuffer,
      formatDescription: formatDescription,
      sampleCount: 1,
      sampleTimingEntryCount: 0,
      sampleTimingArray: nil,
      sampleSizeEntryCount: 1,
      sampleSizeArray: &sampleSize,
      sampleBufferOut: &sampleBuffer
    )
    guard sampleStatus == noErr, let sampleBuffer else {
      completeDecodeFrame()
      return
    }

    let flags: VTDecodeFrameFlags = [
      ._EnableAsynchronousDecompression,
      ._1xRealTimePlayback,
    ]
    let status = VTDecompressionSessionDecodeFrame(
      session,
      sampleBuffer: sampleBuffer,
      flags: flags,
      frameRefcon: nil,
      infoFlagsOut: nil
    )
    if status != noErr {
      completeDecodeFrame()
      setLastError("VideoToolbox decode failed: \(status)")
    }
  }

  private func shouldDecodePacket(isKeyFrame: Bool) -> Bool {
    decodeStateLock.lock()
    defer { decodeStateLock.unlock() }

    if pendingDecodeFrames >= maxPendingDecodeFrames && !isKeyFrame {
      statsLock.lock()
      droppedPackets += 1
      statsLock.unlock()
      return false
    }

    pendingDecodeFrames += 1
    return true
  }

  fileprivate func completeDecodeFrame() {
    decodeStateLock.lock()
    pendingDecodeFrames = max(0, pendingDecodeFrames - 1)
    decodeStateLock.unlock()
  }

  private func resetPendingDecodeFrames() {
    decodeStateLock.lock()
    pendingDecodeFrames = 0
    decodeStateLock.unlock()
  }

  fileprivate func updatePixelBuffer(_ pixelBuffer: CVPixelBuffer) {
    completeDecodeFrame()
    statsLock.lock()
    decodedFrames += 1
    presentedFrames += 1
    let visibleRect = visiblePixelBufferRect(
      pixelBuffer,
      preferredWidth: preferredDisplayWidth > 0 ? preferredDisplayWidth : streamWidth,
      preferredHeight: preferredDisplayHeight > 0 ? preferredDisplayHeight : streamHeight
    )
    displayWidth = roundedPositiveInt(visibleRect.width)
    displayHeight = roundedPositiveInt(visibleRect.height)
    if streamWidth == 0 || streamHeight == 0 {
      streamWidth = displayWidth > 0
        ? displayWidth
        : CVPixelBufferGetWidth(pixelBuffer)
      streamHeight = displayHeight > 0
        ? displayHeight
        : CVPixelBufferGetHeight(pixelBuffer)
    }
    updateRollingStatsLocked()
    statsLock.unlock()

    frameLock.lock()
    latestPixelBuffer = pixelBuffer
    frameLock.unlock()

    onFrame?(pixelBuffer, visibleRect)

    if let registry {
      let textureId = self.textureId
      DispatchQueue.main.async {
        registry.textureFrameAvailable(textureId)
      }
    }
  }

  private func recordPacket(bytes: Int) {
    statsLock.lock()
    receivedPackets += 1
    receivedBytes += bytes
    updateRollingStatsLocked()
    statsLock.unlock()
  }

  private func updateRollingStatsLocked() {
    let now = Date()
    let elapsed = now.timeIntervalSince(lastStatsAt)
    guard elapsed >= 1.0 else {
      return
    }

    currentPacketFps = Double(receivedPackets - lastReceivedPackets) / elapsed
    currentDisplayFps = Double(presentedFrames - lastPresentedFrames) / elapsed
    currentThroughputMbps =
      Double(receivedBytes - lastReceivedBytes) * 8.0 / elapsed / 1_000_000.0
    lastReceivedPackets = receivedPackets
    lastPresentedFrames = presentedFrames
    lastReceivedBytes = receivedBytes
    lastStatsAt = now
  }

  private func setLastError(_ message: String) {
    statsLock.lock()
    lastError = message
    statsLock.unlock()
  }
}

private enum NativeMirrorError: LocalizedError, Equatable {
  case endOfStream
  case endOfStreamBeforeFirstPacket
  case connectionTimedOut
  case readFailed
  case invalidPacketSize(Int)
  case unsupportedCodec(UInt32)

  var errorDescription: String? {
    switch self {
    case .endOfStream:
      return "Video stream ended."
    case .endOfStreamBeforeFirstPacket:
      return "Video stream ended before the first video packet."
    case .connectionTimedOut:
      return "Timed out waiting for scrcpy video socket."
    case .readFailed:
      return "Video stream read failed."
    case .invalidPacketSize(let size):
      return "Invalid video packet size: \(size)."
    case .unsupportedCodec(let codec):
      return "Unsupported video codec id: \(codec)."
    }
  }
}

private func openRetriedInputStream(
  host: String,
  port: UInt32,
  timeout: TimeInterval,
  bootstrap: ((InputStream) throws -> Void)? = nil
) throws -> InputStream {
  let deadline = Date().addingTimeInterval(timeout)
  var lastError: Error?

  while Date() < deadline {
    var readStream: Unmanaged<CFReadStream>?
    CFStreamCreatePairWithSocketToHost(nil, host as CFString, port, &readStream, nil)
    guard let stream = readStream?.takeRetainedValue() else {
      lastError = NativeMirrorError.readFailed
      Thread.sleep(forTimeInterval: 0.12)
      continue
    }

    let input = stream as InputStream
    input.open()
    do {
      try bootstrap?(input)
      return input
    } catch {
      lastError = error
      input.close()
    }

    Thread.sleep(forTimeInterval: 0.12)
  }

  if let nativeError = lastError as? NativeMirrorError, nativeError == .endOfStream {
    throw NativeMirrorError.endOfStreamBeforeFirstPacket
  }
  throw lastError ?? NativeMirrorError.connectionTimedOut
}

private struct H264BitReader {
  private let bytes: [UInt8]
  private var bitOffset = 0

  init(bytes: [UInt8]) {
    self.bytes = bytes
  }

  mutating func readBit() -> UInt8? {
    guard bitOffset < bytes.count * 8 else {
      return nil
    }
    let byte = bytes[bitOffset / 8]
    let shift = 7 - (bitOffset % 8)
    bitOffset += 1
    return (byte >> shift) & 1
  }

  mutating func readUE() -> Int? {
    var leadingZeros = 0
    while let bit = readBit() {
      if bit == 0 {
        leadingZeros += 1
      } else {
        break
      }
    }

    if leadingZeros == 0 {
      return 0
    }

    var suffix = 0
    for _ in 0..<leadingZeros {
      guard let bit = readBit() else {
        return nil
      }
      suffix = (suffix << 1) | Int(bit)
    }
    return (1 << leadingZeros) - 1 + suffix
  }
}

private let decompressionOutputCallback: VTDecompressionOutputCallback = {
  decompressionOutputRefCon,
  _,
  status,
  _,
  imageBuffer,
  _,
  _ in
  guard
    let decompressionOutputRefCon
  else {
    return
  }

  let texture = Unmanaged<NativeMirrorTexture>
    .fromOpaque(decompressionOutputRefCon)
    .takeUnretainedValue()
  guard status == noErr, let imageBuffer else {
    texture.completeDecodeFrame()
    return
  }
  texture.updatePixelBuffer(imageBuffer)
}
