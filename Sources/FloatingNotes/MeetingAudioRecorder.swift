import AVFoundation
import CoreMedia
import ScreenCaptureKit

/// Audio is mixed on one serial queue using the host timestamps supplied by both capture APIs.
final class MeetingAudioRecorder: NSObject, SCStreamOutput, SCStreamDelegate {
    static var now: TimeInterval { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
    static let sampleRate = 16000.0
    let queue = DispatchQueue(label: "Flono.meeting.audio")
    let liveChunks: AsyncStream<AVAudioPCMBuffer>
    private let liveContinuation: AsyncStream<AVAudioPCMBuffer>.Continuation
    private let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
    private var origin: TimeInterval?
    // Line marks and mixed samples share the first audio packet as time zero.
    var elapsed: TimeInterval {
        queue.sync { origin.map { max(0, Self.now - $0) } ?? 0 }
    }

    private let live: Bool
    private var file: AVAudioFile?
    private var failure: Error?
    private var microphoneConverter: AVAudioConverter?
    private var computerConverter: AVAudioConverter?
    private var pending: [Float] = []
    private var written = 0
    private var newest = 0
    private var liveSamples: [Float] = []

    init(url: URL, live: Bool = false) throws {
        self.live = live
        file = try AVAudioFile(forWriting: url, settings: format.settings)
        (liveChunks, liveContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(20))
        super.init()
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { self.failure = error }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid,
              let description = CMSampleBufferGetFormatDescription(sampleBuffer),
              let streamDescription = CMAudioFormatDescriptionGetStreamBasicDescription(description),
              let inputFormat = AVAudioFormat(streamDescription: streamDescription),
              let buffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(sampleBuffer.numSamples)) else { return }
        buffer.frameLength = buffer.frameCapacity
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sampleBuffer, at: 0, frameCount: Int32(buffer.frameLength), into: buffer.mutableAudioBufferList) == noErr else {
            failure = MeetingEngineError.invalidAudio
            return
        }
        append(buffer, at: sampleBuffer.presentationTimeStamp.seconds, microphone: false)
    }

    func append(_ input: AVAudioPCMBuffer, at timestamp: TimeInterval, microphone: Bool) {
        guard file != nil, failure == nil, input.frameLength > 0 else { return }
        var converter = microphone ? microphoneConverter : computerConverter
        if converter?.inputFormat != input.format {
            converter = AVAudioConverter(from: input.format, to: format)
            converter?.primeMethod = .none
            if microphone { microphoneConverter = converter } else { computerConverter = converter }
        }
        let capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * format.sampleRate / input.format.sampleRate))
        guard let converter, let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            failure = MeetingEngineError.invalidAudio
            return
        }
        var supplied = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return input
        }
        if let error {
            failure = error
            return
        }
        guard let data = output.floatChannelData?.pointee, output.frameLength > 0 else { return }
        let safeTime = timestamp.isFinite && abs(timestamp - Self.now) < 10 ? timestamp : Self.now
        if origin == nil { origin = safeTime }
        let start = max(0, Int(((safeTime - (origin ?? safeTime)) * format.sampleRate).rounded()))
        mix(Array(UnsafeBufferPointer(start: data, count: Int(output.frameLength))), at: start)
    }

    // Retain a second of pending samples so the two capture callbacks can arrive out of order.
    func mix(_ samples: [Float], at start: Int) {
        let end = start + samples.count
        guard end > written else { return }
        newest = max(newest, end)
        // Write long gaps in bounded blocks rather than allocating the whole gap.
        while start - written > Int(Self.sampleRate * 2) {
            flush(count: Int(Self.sampleRate))
            if failure != nil { return }
        }
        let required = end - written
        if required > pending.count {
            pending.append(contentsOf: repeatElement(0, count: required - pending.count))
        }
        for index in max(start, written)..<end {
            pending[index - written] += samples[index - start]
        }
        let available = newest - written - Int(Self.sampleRate)
        if available > 0 { flush(count: available) }
    }

    private func flush(count: Int) {
        guard count > 0, let file, failure == nil,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let data = buffer.floatChannelData?.pointee else { return }
        buffer.frameLength = buffer.frameCapacity
        for index in 0..<count {
            data[index] = index < pending.count ? max(-1, min(1, pending[index])) : 0
        }
        do {
            try file.write(from: buffer)
        } catch {
            failure = error
            return
        }
        pending.removeFirst(min(count, pending.count))
        written += count
        guard live else { return }
        liveSamples.append(contentsOf: UnsafeBufferPointer(start: data, count: count))
        let chunkLength = Int(Self.sampleRate / 4)
        if liveSamples.count >= chunkLength,
           let chunk = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(liveSamples.count)),
           let target = chunk.floatChannelData?.pointee {
            chunk.frameLength = chunk.frameCapacity
            liveSamples.withUnsafeBufferPointer { pointer in
                if let source = pointer.baseAddress { target.update(from: source, count: pointer.count) }
            }
            liveContinuation.yield(chunk)
            liveSamples.removeAll(keepingCapacity: true)
        }
    }

    func finish() throws {
        try queue.sync {
            defer {
                file = nil
                liveContinuation.finish()
            }
            let captureFailure = failure
            failure = nil
            flush(count: pending.count)
            if let failure = failure ?? captureFailure { throw failure }
        }
    }
}
