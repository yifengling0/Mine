// SPDX-License-Identifier: MIT
import AVFoundation
import CoreMedia
import Darwin
import Foundation
import _Concurrency

@main
struct Probe {
    static func trackLoadFails(_ asset: AVAsset, property: AVAsyncProperty<AVAsset, [AVAssetTrack]>) async -> Bool {
        do {
            _ = try await asset.load(property)
            return false
        } catch {
            guard let underlying = error._getEmbeddedNSError() as? NSError else { return false }
            return underlying.code == -11800 && underlying.domain == "AVFoundationErrorDomain"
        }
    }

    static func main() async throws {
        let media = URL(fileURLWithPath: CommandLine.arguments[1])
        let asset: AVAsset = AVURLAsset(url: media._bridgeToObjectiveC(), options: nil)!
        let tracksProperty: AVAsyncProperty<AVAsset, [AVAssetTrack]> = .tracks
        guard case .notYetLoaded = asset.status(of: tracksProperty) else {
            fatalError("Track status did not start unloaded")
        }
        let (duration, tracks) = try await asset.load(.duration, tracksProperty)
        precondition(abs(duration.seconds - 1.2) < 0.000001)
        precondition(tracks.count == 2 && Set(tracks.map(\.trackID)).count == 2)
        let kinds = Set(tracks.compactMap(\.mediaType))
        precondition(kinds == ["vide", "soun"])
        let video = tracks.first { $0.mediaType == "vide" }!
        let (size, transform, rate, range) = try await video.load(
            .naturalSize, .preferredTransform, .nominalFrameRate, .timeRange)
        print("Track metadata \(size.width)×\(size.height), \(rate) fps, \(range.duration.seconds)s, matrix \(transform.a),\(transform.b),\(transform.c),\(transform.d),\(transform.tx),\(transform.ty)")
        fflush(nil)
        precondition(size.width == 160 && size.height == 90 && rate == 10)
        precondition(transform.a == 0 && transform.b == 1 && transform.c == -1 &&
                     transform.d == 0 && transform.tx == 90 && transform.ty == 0)
        precondition(range.duration == duration)
        guard case .loaded(let cached) = asset.status(of: tracksProperty) else {
            fatalError("Track status did not become loaded")
        }
        precondition(cached.first === tracks.first && cached.last === tracks.last)
        let (firstTime, repeated, lastTime) = try await asset.load(.duration, tracksProperty, .duration)
        precondition(firstTime == duration && lastTime == duration && repeated.first === tracks.first)

        let missingPath = CommandLine.arguments[2]
        let missing = URL(fileURLWithPath: missingPath)
        let removed: AVAsset = AVURLAsset(url: missing._bridgeToObjectiveC(), options: nil)!
        precondition(missingPath.withCString { unlink($0) } == 0)
        async let firstFailure = trackLoadFails(removed, property: tracksProperty)
        async let secondFailure = trackLoadFails(removed, property: tracksProperty)
        let (firstFailed, secondFailed) = await (firstFailure, secondFailure)
        precondition(firstFailed && secondFailed)
        guard case .failed(let failure) = removed.status(of: tracksProperty) else {
            fatalError("Missing media never reported a track failure")
        }
        precondition(failure.code == -11800)
        print("Swift AVFoundation batch loaded duration and two real media tracks")
    }
}
