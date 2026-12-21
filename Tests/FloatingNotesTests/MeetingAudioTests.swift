import AVFoundation
import XCTest
@testable import FloatingNotes

final class MeetingAudioTests: XCTestCase {
    func testMixedAudioUsesSharedTimelineAndClipsOverlappingInputs() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let recorder = try MeetingAudioRecorder(url: url)
        recorder.queue.sync {
            recorder.mix([0.5, 0.8, 0.3], at: 2)
            recorder.mix([0.25, 0.7, 0.8], at: 1)
        }
        try recorder.finish()
        let audio = try AVAudioFile(forReading: url)
        XCTAssertEqual(audio.length, 5)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 5))
        try audio.read(into: buffer)
        let samples = try XCTUnwrap(buffer.floatChannelData?.pointee)
        for (index, expected) in [Float(0), 0.25, 1, 1, 0.3].enumerated() {
            XCTAssertEqual(samples[index], expected, accuracy: 0.001)
        }
    }

    func testMixerPreservesSilenceBetweenDistantAudioPackets() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let recorder = try MeetingAudioRecorder(url: url)
        recorder.queue.sync {
            recorder.mix([0.25], at: 0)
            recorder.mix([0.5], at: 48000)
        }
        try recorder.finish()
        let audio = try AVAudioFile(forReading: url)
        XCTAssertEqual(audio.length, 48001)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 48001))
        try audio.read(into: buffer)
        let samples = try XCTUnwrap(buffer.floatChannelData?.pointee)
        XCTAssertEqual(samples[0], 0.25, accuracy: 0.001)
        audio.framePosition = 47999
        try audio.read(into: buffer, frameCount: 2)
        XCTAssertEqual(buffer.frameLength, 2)
        XCTAssertEqual(samples[0], 0, accuracy: 0.001)
        XCTAssertEqual(samples[1], 0.5, accuracy: 0.001)
    }

    func testConvertsSyntheticMicrophonePCMToRecordingFormat() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let recorder = try MeetingAudioRecorder(url: url)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800))
        input.frameLength = input.frameCapacity
        let data = try XCTUnwrap(input.floatChannelData?.pointee)
        for index in 0..<Int(input.frameLength) { data[index] = 0.25 }
        XCTAssertEqual(recorder.elapsed, 0)
        let firstPacket = MeetingAudioRecorder.now - 2
        recorder.queue.sync {
            recorder.append(input, at: firstPacket, microphone: true)
        }
        XCTAssertGreaterThanOrEqual(recorder.elapsed, 2)
        XCTAssertLessThanOrEqual(recorder.elapsed, MeetingAudioRecorder.now - firstPacket + 0.01)
        try recorder.finish()
        let audio = try AVAudioFile(forReading: url)
        XCTAssertEqual(audio.processingFormat.sampleRate, 16000)
        XCTAssertEqual(audio.processingFormat.channelCount, 1)
        XCTAssertGreaterThan(audio.length, 1400)
        XCTAssertLessThanOrEqual(audio.length, 1600)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 1600))
        try audio.read(into: buffer)
        let samples = try XCTUnwrap(buffer.floatChannelData?.pointee)
        XCTAssertEqual(samples[500], 0.25, accuracy: 0.02)
    }
}
