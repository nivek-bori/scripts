// Checks a movie the camera's --write-test made: one H.264 video track, no audio, 2.5–3.5 s long.
//   swift action_require_progress_proof/tests/camera_movie.swift <movie.mov>
import AVFoundation
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("camera_movie: \(message)\n".utf8))
    exit(1)
}

guard CommandLine.arguments.count == 2 else { fail("usage: camera_movie.swift <movie.mov>") }
let asset = AVURLAsset(url: URL(fileURLWithPath: CommandLine.arguments[1]))

do {
    let video = try await asset.loadTracks(withMediaType: .video)
    let audio = try await asset.loadTracks(withMediaType: .audio)
    guard video.count == 1 else { fail("expected one video track, found \(video.count)") }
    guard audio.isEmpty else { fail("expected no audio track, found \(audio.count)") }

    let descriptions = try await video[0].load(.formatDescriptions)
    let codecs = descriptions.map { CMFormatDescriptionGetMediaSubType($0) }
    guard codecs == [kCMVideoCodecType_H264] else { fail("expected H.264, found \(codecs)") }

    let size = try await video[0].load(.naturalSize)
    guard size == CGSize(width: 640, height: 360) else { fail("expected 640×360, found \(size)") }

    let seconds = try await asset.load(.duration).seconds
    guard seconds >= 2.5 && seconds <= 3.5 else { fail("expected 2.5–3.5 s, found \(seconds) s") }
    print(String(format: "camera_movie: one H.264 640×360 track, no audio, %.2f s", seconds))
} catch {
    fail("couldn’t read the movie: \(error)")
}
