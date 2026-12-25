// SPDX-License-Identifier: AGPL-3.0-or-later
import AVFoundation

#if os(iOS)
  import Flutter
#else
  import FlutterMacOS
#endif

/// Hands the calls of `lib/src/player_channel.dart` to the players.
public final class PlayerPlugin: NSObject, FlutterPlugin {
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
    let channel = FlutterMethodChannel(name: "app/player", binaryMessenger: messenger)
    registrar.addMethodCallDelegate(
      PlayerPlugin(channel: channel, textures: textures), channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    if call.method == "reset" {
      for player in players.values { player.close() }
      players = [:]
      updateSession()
      return result(Self.readsOgg)
    }
    guard let arguments = call.arguments as? [String: Any], let id = arguments["id"] as? Int else {
      return result(FlutterMethodNotImplemented)
    }
    if call.method == "open" {
      guard let length = arguments["length"] as? NSNumber, let type = arguments["type"] as? String,
        let muted = arguments["muted"] as? Bool,
        let largestSide = arguments["largestSide"] as? Int,
        let mostPixels = arguments["mostPixels"] as? Int
      else { return result(nil) }
      let player = Player(
        id: id, length: length.int64Value, type: type, muted: muted,
        limit: Limit(side: largestSide, pixels: mostPixels),
        longest: arguments["longest"] as? Int, channel: channel, textures: textures)
      players[id] = player
      return result(player.texture)
    }
    guard let player = players[id] else { return result(nil) }
    switch call.method {
    case "play":
      player.isWanted = true
      updateSession()
      player.play()
    case "pause":
      player.pause()
      updateSession()
    case "mute":
      player.setMuted(arguments["value"] as? Bool ?? false)
      updateSession()
    case "speed": player.setSpeed(Float(arguments["value"] as? Double ?? 1))
    case "position": return result(player.position)
    case "picture": return result(player.pixels())
    case "seek":
      return player.seek(milliseconds: arguments["ms"] as? Int ?? 0) { result(nil) }
    case "close":
      player.close()
      players[id] = nil
      updateSession()
    default: return result(FlutterMethodNotImplemented)
    }
    result(nil)
  }

  /// As WebKit's release notes say; older systems get the samples instead.
  private static var readsOgg: Bool {
    if #available(iOS 18.4, macOS 15.4, *) { return true }
    return false
  }

  /// Tells iOS that sound is wanted also while the phone is set to silent, and
  /// lets other programs go on afterwards. A recording has its own settings,
  /// which stay.
  private func updateSession() {
    #if os(iOS)
      let session = AVAudioSession.sharedInstance()
      if session.category == .playAndRecord { return }
      if players.values.contains(where: { $0.isWanted && !$0.isMuted }) {
        try? session.setCategory(.playback)
        try? session.setActive(true)
      } else if session.category == .playback {
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
      }
    #endif
  }
}

/// How large a picture may be.
private struct Limit {
  let side: Int
  let pixels: Int

  func allows(_ width: Int, _ height: Int) -> Bool {
    width <= side && height <= side && width * height <= pixels
  }
}

/// A jump that is on its way.
private final class Jump {
  let time: CMTime
  let tolerance: CMTime
  let done: () -> Void
  var asked = 0
  var isDone = false

  init(time: CMTime, tolerance: CMTime, done: @escaping () -> Void) {
    self.time = time
    self.tolerance = tolerance
    self.done = done
  }
}

/// One AVPlayer. Everything here runs on the main thread, apart from
/// `copyPixelBuffer`, which Flutter calls on its raster thread.
private final class Player: NSObject, FlutterTexture {
  private(set) var texture: Int64 = 0
  private(set) var isMuted: Bool
  /// Whether it should play, whatever the system does.
  var isWanted = false

  private let id: Int
  private let loader: Loader
  private let channel: FlutterMethodChannel
  private let textures: FlutterTextureRegistry
  private let item: AVPlayerItem
  private let player = AVPlayer()
  private let limit: Limit
  /// The longest side of a small picture. Nil for the whole one.
  private let longest: Int?
  /// Nil until the size is known and allowed.
  private var output: AVPlayerItemVideoOutput?
  private var speed: Float = 1
  private var isOver = false
  private var isReady = false
  private var hasPicture = false
  private var timer: Timer?
  /// Until when to look for pictures although it is paused.
  private var lookUntil = CACurrentMediaTime()
  private var observations: [NSKeyValueObservation] = []
  private let lock = NSLock()
  private var picture: CVPixelBuffer?

  init(
    id: Int, length: Int64, type: String, muted: Bool, limit: Limit, longest: Int?,
    channel: FlutterMethodChannel, textures: FlutterTextureRegistry
  ) {
    self.id = id
    self.limit = limit
    self.longest = longest
    self.channel = channel
    self.textures = textures
    isMuted = muted
    loader = Loader(id: id, length: length, type: type, channel: channel)
    // The scheme is unknown to the system, so every byte is asked from us.
    let asset = AVURLAsset(
      url: URL(string: "vault://media/\(id)")!,
      options: [
        AVURLAssetPreferPreciseDurationAndTimingKey: type.hasPrefix("audio/"),
        // Without it, AVFoundation writes what it gets from us to temporary
        // files. The key is not in Apple's headers; `tool/test_player.sh` shows
        // whether it still works.
        "AVURLAssetUsesNoPersistentCacheKey": true,
        // A QuickTime file can name another place that is played instead, on the
        // disk or in the network. Without this the sender would learn who reads
        // it, and when.
        AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue,
      ])
    // Before anything can load: otherwise about one of a thousand files fails
    // with "unsupported URL".
    asset.resourceLoader.setDelegate(loader, queue: .main)
    item = AVPlayerItem(asset: asset)
    super.init()
    item.audioTimePitchAlgorithm = .timeDomain
    setMuted(muted)
    // Starts sooner. Once it plays, it may wait for bytes by itself.
    player.automaticallyWaitsToMinimizeStalling = false
    texture = textures.register(self)
    observations = [
      item.observe(\.status) { [weak self] _, _ in
        DispatchQueue.main.async { self?.statusChanged() }
      },
      player.observe(\.timeControlStatus) { [weak self] _, _ in
        DispatchQueue.main.async { self?.playingChanged() }
      },
    ]
    player.replaceCurrentItem(with: item)
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(ended), name: .AVPlayerItemDidPlayToEndTime, object: item)
    center.addObserver(
      self, selector: #selector(failedToEnd), name: .AVPlayerItemFailedToPlayToEndTime,
      object: item)
  }

  var position: Int { milliseconds(player.currentTime()) ?? 0 }

  func play() {
    isWanted = true
    player.rate = speed
    look(for: 2)
  }

  func pause() {
    isWanted = false
    player.pause()
  }

  func setMuted(_ value: Bool) {
    isMuted = value
    player.volume = value ? 0 : 1
    player.isMuted = value
  }

  func setSpeed(_ value: Float) {
    speed = value
    if isWanted { player.rate = value }
  }

  func seek(milliseconds: Int, done: @escaping () -> Void) {
    guard !isOver, isReady else { return done() }
    let time = CMTime(value: CMTimeValue(milliseconds), timescale: 1000)
    // Exact for sound; at most a tenth of a second off for pictures.
    let tolerance = item.presentationSize == .zero ? CMTime.zero : CMTime(value: 1, timescale: 10)
    let jump = Jump(time: time, tolerance: tolerance) { [weak self] in
      self?.look(for: 2)
      done()
    }
    ask(jump)
    askAgain(jump)
  }

  private func ask(_ jump: Jump) {
    jump.asked += 1
    let number = jump.asked
    player.seek(to: jump.time, toleranceBefore: jump.tolerance, toleranceAfter: jump.tolerance) {
      finished in
      DispatchQueue.main.async {
        // Asked again, the first one only says that it was broken off.
        if jump.isDone || (!finished && number < jump.asked) { return }
        jump.isDone = true
        jump.done()
      }
    }
  }

  /// After a pause, AVPlayer sometimes goes to the place and never says so: on a
  /// slow Mac after about one jump of sixty, and then nothing plays any more. It
  /// answers when it is asked once more. Only once, so that a long way to a
  /// picture is not begun again and again, and not while bytes are awaited.
  private func askAgain(_ jump: Jump) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
      guard let self, !self.isOver, !jump.isDone else { return }
      if self.loader.isIdle { self.ask(jump) } else { self.askAgain(jump) }
    }
  }

  func close() {
    guard !isOver else { return }
    isOver = true
    isWanted = false
    timer?.invalidate()
    observations = []
    NotificationCenter.default.removeObserver(self)
    player.pause()
    player.replaceCurrentItem(with: nil)
    loader.close()
    textures.unregisterTexture(texture)
    lock.lock()
    picture = nil
    lock.unlock()
  }

  /// Nil if it is not known.
  private func milliseconds(_ time: CMTime) -> Int? {
    time.isNumeric ? Int(time.seconds * 1000) : nil
  }

  private func send(_ method: String, _ arguments: [String: Any] = [:]) {
    if isOver { return }
    channel.invokeMethod(method, arguments: arguments.merging(["id": id]) { own, _ in own })
  }

  private func statusChanged() {
    if isOver { return }
    if item.status == .failed { return failed(item.error) }
    guard item.status == .readyToPlay, !isReady else { return }
    let video = item.tracks.compactMap(\.assetTrack).first { $0.mediaType == .video }
    // Otherwise only the sound of it would play.
    if let video, !video.isDecodable { return send("failed", ["reason": "unsupported"]) }
    // Before there is an output, so that no picture is unpacked for us.
    guard let whole = pictureSize(video) else { return tooLarge() }
    isReady = true
    let size = item.presentationSize
    var turns = 0
    if let turn = video?.preferredTransform {
      turns = Int((atan2(turn.b, turn.a) / (.pi / 2)).rounded())
    }
    send(
      "ready",
      [
        "ms": milliseconds(item.duration) ?? -1, "width": size.width, "height": size.height,
        "turns": (turns + 4) % 4,
      ])
    if size == .zero { return }
    let output = AVPlayerItemVideoOutput(pixelBufferAttributes: attributes(for: whole))
    self.output = output
    item.add(output)
    look(for: 2)
  }

  /// The largest size that the file gives for its pictures. Nil if it is not
  /// allowed.
  private func pictureSize(_ video: AVAssetTrack?) -> CGSize? {
    var width = item.presentationSize.width
    var height = item.presentationSize.height
    if let video {
      // The names of the sides change with a turn. That is the same for a limit.
      width = max(width, video.naturalSize.width)
      height = max(height, video.naturalSize.height)
      for case let format as CMFormatDescription in video.formatDescriptions {
        let size = CMVideoFormatDescriptionGetDimensions(format)
        width = max(width, CGFloat(size.width))
        height = max(height, CGFloat(size.height))
      }
    }
    // Compared as they are: a file can claim more than fits into an Int.
    guard width <= CGFloat(limit.side), height <= CGFloat(limit.side),
      limit.allows(Int(width), Int(height))
    else { return nil }
    return video?.naturalSize ?? item.presentationSize
  }

  private func attributes(for size: CGSize) -> [String: Any] {
    var attributes: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferMetalCompatibilityKey as String: true,
      kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
    ]
    let longer = max(size.width, size.height)
    if let longest, longer > CGFloat(longest) {
      let scale = CGFloat(longest) / longer
      attributes[kCVPixelBufferWidthKey as String] = max(1, Int(size.width * scale))
      attributes[kCVPixelBufferHeightKey as String] = max(1, Int(size.height * scale))
    }
    return attributes
  }

  private func tooLarge() {
    isWanted = false
    player.pause()
    send("failed", ["reason": "unsupported"])
  }

  private func playingChanged() {
    if isOver { return }
    switch player.timeControlStatus {
    case .playing:
      // Setting it tells us that it plays once more, without an end if it is
      // set each time. Nothing else would then run on this thread.
      if !player.automaticallyWaitsToMinimizeStalling {
        player.automaticallyWaitsToMinimizeStalling = true
      }
    // While it starts after a jump it can say paused for a moment, with its rate
    // already set. A real pause has none.
    case .paused where isWanted && isReady && player.rate == 0:
      if player.automaticallyWaitsToMinimizeStalling {
        lookForPause()
      } else {
        // Ran dry before it began.
        player.automaticallyWaitsToMinimizeStalling = true
        player.rate = speed
      }
    default: break
    }
  }

  /// Not by us, so by a call or by headphones that were taken off, but only if
  /// it stays. A pause of ours that is followed by play at once is carried out
  /// late, and then AVPlayer goes on by itself a moment later.
  private func lookForPause() {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
      guard let self, !self.isOver, self.isWanted, self.player.rate == 0,
        self.player.timeControlStatus == .paused
      else { return }
      self.pause()
      self.send("paused")
    }
  }

  private func look(for seconds: Double) {
    guard isReady, !isOver, item.presentationSize != .zero else { return }
    lookUntil = max(lookUntil, CACurrentMediaTime() + seconds)
    if timer != nil { return }
    // A display link would follow the screen; 60 looks a second are enough here.
    let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in self?.look() }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  private func look() {
    if !isWanted && CACurrentMediaTime() > lookUntil {
      timer?.invalidate()
      timer = nil
    }
    guard let output else { return }
    let time = output.itemTime(forHostTime: CACurrentMediaTime())
    guard output.hasNewPixelBuffer(forItemTime: time),
      let new = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil)
    else { return }
    // The file can say one size and hold another.
    guard limit.allows(CVPixelBufferGetWidth(new), CVPixelBufferGetHeight(new)) else {
      timer?.invalidate()
      timer = nil
      return tooLarge()
    }
    lock.lock()
    picture = new
    lock.unlock()
    textures.textureFrameAvailable(texture)
    if !hasPicture {
      hasPicture = true
      send("picture")
    }
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }
    return picture.map(Unmanaged.passRetained)
  }

  /// The picture that is shown, not turned.
  func pixels() -> [String: Any]? {
    lock.lock()
    defer { lock.unlock() }
    guard let picture, CVPixelBufferLockBaseAddress(picture, .readOnly) == kCVReturnSuccess else {
      return nil
    }
    defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(picture) else { return nil }
    let row = CVPixelBufferGetBytesPerRow(picture)
    let height = CVPixelBufferGetHeight(picture)
    return [
      "width": CVPixelBufferGetWidth(picture), "height": height, "row": row, "isBgra": true,
      "pixels": FlutterStandardTypedData(bytes: Data(bytes: base, count: row * height)),
    ]
  }

  @objc private func ended() {
    DispatchQueue.main.async {
      self.isWanted = false
      self.send("ended")
    }
  }

  @objc private func failedToEnd(_ note: Notification) {
    let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
    DispatchQueue.main.async { self.failed(error) }
  }

  /// Only the kind of it: a text could say something about the file.
  private func failed(_ error: Error?) {
    let reason =
      switch (error as? AVError)?.code {
      case .decoderNotFound, .decoderTemporarilyUnavailable, .operationNotSupportedForAsset:
        "unsupported"
      case .fileFormatNotRecognized: "unrecognized"
      default: "damaged"
      }
    send("failed", ["reason": reason])
  }
}

/// Answers what AVFoundation wants to read, through Dart.
private final class Loader: NSObject, AVAssetResourceLoaderDelegate {
  /// Answered at a time, so a long video never lies in memory as a whole. With
  /// pieces of 256 KB, AVFoundation sometimes asked for the second one only
  /// after nine seconds. Sound therefore has to fit into one piece.
  private static let piece: Int64 = 4 * 1024 * 1024
  private static let types = [
    "audio/aac": "public.aac-audio", "audio/flac": "org.xiph.flac",
    "audio/mp4": "com.apple.m4a-audio", "audio/mpeg": "public.mp3",
    "audio/ogg": "org.xiph.ogg-audio", "audio/wav": "com.microsoft.waveform-audio",
    "video/3gpp": "public.3gpp", "video/mp4": "public.mpeg-4",
    "video/quicktime": "com.apple.quicktime-movie", "video/webm": "org.webmproject.webm",
  ]

  private let id: Int
  private let length: Int64
  private let type: String
  private let channel: FlutterMethodChannel
  private var waiting: Set<AVAssetResourceLoadingRequest> = []
  private var isOver = false

  /// Whether AVFoundation waits for nothing from us.
  var isIdle: Bool { waiting.isEmpty }

  init(id: Int, length: Int64, type: String, channel: FlutterMethodChannel) {
    self.id = id
    self.length = length
    self.type = Self.types[type] ?? type
    self.channel = channel
  }

  func close() {
    isOver = true
    for request in waiting where !request.isFinished {
      request.finishLoading(with: CocoaError(.userCancelled))
    }
    waiting = []
  }

  func resourceLoader(
    _ loader: AVAssetResourceLoader,
    shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest
  ) -> Bool {
    if isOver { return false }
    if let information = request.contentInformationRequest {
      information.contentType = type
      information.contentLength = length
      information.isByteRangeAccessSupported = true
    }
    waiting.insert(request)
    answer(request)
    return true
  }

  func resourceLoader(
    _ loader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest
  ) {
    waiting.remove(request)
  }

  private func answer(_ request: AVAssetResourceLoadingRequest) {
    guard waiting.contains(request), !request.isCancelled, !request.isFinished else {
      waiting.remove(request)
      return
    }
    guard let data = request.dataRequest else { return finish(request) }
    let end =
      data.requestsAllDataToEndOfResource
      ? length : min(length, data.requestedOffset + Int64(data.requestedLength))
    let count = min(end - data.currentOffset, Self.piece)
    if count <= 0 { return finish(request) }
    let arguments: [String: Any] = ["id": id, "start": data.currentOffset, "length": count]
    channel.invokeMethod("read", arguments: arguments) { [weak self] reply in
      // Closed or cancelled while Dart was reading.
      guard let self, self.waiting.contains(request) else { return }
      guard let bytes = (reply as? FlutterStandardTypedData)?.data, !bytes.isEmpty else {
        return self.finish(request, CocoaError(.fileReadUnknown))
      }
      data.respond(with: bytes)
      self.answer(request)
    }
  }

  private func finish(_ request: AVAssetResourceLoadingRequest, _ error: Error? = nil) {
    waiting.remove(request)
    if let error { request.finishLoading(with: error) } else { request.finishLoading() }
  }
}
