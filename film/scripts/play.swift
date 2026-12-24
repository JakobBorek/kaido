// Plays notes on the instruments every Mac has (recordings of real ones) into sound files. Nothing comes out of the loudspeaker.
//   swift film/scripts/play.swift NOTES.json OUT_DIR
// NOTES.json: {"seconds": 53, "parts": [{"name": "keys", "program": 4, "drums": false, "notes": [[at, seconds, pitch, loudness], …]}]}
import AVFAudio

struct Part: Decodable { var name: String; var program: UInt8; var drums: Bool; var notes: [[Double]] }
struct Score: Decodable { var seconds: Double; var parts: [Part] }

let score = try JSONDecoder().decode(Score.self, from: Data(contentsOf: URL(filePath: CommandLine.arguments[1])))
let folder = URL(filePath: CommandLine.arguments[2], directoryHint: .isDirectory)
let bank = URL(filePath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
let rate = 48_000.0
let step = 48  // One thousandth of a second.

for part in score.parts {
  let engine = AVAudioEngine()
  let sampler = AVAudioUnitSampler()
  let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
  engine.attach(sampler)
  engine.connect(sampler, to: engine.mainMixerNode, format: format)
  try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
  try engine.start()
  try sampler.loadSoundBankInstrument(
    at: bank, program: part.program,
    bankMSB: UInt8(part.drums ? kAUSampler_DefaultPercussionBankMSB : kAUSampler_DefaultMelodicBankMSB),
    bankLSB: UInt8(kAUSampler_DefaultBankLSB))
  // No built-in room and no chorus.
  sampler.sendController(91, withValue: 0, onChannel: 0)
  sampler.sendController(93, withValue: 0, onChannel: 0)
  var events: [(at: Int, isOn: Bool, pitch: UInt8, loudness: UInt8)] = []
  for note in part.notes {
    let (pitch, loudness) = (UInt8(note[2]), UInt8(min(127, max(1, note[3]))))
    events.append((Int(note[0] * rate) / step, true, pitch, loudness))
    events.append((Int((note[0] + note[1]) * rate) / step, false, pitch, 0))
  }
  events.sort { ($0.at, $0.isOn ? 1 : 0) < ($1.at, $1.isOn ? 1 : 0) }
  let file = try AVAudioFile(
    forWriting: folder.appending(path: "\(part.name).wav"),
    settings: [
      AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32,
      AVLinearPCMIsFloatKey: true,
    ])
  let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096)!
  let end = Int(score.seconds * rate) / step
  var (now, next) = (0, 0)
  while now < end {
    while next < events.count, events[next].at <= now {
      let event = events[next]
      if event.isOn { sampler.startNote(event.pitch, withVelocity: event.loudness, onChannel: 0) } else { sampler.stopNote(event.pitch, onChannel: 0) }
      next += 1
    }
    let until = min(end, now + 4096 / step, next < events.count ? max(now + 1, events[next].at) : end)
    guard try engine.renderOffline(AVAudioFrameCount((until - now) * step), to: buffer) == .success else { fatalError("no sound") }
    try file.write(from: buffer)
    now = until
  }
  engine.stop()
  print("\(part.name): \(part.notes.count) notes")
}
