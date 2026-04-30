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

final class NativeMirrorPlugin {
  static let shared = NativeMirrorPlugin()

  private var callbacksChannel: FlutterMethodChannel?
  private var textureRegistry: FlutterTextureRegistry?
  private var previewViews: [Int64: WeakNativeMirrorPlatformView] = [:]
  private var previewTextures: [Int64: NativeMirrorTexture] = [:]

  func register(
    engine: FlutterEngine,
    registrar: FlutterPluginRegistrar
  ) {
    let channel = FlutterMethodChannel(
      name: "phone_mirror/native_mirror",
      binaryMessenger: registrar.messenger
    )
    callbacksChannel = FlutterMethodChannel(
      name: "phone_mirror/native_mirror_callbacks",
      binaryMessenger: registrar.messenger
    )
    textureRegistry = registrar.textures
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
    case "getStats":
      guard
        let args = call.arguments as? [String: Any],
        let id = positiveInt64(args["textureId"]) ?? positiveInt64(args["viewId"])
      else {
        result(FlutterError(code: "bad_args", message: "Missing view identifier", details: nil))
        return
      }
      if let previewView = previewViews[id]?.value {
        result(previewView.statsSnapshot())
      } else if let previewTexture = previewTextures[id] {
        result(previewTexture.statsSnapshot())
      } else {
        previewViews.removeValue(forKey: id)
        previewTextures.removeValue(forKey: id)
        result(FlutterError(code: "not_found", message: "Preview not found", details: nil))
      }

    case "startTexture":
      guard
        let args = call.arguments as? [String: Any],
        let host = args["host"] as? String,
        let port = args["port"] as? Int,
        let registry = textureRegistry
      else {
        result(FlutterError(code: "bad_args", message: "Missing texture preview arguments", details: nil))
        return
      }

      let backendName = args["backendName"] as? String ?? "scrcpy/texture"
      let rawStream = args["rawStream"] as? Bool ?? false
      let preferredVideoWidth = positiveInt(args["videoWidth"]) ?? 0
      let preferredVideoHeight = positiveInt(args["videoHeight"]) ?? 0
      let texture = NativeMirrorTexture(
        registry: registry,
        host: host,
        port: UInt32(port),
        backendName: "texture \(backendName)",
        rawStream: rawStream,
        expectDummyByte: rawStream,
        preferredDisplayWidth: preferredVideoWidth,
        preferredDisplayHeight: preferredVideoHeight,
        onStreamConnected: { [weak self] in
          self?.nativePreviewVideoConnected(host: host, port: port)
        }
      )
      let textureId = registry.register(texture)
      texture.textureId = textureId
      previewTextures[textureId] = texture
      texture.start()
      result(textureId)

    case "stopTexture":
      guard
        let args = call.arguments as? [String: Any],
        let textureId = positiveInt64(args["textureId"])
      else {
        result(FlutterError(code: "bad_args", message: "Missing texture identifier", details: nil))
        return
      }
      if let texture = previewTextures.removeValue(forKey: textureId) {
        texture.stop()
        textureRegistry?.unregisterTexture(textureId)
      }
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

private func positiveInt64(_ value: Any?) -> Int64? {
  if let intValue = value as? Int64, intValue > 0 {
    return intValue
  }
  if let intValue = value as? Int, intValue > 0 {
    return Int64(intValue)
  }
  if let numberValue = value as? NSNumber {
    let intValue = numberValue.int64Value
    return intValue > 0 ? intValue : nil
  }
  return nil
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
