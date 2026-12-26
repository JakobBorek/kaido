import AVFoundation
import WingsuitCore

/// Sound that comes as a file, such as a voice message, in the form the recognizers want: 16,000 values a second, one channel.
enum Recording {
  enum Problem: Error { case unreadable }

  /// Ten minutes. Nobody says more than that to somebody who should do something.
  private static let most = 16_000 * 600

  static func samples(of data: Data) throws -> [Float] {
    try data.starts(with: Data("OggS".utf8)) ? opus(in: data) : file(with: data)
  }

  /// Everything macOS can open by itself: m4a, mp3, wav, and the sound of a round video.
  private static func file(with data: Data) throws -> [Float] {
    let isWave = data.starts(with: Data("RIFF".utf8))
    let isBoxed =
      data.count > 8 && data[data.startIndex + 4..<data.startIndex + 8] == Data("ftyp".utf8)
    let place = FileManager.default.temporaryDirectory
      .appending(path: "\(UUID().uuidString).\(isWave ? "wav" : isBoxed ? "m4a" : "mp3")")
    try data.write(to: place, options: .atomic)
    defer { try? FileManager.default.removeItem(at: place) }
    let file = try AVAudioFile(forReading: place)
    var isOver = false
    return try convert(from: file.processingFormat) { count in
      guard !isOver,
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count),
        (try? file.read(into: buffer, frameCount: count)) != nil, buffer.frameLength > 0
      else {
        isOver = true
        return nil
      }
      return buffer
    }
  }

  // MARK: Ogg and Opus

  /// Telegram's voice messages. macOS knows how Opus sounds, but not this wrapping, so it's taken off here.
  private static func opus(in data: Data) throws -> [Float] {
    var packets = packets(in: [UInt8](data))[...]
    guard let head = packets.popFirst(), head.count >= 19,
      head.starts(with: Array("OpusHead".utf8)),
      packets.popFirst()?.starts(with: Array("OpusTags".utf8)) == true
    else { throw Problem.unreadable }
    packets = packets.filter { !$0.isEmpty }[...]
    guard let first = packets.first, let frames = frames(in: first) else {
      throw Problem.unreadable
    }
    var description = AudioStreamBasicDescription(
      mSampleRate: 48_000, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
      mFramesPerPacket: UInt32(frames), mBytesPerFrame: 0,
      mChannelsPerFrame: UInt32(max(head[9], 1)), mBitsPerChannel: 0, mReserved: 0)
    guard let format = AVAudioFormat(streamDescription: &description) else {
      throw Problem.unreadable
    }
    let largest = packets.map(\.count).max() ?? 1
    let samples = try convert(from: format) { _ in
      guard let packet = packets.popFirst() else { return nil }
      let buffer = AVAudioCompressedBuffer(
        format: format, packetCapacity: 1, maximumPacketSize: largest)
      packet.withUnsafeBytes {
        buffer.data.copyMemory(from: $0.baseAddress!, byteCount: packet.count)
      }
      (buffer.byteLength, buffer.packetCount) = (UInt32(packet.count), 1)
      buffer.packetDescriptions?.pointee = AudioStreamPacketDescription(
        mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.count))
      return buffer
    }
    // The first bit is only there to get the decoder going.
    let skipped = (Int(head[10]) | Int(head[11]) << 8) / 3
    return Array(samples.dropFirst(min(skipped, samples.count)))
  }

  /// A stream of pages, each with a table of how long its pieces are. A piece of 255 goes on in the next one, also on the next page.
  static func packets(in bytes: [UInt8]) -> [[UInt8]] {
    var (packets, current, at) = ([[UInt8]](), [UInt8](), 0)
    while at + 27 <= bytes.count, bytes[at..<at + 4].elementsEqual("OggS".utf8) {
      let table = at + 27..<at + 27 + Int(bytes[at + 26])
      guard table.upperBound <= bytes.count else { break }
      var place = table.upperBound
      for length in bytes[table].map(Int.init) {
        guard place + length <= bytes.count else { return packets }
        current += bytes[place..<place + length]
        place += length
        if length < 255 {
          packets.append(current)
          current = []
        }
      }
      at = place
    }
    return packets
  }

  /// How long a packet sounds, at 48,000 a second. Its first byte says so.
  static func frames(in packet: [UInt8]) -> Int? {
    guard let first = packet.first else { return nil }
    let kind = Int(first >> 3)
    let one =
      switch kind {
      case 0..<12: [480, 960, 1920, 2880][kind % 4]
      case 12..<16: [480, 960][kind % 2]
      default: [120, 240, 480, 960][kind % 4]
      }
    switch first & 3 {
    case 0: return one
    case 1, 2: return one * 2
    default: return packet.count > 1 ? one * Int(packet[1] & 63) : nil
    }
  }

  // MARK: Converting

  private static func convert(
    from format: AVAudioFormat, _ next: (UInt32) -> AVAudioBuffer?
  ) throws -> [Float] {
    guard
      let wanted = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
      let converter = AVAudioConverter(from: format, to: wanted),
      let output = AVAudioPCMBuffer(pcmFormat: wanted, frameCapacity: 16_000)
    else { throw Problem.unreadable }
    var samples: [Float] = []
    while samples.count < most {
      var problem: NSError?
      let status = withoutActuallyEscaping(next) { next in
        converter.convert(to: output, error: &problem) { count, state in
          let buffer = next(count)
          state.pointee = buffer == nil ? .endOfStream : .haveData
          return buffer
        }
      }
      if let channel = output.floatChannelData?[0], output.frameLength > 0 {
        samples += UnsafeBufferPointer(start: channel, count: Int(output.frameLength))
      }
      guard status == .haveData else {
        if status == .error, samples.isEmpty { throw problem ?? Problem.unreadable }
        break
      }
    }
    return samples
  }
}
