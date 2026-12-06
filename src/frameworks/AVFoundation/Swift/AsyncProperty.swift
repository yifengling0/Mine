// SPDX-License-Identifier: MIT
// Public AVFoundation async property ABI over the ordinary ObjC loading protocol.
@_exported import AVFoundation // Clang module
import Foundation
import CoreMedia
import CoreGraphics
import _Concurrency

@available(macOS 12.0, *)
public class AVAnyAsyncProperty: CustomStringConvertible {
    fileprivate let key: String

    fileprivate init(key: String) {
        self.key = key
    }

    public var description: String { key }
}

@available(macOS 12.0, *)
public class AVPartialAsyncProperty<Root>: AVAnyAsyncProperty {
    public final var backDeployedKey: String { key }
}

@available(macOS 12.0, *)
public final class AVAsyncProperty<Root, Value>: AVPartialAsyncProperty<Root> {
    fileprivate let read: (Root) -> Value

    fileprivate init(key: String, read: @escaping (Root) -> Value) {
        self.read = read
        super.init(key: key)
    }

    public enum Status: CustomStringConvertible {
        case notYetLoaded
        case loading
        case loaded(Value)
        case failed(NSError)

        public var description: String {
            switch self {
            case .notYetLoaded: return "notYetLoaded"
            case .loading: return "loading"
            case .loaded(let value): return "loaded(\(value))"
            case .failed(let error): return "failed(\(error.localizedDescription))"
            }
        }
    }
}

@available(macOS 12.0, *)
extension AVPartialAsyncProperty where Root: AVAsset {
    public static var duration: AVAsyncProperty<Root, CMTime> {
        AVAsyncProperty(key: "duration", read: { $0.duration })
    }

    public static var tracks: AVAsyncProperty<Root, [AVAssetTrack]> {
        AVAsyncProperty(key: "tracks") { [AVAssetTrack]._unconditionallyBridgeFromObjectiveC($0.tracks) }
    }
}

@available(macOS 12.0, *)
extension AVPartialAsyncProperty where Root: AVAssetTrack {
    public static var naturalSize: AVAsyncProperty<Root, CGSize> {
        AVAsyncProperty(key: "naturalSize", read: { $0.naturalSize })
    }

    public static var preferredTransform: AVAsyncProperty<Root, CGAffineTransform> {
        AVAsyncProperty(key: "preferredTransform", read: { $0.preferredTransform })
    }

    public static var nominalFrameRate: AVAsyncProperty<Root, Float> {
        AVAsyncProperty(key: "nominalFrameRate", read: { $0.nominalFrameRate })
    }

    public static var estimatedDataRate: AVAsyncProperty<Root, Float> {
        AVAsyncProperty(key: "estimatedDataRate", read: { $0.estimatedDataRate })
    }

    public static var timeRange: AVAsyncProperty<Root, CMTimeRange> {
        AVAsyncProperty(key: "timeRange", read: { $0.timeRange })
    }
}

@available(macOS 12.0, *)
extension AVAsynchronousKeyValueLoading {
    public func status<T>(of property: AVAsyncProperty<Self, T>) -> AVAsyncProperty<Self, T>.Status {
        var error: NSError?
        switch statusOfValue(forKey: property.backDeployedKey, error: &error) {
        case .unknown: return .notYetLoaded
        case .loading: return .loading
        case .loaded: return .loaded(property.read(self))
        case .cancelled:
            return .failed(error ?? assetStatusError(-11847, "Asset property loading was cancelled."))
        case .failed:
            return .failed(error ?? assetStatusError(-11800, "Asset property loading failed."))
        @unknown default:
            return .failed(assetStatusError(-11800, "Unknown asset property load status."))
        }
    }

    public func value<T>(of property: AVAsyncProperty<Self, T>) throws -> T {
        switch status(of: property) {
        case .loaded(let value): return value
        case .failed(let error): throw convertAssetNSError(error)
        case .notYetLoaded, .loading:
            throw convertAssetNSError(assetStatusError(-11800, "The asset property is not loaded."))
        }
    }

    public func load<T>(
        _ property: AVAsyncProperty<Self, T>,
        isolation: isolated (any Actor)? = #isolation
    ) async throws -> T {
        await waitForAssetProperties([property.backDeployedKey], isolation: isolation)
        return try value(of: property)
    }

    public func load<A, B, each C>(
        _ first: AVAsyncProperty<Self, A>,
        _ second: AVAsyncProperty<Self, B>,
        _ properties: repeat AVAsyncProperty<Self, each C>,
        isolation: isolated (any Actor)? = #isolation
    ) async throws -> (A, B, repeat each C) {
        var keys = [first.backDeployedKey, second.backDeployedKey]
        for property in repeat each properties {
            keys.append(property.backDeployedKey)
        }
        await waitForAssetProperties(keys, isolation: isolation)
        return (try value(of: first), try value(of: second), repeat try value(of: each properties))
    }

    private func waitForAssetProperties(_ keys: [String], isolation: isolated (any Actor)?) async {
        await withCheckedContinuation(isolation: isolation) { (continuation: CheckedContinuation<Void, Never>) in
            loadValuesAsynchronously(forKeys: keys._bridgeToObjectiveC()) {
                continuation.resume()
            }
        }
    }
}

private func assetStatusError(_ code: Int, _ reason: String) -> NSError {
    let info = NSDictionary(object: reason as NSString, forKey: NSLocalizedDescriptionKey as NSString)
    return NSError(domain: "AVFoundationErrorDomain", code: code, userInfo: info)
}

// This compiler imports the ObjC Foundation declarations while building the
// underlying-module overlay. Invoke the existing normal Swift Foundation
// conversion with its Swift calling convention and preserve the NSError.
@_silgen_name("$s10Foundation22_convertNSErrorToErrorys0E0_pSo0C0CSgF")
private func convertAssetNSError(_ error: NSError?) -> any Error
