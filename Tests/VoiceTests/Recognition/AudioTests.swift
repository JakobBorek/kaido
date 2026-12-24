import AVFoundation
import Testing
import WingsuitMocks
import WingsuitCore
@testable import Voice

@Test func convertAfterDeviceChange() throws {
  for rate in [48000.0, 44100, 16000, 24000] {
    let input = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
    let converter = try PCMConverter(from: input, to: PCMConverter.mono())
    let buffer = try #require(
      AVAudioPCMBuffer(pcmFormat: input, frameCapacity: UInt32(rate * 0.02)))
    buffer.frameLength = buffer.frameCapacity
    let samples = try #require(buffer.floatChannelData)
    for c in 0..<2 {
      for i in 0..<Int(buffer.frameLength) { samples[c][i] = 0.25 }
    }
    let time = MonotonicTime.now()
    let chunk = try converter.chunk(buffer, at: time)
    #expect(abs(chunk.samples.count - 320) <= 32)
    #expect(abs(chunk.rms - 0.25) < 0.02)
    #expect(chunk.startedAt == time)
  }
}

/// With voice processing a MacBook's microphone has nine unnamed channels and the voice in the first. The
/// app mixed them down, heard nothing but silence, and no test noticed.
@Test(arguments: [3, 4, 9]) func aMicrophoneWithManyChannelsIsHeard(_ channels: Int) throws {
  let layout = try #require(
    AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels)))
  let input = AVAudioFormat(
    commonFormat: .pcmFormatFloat32, sampleRate: 48_000, interleaved: false, channelLayout: layout)
  let converter = try PCMConverter(from: input, to: PCMConverter.mono())
  let buffer = try #require(AVAudioPCMBuffer(pcmFormat: input, frameCapacity: 4800))
  buffer.frameLength = buffer.frameCapacity
  let samples = try #require(buffer.floatChannelData)
  for channel in 0..<channels {
    for index in 0..<4800 {
      samples[channel][index] = channel == 0 ? Float(sin(Double(index) * 0.05)) * 0.5 : 0
    }
  }
  let chunk = try converter.chunk(buffer, at: .now())
  #expect(abs(chunk.rms - 0.354) < 0.03, "as loud as it came in")
}

@Test(.timeLimit(.minutes(1))) func routeRecoveryPreservesSubscription() async throws {
  let changes = Locked<(@Sendable () -> Void)?>(nil)
  let attempts = Locked(0)
  let source = MicrophoneSource(retry: [0, 0, 0]) { sink, changed in
    let attempt = attempts.update {
      $0 += 1; return $0
    }
    guard attempt != 2 else { throw VoiceError.noInputDevice }
    changes.value = changed
    sink.yield(.init(samples: [Float(attempt) / 10], startedAt: .now()))
  }
  var stream = try await source.start().makeAsyncIterator()
  #expect(await stream.next()?.samples == [0.1])
  let original = try #require(changes.value)
  original()
  #expect(await stream.next()?.samples == [0.3])
  original()
  await source.stop()
  #expect(await stream.next() == nil)
  #expect(attempts.value == 3)
}

@Test(.timeLimit(.minutes(1))) func deviceLossFinishesStream() async throws {
  let attempts = Locked(0)
  let source = MicrophoneSource(retry: [0, 0]) { _, changed in
    if attempts.update({
      $0 += 1; return $0
    }) == 1 {
      changed()
    } else {
      throw VoiceError.noInputDevice
    }
  }
  var stream = try await source.start().makeAsyncIterator()
  #expect(await stream.next() == nil)
  #expect(attempts.value == 3)
}
