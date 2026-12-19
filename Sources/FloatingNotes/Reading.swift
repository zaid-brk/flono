import Foundation
import Vision

/// The words in a picture, one line each, read on this Mac. Empty without any, and nothing if reading failed.
func words(in picture: Data) -> String? {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.automaticallyDetectsLanguage = true
    guard (try? VNImageRequestHandler(data: picture).perform([request])) != nil else { return nil }
    // Patterns in photos look a little like letters. Those guesses have a low confidence.
    let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first }.filter { $0.confidence >= 0.3 }
    return String(lines.map(\.string).joined(separator: "\n").prefix(20_000))
}
