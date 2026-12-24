// SPDX-License-Identifier: AGPL-3.0-or-later
import AVFoundation

#if os(iOS)
  import Flutter
#else
  import FlutterMacOS
#endif

public final class PlaybackPlugin: NSObject, FlutterPlugin {
  private let channel: FlutterMethodChannel
  private let textures: FlutterTextureRegistry
  private var players: [Int: Player] = [:]

  init(channel: FlutterMethodChannel, textures: FlutterTextureRegistry) {
    self.channel = channel
    self.textures = textures
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    #if os(iOS)
      let messenger = registrar.messenger()
      let textures = registrar.textures()
    #else
      let messenger = registrar.messenger
      let textures = registrar.textures
    #endif
    let channel = FlutterMethodChannel(name: "playback_prototype", binaryMessenger: messenger)
    let plugin = PlaybackPlugin(channel: channel, textures: textures)
    registrar.addMethodCallDelegate(plugin, channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let arguments = call.arguments as? [String: Any], let id = arguments["id"] as? Int else {
      return result(FlutterMethodNotImplemented)
    }
    if call.method == "open" {
      let player = Player(
        id: id, length: (arguments["length"] as! NSNumber).int64Value,
        type: arguments["type"] as! String, silent: arguments["silent"] as! Bool,
        channel: channel, textures: textures)
      players[id] = player
      return result(player.texture)
    }
    guard let player = players[id] else { return result(nil) }
    switch call.method {
    case "play": player.play()
    case "pause": player.pause()
    case "rate": player.setRate(Float(arguments["rate"] as! Double))
    case "position": return result(player.position)
    case "seek":
      return player.seek(milliseconds: arguments["ms"] as! Int) { result(nil) }
    case "close":
      player.close()
      players[id] = nil
    default: return result(FlutterMethodNotImplemented)
    }
    result(nil)
  }
}

/// One AVPlayer. Everything here runs on the main thread, apart from
/// `copyPixelBuffer`, which Flutter calls on its raster thread.
private final class Player: NSObject, FlutterTexture, AVAssetResourceLoaderDelegate {
  /// Answered at a time, so a long video never lies in memory as a whole. With
  /// pieces of 256 KB, AVFoundation lost the second one in about one of 600
  /// starts and asked again only after nine seconds, or never. Sound therefore
  /// has to fit into one piece.
  private static let chunk = 4 * 1024 * 1024
  private static let types = [
    "audio/ogg": "org.xiph.ogg-audio", "audio/mp4": "com.apple.m4a-audio",
    "audio/aac": "public.aac-audio", "audio/mpeg": "public.mp3",
    "audio/wav": "com.microsoft.waveform-audio", "audio/x-caf": "com.apple.coreaudio-format",
    "video/mp4": "public.mpeg-4", "video/quicktime": "com.apple.quicktime-movie",
    "video/webm": "org.webmproject.webm",
  ]

  private(set) var texture: Int64 = 0
  private let id: Int
  private let length: Int64
  private let type: String
  private let channel: FlutterMethodChannel
  private let textures: FlutterTextureRegistry
  private let item: AVPlayerItem
  private let player: AVPlayer
  private let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    kCVPixelBufferMetalCompatibilityKey as String: true,
    kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
  ])
  private var rate: Float = 1
  private var wanted = false
  private var frames = 0
  private var timer: Timer?
  private var observations: [NSKeyValueObservation] = []
  private let lock = NSLock()
  private var picture: CVPixelBuffer?

  init(
    id: Int, length: Int64, type: String, silent: Bool, channel: FlutterMethodChannel,
    textures: FlutterTextureRegistry
  ) {
    self.id = id
    self.length = length
    self.type = Self.types[type] ?? type
    self.channel = channel
    self.textures = textures
    // The scheme is unknown to the system, so every byte is asked from us.
    let asset = AVURLAsset(
      url: URL(string: "vault://media/\(id)")!,
      options: [AVURLAssetPreferPreciseDurationAndTimingKey: type.hasPrefix("audio/")])
    item = AVPlayerItem(asset: asset)
    player = AVPlayer(playerItem: item)
    super.init()
    asset.resourceLoader.setDelegate(self, queue: .main)
    item.audioTimePitchAlgorithm = .timeDomain
    if silent {
      player.volume = 0
      player.isMuted = true
    }
    player.automaticallyWaitsToMinimizeStalling = false
    texture = textures.register(self)
    observations = [
      item.observe(\.status) { [weak self] item, _ in
        DispatchQueue.main.async { self?.statusChanged(item.status) }
      }
    ]
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(ended), name: .AVPlayerItemDidPlayToEndTime, object: item)
    center.addObserver(
      self, selector: #selector(failed), name: .AVPlayerItemFailedToPlayToEndTime, object: item)
  }

  var position: Int { milliseconds(player.currentTime()) }

  // A speed set before the item is ready is sometimes forgotten, so it waits.
  func play() {
    wanted = true
    if item.status == .readyToPlay { start() }
  }

  func pause() {
    wanted = false
    player.pause()
  }

  private func start() {
    player.rate = rate
    let from = player.currentTime()
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
      guard let self, self.wanted else { return }
      let now = self.player.currentTime()
      if now.seconds - from.seconds < 0.1 {
        print("RESULT STUCK now", now, "from", from, "rate", self.player.rate, "control", self.player.timeControlStatus.rawValue, "why", self.player.reasonForWaitingToPlay?.rawValue ?? "-", "keepup", self.item.isPlaybackLikelyToKeepUp, "empty", self.item.isPlaybackBufferEmpty, "loaded", self.item.loadedTimeRanges, "timebase", self.item.timebase.map { CMTimebaseGetRate($0) } ?? -1, "error", self.player.error as Any, self.item.errorLog() as Any)
        fflush(stdout)
      }
      guard now.seconds - from.seconds < 0.1 else { return }
      self.send("restarted")
      self.player.rate = 0
      self.player.seek(to: from, toleranceBefore: .zero, toleranceAfter: .zero)
      self.start()
    }
  }

  func setRate(_ value: Float) {
    rate = value
    if wanted, item.status == .readyToPlay { player.rate = value }
  }

  func seek(milliseconds: Int, done: @escaping () -> Void) {
    let time = CMTime(value: CMTimeValue(milliseconds), timescale: 1000)
    // Exact for sound; at most a tenth of a second off for pictures.
    let tolerance =
      item.presentationSize == .zero ? CMTime.zero : CMTime(value: 1, timescale: 10)
    player.seek(to: time, toleranceBefore: tolerance, toleranceAfter: tolerance) { _ in
      DispatchQueue.main.async(execute: done)
    }
  }

  func close() {
    wanted = false
    timer?.invalidate()
    observations = []
    NotificationCenter.default.removeObserver(self)
    player.replaceCurrentItem(with: nil)
    textures.unregisterTexture(texture)
  }

  private func milliseconds(_ time: CMTime) -> Int {
    time.isNumeric ? Int(time.seconds * 1000) : 0
  }

  private func send(_ method: String, _ arguments: [String: Any] = [:]) {
    channel.invokeMethod(method, arguments: arguments.merging(["id": id]) { own, _ in own })
  }

  private func statusChanged(_ status: AVPlayerItem.Status) {
    if status == .failed { return failed() }
    guard status == .readyToPlay else { return }
    if wanted { start() }
    let size = item.presentationSize
    send(
      "ready",
      ["ms": milliseconds(item.duration), "width": size.width, "height": size.height])
    if size == .zero || timer != nil { return }
    item.add(output)
    // A display link would follow the screen; 60 looks a second are enough here.
    let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in self?.look() }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  private func look() {
    let time = output.itemTime(forHostTime: CACurrentMediaTime())
    guard output.hasNewPixelBuffer(forItemTime: time),
      let new = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil)
    else { return }
    lock.lock()
    picture = new
    lock.unlock()
    frames += 1
    textures.textureFrameAvailable(texture)
    if frames == 1 || frames % 30 == 0 { send("frame", ["count": frames]) }
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }
    return picture.map(Unmanaged.passRetained)
  }

  @objc private func ended() { stopped("ended") }
  @objc private func failed() { stopped("failed") }

  private func stopped(_ how: String) {
    print("RESULT STOPPED", how, "status", item.status.rawValue, "error", item.error as Any, "player", player.status.rawValue, player.error as Any, "now", player.currentTime().seconds)
    fflush(stdout)
    DispatchQueue.main.async {
      self.wanted = false
      self.send(how)
    }
  }

  func resourceLoader(
    _ loader: AVAssetResourceLoader,
    shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest
  ) -> Bool {
    if let information = request.contentInformationRequest {
      information.contentType = type
      information.contentLength = length
      information.isByteRangeAccessSupported = true
    }
    answer(request)
    return true
  }

  private func answer(_ request: AVAssetResourceLoadingRequest) {
    guard !request.isCancelled, !request.isFinished else { return }
    guard let data = request.dataRequest else { return request.finishLoading() }
    let end = data.requestsAllDataToEndOfResource
      ? length : min(length, data.requestedOffset + Int64(data.requestedLength))
    let count = min(end - data.currentOffset, Int64(Self.chunk))
    if count <= 0 { return request.finishLoading() }
    let arguments: [String: Any] = ["id": id, "offset": data.currentOffset, "length": count]
    channel.invokeMethod("read", arguments: arguments) { [weak self] reply in
      guard !request.isCancelled, !request.isFinished else { return }
      guard let bytes = (reply as? FlutterStandardTypedData)?.data, !bytes.isEmpty else {
        return request.finishLoading(with: CocoaError(.fileReadUnknown))
      }
      data.respond(with: bytes)
      self?.answer(request)
    }
  }
}
