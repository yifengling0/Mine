// SPDX-License-Identifier: MIT
import Observation
import RegexBuilder
import Foundation
import Darwin
import Combine
#if MINE_DISPATCH_SCHEDULER
import Dispatch
#endif

@Observable
final class Reading {
    var value = 17
    var unrelated = 23
    @ObservationIgnored var cached = 29
}

final class Notifications: @unchecked Sendable {
    var values: [Int] = []
}

struct CheckFailure: Error {
    let detail: String
}

func expect(_ condition: Bool, _ detail: String) throws {
    guard condition else { throw CheckFailure(detail: detail) }
}

func checkDarwinCompatibility() throws {
    Darwin.errno = 71
    try expect(Darwin.errno == 71 && __error().pointee == 71, "Darwin Swift errno is shared with C")
    try expect(POSIXErrorCode.EOPNOTSUPP.rawValue == 102 && POSIXErrorCode.ELAST.rawValue == 107,
               "Darwin POSIX error constants")
    let value = Duration.seconds(2) + .milliseconds(125)
    try expect(Duration(Darwin.timespec(value)) == value && Duration(Darwin.timeval(value)) == value,
               "Darwin time conversion")
    try expect(Darwin.SIG_DFL == nil && unsafeBitCast(Darwin.SIG_IGN, to: UInt.self) == 1,
               "Darwin signal sentinel")
    var bytes = [CChar](repeating: 0, count: 16)
    let length = bytes.withUnsafeMutableBufferPointer { buffer in
        "%d".withCString { format in
            Darwin.snprintf(ptr: buffer.baseAddress!, buffer.count, format, 42 as Int32)
        }
    }
    try expect(length == 2 && bytes[0] == 52 && bytes[1] == 50 && bytes[2] == 0,
               "Darwin Swift variadic formatting")
    try expect(Darwin.hypot(Float(3), Float(4)) == 5 && Darwin.cos(Double(0)) == 1,
               "Darwin Swift math")
}

func checkNotificationCenter() async throws {
    let center = NSNotificationCenter()!
    let name = NSNotification.Name(rawValue: "MineNotificationCenterProbe")
    let sender = NSObject()!
    let other = NSObject()!
    var delivered: [Int] = []
    let token = center.publisher(for: name, object: sender).sink { note in
        if let value = note.userInfo?["test"] as? Int { delivered.append(value) }
    }
    func post(_ value: Int, from source: NSObject) {
        center.post(Notification(name: name, object: source, userInfo: ["test": value])._bridgeToObjectiveC())
    }
    post(1, from: other)
    post(2, from: sender)
    token.cancel()
    post(3, from: sender)
    try expect(delivered == [2], "Combine notification filtering and cancellation")

    let iterator = center.notifications(named: name).makeAsyncIterator()
    post(4, from: sender)
    post(5, from: sender)
    let first = await iterator.next()
    let second = await iterator.next()
    try expect(first?.userInfo?["test"] as? Int == 4 && second?.userInfo?["test"] as? Int == 5,
               "notification sequence preserves ordering and payload")
    let pending = Task { await iterator.next() }
    pending.cancel()
    let afterCancellation = await pending.value
    try expect(afterCancellation == nil, "notification sequence cancels a pending read")
}

func checkObservation() throws {
    let reading = Reading()
    let other = Reading()
    let changes = Notifications()
    let initial = withObservationTracking { reading.value + reading.cached } onChange: {
        changes.values.append(reading.value)
    }
    try expect(initial == 46, "wrong value from the tracking body")
    reading.unrelated += 1
    reading.cached += 1
    other.value += 1
    try expect(changes.values.isEmpty, "unrelated access triggered a notification")
    reading.value = 42
    reading.value = 44
    try expect(changes.values == [17], "tracked property did not notify once before setting")

    let combined = withObservationTracking { reading.value + other.value } onChange: {
        changes.values.append(other.value)
    }
    try expect(combined == 62, "wrong value from tracking two instances")
    other.value = 101
    reading.value += 1
    try expect(changes.values == [17, 18], "observing two instances did not notify once")
}

private extension _KeyValueCodingAndObserving {
    @_silgen_name("$s10Foundation27_KeyValueCodingAndObservingPAAE010willChangeC03forys0B4PathCyxqd__G_tlF")
    func legacyWillChange<Value>(for keyPath: KeyPath<Self, Value>)

    @_silgen_name("$s10Foundation27_KeyValueCodingAndObservingPAAE09didChangeC03forys0B4PathCyxqd__G_tlF")
    func legacyDidChange<Value>(for keyPath: KeyPath<Self, Value>)
}

private final class ManualChanges: NSObject {
    private var countValue = 1
    private var orderedValues = ["first"]
    private let memberValues = NSMutableSet()!

    @objc dynamic var count: Int { countValue }
    @objc dynamic var ordered: [String] { orderedValues }
    @objc dynamic var members: NSObject { memberValues }

    func edit() {
        willChangeValue(for: \ManualChanges.count)
        countValue = 2
        didChangeValue(for: \ManualChanges.count)

        legacyWillChange(for: \ManualChanges.count)
        countValue = 3
        legacyDidChange(for: \ManualChanges.count)

        let index = IndexSet(integer: 1)
        willChange(.insertion, valuesAt: index, for: \ManualChanges.ordered)
        orderedValues.append("second")
        didChange(.insertion, valuesAt: index, for: \ManualChanges.ordered)

        let value = "member"._bridgeToObjectiveC()
        let mutation = NSKeyValueSetMutationKind(rawValue: 1)!
        let inserted: Set<NSObject> = [value]
        willChangeValue(for: \ManualChanges.members, withSetMutation: mutation, using: inserted)
        memberValues.add(value)
        didChangeValue(for: \ManualChanges.members, withSetMutation: mutation, using: inserted)
    }
}

func checkManualKeyValueChanges() throws {
    let model = ManualChanges()!
    var counts: [NSKeyValueObservedChange<Int>] = []
    var ordered: [NSKeyValueObservedChange<[String]>] = []
    var members: [NSKeyValueObservedChange<NSObject>] = []
    let countToken = model.observe(\ManualChanges.count, options: [.old, .new, .prior]) { _, change in
        counts.append(change)
    }
    let orderedToken = model.observe(\ManualChanges.ordered, options: [.old, .new]) { _, change in
        ordered.append(change)
    }
    let membersToken = model.observe(\ManualChanges.members, options: [.old, .new]) { _, change in
        members.append(change)
    }
    withExtendedLifetime((countToken, orderedToken, membersToken)) { model.edit() }
    try expect(counts.count == 4 && counts[0].isPrior && counts[0].oldValue == 1 &&
               !counts[1].isPrior && counts[1].newValue == 2 && counts[2].isPrior &&
               counts[2].oldValue == 2 && counts[3].newValue == 3,
               "manual scalar key-value observation through macOS and legacy Mine entry points")
    try expect(ordered.count == 1 && ordered[0].kind == .insertion &&
               ordered[0].indexes == IndexSet(integer: 1) && ordered[0].newValue == ["second"],
               "manual indexed key-value observation")
    let inserted = members.first?.newValue as? NSSet
    try expect(members.count == 1 && members[0].kind == .insertion && inserted?.count == 1,
               "manual set key-value observation")
}

func checkDictionaryIteration() throws {
    let existing = ["first": 11, "second": 22, "third": 33]
    let dictionary = NSMutableDictionary(dictionary: existing._bridgeToObjectiveC())!
    let iterator = dictionary.makeIterator()
    let copy = iterator
    dictionary.removeAllObjects()
    var results: [String: Int] = [:]
    while let element = copy.next() {
        guard let key = element.key as? String, let value = element.value as? Int else {
            throw CheckFailure(detail: "dictionary iterator must bridge keys and values")
        }
        try expect(results.updateValue(value, forKey: key) == nil, "dictionary key visited twice")
    }
    try expect(results == existing && iterator.next() == nil && dictionary.makeIterator().next() == nil,
               "dictionary iterator shares its position and retains a snapshot")
    let immutable = existing._bridgeToObjectiveC()
    try expect(immutable.underestimatedCount == existing.count && Array(immutable).count == existing.count,
               "NSDictionary Sequence conformance visits each entry")
}

func checkSecureCollections() throws {
    func archive(_ object: Any, key: String = NSKeyedArchiveRootObjectKey) -> Data {
        let encoder = NSKeyedArchiver(requiringSecureCoding: true)!
        encoder.encode(object, forKey: key)
        encoder.finishEncoding()
        return Data._unconditionallyBridgeFromObjectiveC(encoder.encodedData)
    }

    let strings = ["first", "second"]
    let array = archive(strings)
    let decoded = try NSKeyedUnarchiver.unarchivedArrayOfObjects(ofClass: NSString.self, from: array)
    try expect(decoded?.map(String.init) == strings, "secure array retains elements and ordering")
    let empty = try NSKeyedUnarchiver.unarchivedArrayOfObjects(ofClasses: [], from: archive([String]()))
    try expect(empty?.isEmpty == true, "secure decoding accepts an empty array")
    let nested = archive([["inside"]])
    try expect((try? NSKeyedUnarchiver.unarchivedArrayOfObjects(ofClasses: [NSString.self], from: nested)) == nil,
               "a permitted container does not implicitly permit nested elements")
    let named = try NSKeyedUnarchiver(forReadingFrom: archive(strings, key: "names")._bridgeToObjectiveC())
    try expect(named.decodeArrayOfObjects(ofClass: NSString.self, forKey: "names")?.map(String.init) == strings &&
               named.decodeArrayOfObjects(ofClass: NSString.self, forKey: "missing") == nil && named.error == nil,
               "keyed arrays distinguish present and missing keys")
    named.finishDecoding()

    let stringEncoder = NSKeyedArchiver(requiringSecureCoding: true)!
    "direct NSString coding"._bridgeToObjectiveC().encode(with: stringEncoder)
    stringEncoder.finishEncoding()
    let stringDecoder = try NSKeyedUnarchiver(forReadingFrom: stringEncoder.encodedData!)
    try expect(NSString(coder: stringDecoder).map(String.init) == "direct NSString coding",
               "NSString's keyed coding entry points preserve contents")
    stringDecoder.finishDecoding()

    let dictionary = archive(["answer": 42])
    let valid = try NSKeyedUnarchiver.unarchivedDictionary(ofKeyClass: NSString.self, objectClass: NSNumber.self,
                                                          from: dictionary)
    try expect(valid?["answer"._bridgeToObjectiveC()]?.intValue == 42, "secure dictionary returns typed entries")
    let mismatched = archive([42: "answer"])
    try expect((try? NSKeyedUnarchiver.unarchivedDictionary(keysOfClasses: [NSString.self],
                objectsOfClasses: [NSNumber.self], from: mismatched)) == nil,
               "secure dictionary rejects swapped key and value classes")
    let keyedMismatch = try NSKeyedUnarchiver(forReadingFrom: archive([42: "answer"], key: "entries")._bridgeToObjectiveC())
    try expect(keyedMismatch.decodeDictionary(withKeyClass: NSString.self, objectClass: NSNumber.self,
                                               forKey: "entries") == nil && keyedMismatch.error != nil,
               "keyed dictionary reports rejected entry classes")
}

func checkStringTextOperations() throws {
    let string = "prefix👩🏽‍💻\r\nCafé\u{2028}尾"
    let slice = string.dropFirst(6)
    var lines: [String] = []
    slice.enumerateLines { line, stop in
        lines.append(line)
        stop = lines.count == 2
    }
    try expect(lines == ["👩🏽‍💻", "Café"], "line enumeration or stop flag")

    var textRanges: [String] = []
    var enclosingRanges: [String] = []
    slice.enumerateSubstrings(in: slice.startIndex..<slice.endIndex, options: .init(rawValue: 256 | 512)) {
        text, range, enclosing, _ in
        if text != nil { textRanges.append("unexpected substring") }
        textRanges.append(String(slice[range]))
        enclosingRanges.append(String(slice[enclosing]))
    }
    try expect(textRanges == ["尾", "Café", "👩🏽‍💻"], "reverse UTF-16 ranges in a substring")
    try expect(enclosingRanges == ["尾", "Café\u{2028}", "👩🏽‍💻\r\n"], "line terminators in enclosing ranges")
    var first = slice.endIndex
    var end = slice.startIndex
    var contentsEnd = slice.startIndex
    let within = slice.index(after: slice.startIndex)
    slice.getLineStart(&first, end: &end, contentsEnd: &contentsEnd, for: within..<within)
    try expect(slice[first..<contentsEnd] == "👩🏽‍💻" && slice[first..<end] == "👩🏽‍💻\r\n",
               "CRLF text boundaries")
    try expect(slice.lineRange(for: within..<within) == first..<end, "line range agrees with line bounds")
    let text = "Café"
    try expect(text.decomposedStringWithCanonicalMapping.utf16.count == 5 &&
               text.precomposedStringWithCanonicalMapping.utf16.count == 4, "normalization forms")
    try expect(text.localizedCaseInsensitiveCompare("CAFÉ") == .orderedSame, "localized case comparison")
    let foldOptions = String.CompareOptions(rawValue: 1 | 128 | 256)
    try expect("Ｃafé Straße ①".folding(options: foldOptions, locale: nil) == "cafe strasse ①",
               "case, diacritics and width fold while retaining other compatibility characters")
    try expect("ｶﾞ".folding(options: .init(rawValue: 256), locale: nil) == "ガ", "halfwidth kana fold")
    try expect("I İ I\u{307}".folding(options: .init(rawValue: 1), locale: Locale(identifier: "tr_TR")) == "ı i i",
               "Turkish case folding of dotted and dotless I")
    try expect("שָׁ".folding(options: .init(rawValue: 128), locale: nil) == "שָׁ", "Hebrew marks are retained")
    try expect("🙂".padding(toLength: 7, withPad: "-abc".dropFirst(), startingAt: 2) == "🙂cabca",
               "UTF-16 padding and wraparound from a nonzero index")
    try expect("🙂abc".padding(toLength: 3, withPad: "", startingAt: 0) == "🙂a", "padding may truncate")
    let set = CharacterSet(charactersIn: "🙂Ab")
    try expect(set.isSuperset(of: CharacterSet(charactersIn: "🙂b")) &&
               !set.isSuperset(of: CharacterSet(charactersIn: "🙂B")), "character set superset with non-BMP scalars")
    try expect(slice.lengthOfBytes(using: .utf8) == slice.utf8.count, "UTF-8 byte length")
    try expect(String(bytes: [0x43, 0x61, 0x66, 0xe9], encoding: .isoLatin1) == text, "legacy byte decoding")
    try expect(String(bytes: [0xff], encoding: .utf8) == nil, "invalid UTF-8 was accepted")
    let units: [UInt16] = [0x00E9, 0xD83D, 0xDE00]
    try expect(units.withUnsafeBufferPointer {
        String(utf16CodeUnits: $0.baseAddress!, count: $0.count)
    } == "é😀", "UTF-16 initializer")
}

private struct FileRecovery: LocalizedError, RecoverableError, CustomNSError {
    static var errorDomain: String { "Mine.FileRecovery" }
    var errorCode: Int { 42 }
    var errorUserInfo: [String: Any] { ["Detail": "fixture"] }
    var errorDescription: String? { "Unable to open document" }
    var recoverySuggestion: String? { "Try again" }
    var recoveryOptions: [String] { ["Retry", "Cancel"] }
    func attemptRecovery(optionIndex: Int) -> Bool { optionIndex == 0 }
}

func checkErrorBridge() throws {
    let original = FileRecovery()
    let bridged = (original as any Error) as NSError
    try expect(bridged.domain == FileRecovery.errorDomain && bridged.code == 42,
               "wrong bridged error identity")
    try expect(bridged.localizedDescription == "Unable to open document" &&
               bridged.localizedRecoverySuggestion == "Try again", "localized error details were lost")
    try expect(bridged.localizedRecoveryOptions?.count == 2 &&
               bridged.recoveryAttempter != nil, "recovery options were lost")
    var recovered = false
    original.attemptRecovery(optionIndex: 0) { recovered = $0 }
    try expect(recovered && !original.attemptRecovery(optionIndex: 1), "recovery option dispatch")

    let posix = POSIXError(.ENOENT)
    try expect(posix.code == .ENOENT && (posix as NSError).domain == NSPOSIXErrorDomain,
               "POSIX error code did not round trip")
    let cocoa = CocoaError.error(.fileReadNoSuchFile, url: URL(fileURLWithPath: "/missing"))
    let error = cocoa as NSError
    try expect(error.code == CocoaError.fileReadNoSuchFile.rawValue &&
               error.userInfo.object(forKey: NSURLErrorKey) != nil, "Cocoa file URL was lost")
}

func checkLocalization() throws {
    guard let bundle = NSBundle(path: CommandLine.arguments[1]) else {
        throw CheckFailure(detail: "localization bundle could not be loaded")
    }
    let german = Locale(identifier: "de_AT")
    let english = Locale(identifier: "en")
    var resource = LocalizedStringResource("welcome", locale: german, bundle: bundle)
    try expect(String(localized: resource) == "Willkommen", "localized resource did not select German")
    resource.locale = english
    try expect(String(localized: resource) == "Welcome", "resource locale did not update deferred lookup")
    let count = Int64(3)
    let name = "Ada"
    let formatted = LocalizedStringResource("status \(count) \(name)", locale: german, bundle: bundle)
    try expect(String(localized: formatted) == "Ada: 3 / 100%", "positional interpolation and escaped percent")
    let missing = LocalizedStringResource("missing", defaultValue: "Ready \(count) (50%)",
                                          locale: english, bundle: bundle)
    try expect(String(localized: missing) == "Ready 3 (50%)", "explicit localization default value")
    let broken = LocalizedStringResource("broken", defaultValue: "Count \(count)", locale: german, bundle: bundle)
    try expect(String(localized: broken) == "Count 3", "invalid localized arguments did not use the fallback")
    try expect(String(localized: "Raw 100%", bundle: bundle) == "Raw 100%", "literal percent was misread")
    let temperature: Double = 2.5
    let measurement: String.LocalizationValue = "T = \(temperature, format: .number)"
    try expect(String(localized: measurement, bundle: bundle, locale: german) == "T = 2,5",
               "FormatStyle did not use the requested locale")
    let literal = "*Ada*"
    let rich = AttributedString(localized: "**\(literal)**", options: .applyReplacementIndexAttribute)
    try expect(String(rich.characters) == "*Ada*", "interpolated text was parsed as Markdown")
    try expect(rich.runs.first?.inlinePresentationIntent == .stronglyEmphasized &&
               rich.runs.first?.replacementIndex == 1, "localized Markdown or replacement attribute was lost")

    let traditional = Locale(languageCode: "zh", script: "Hant", languageRegion: "TW")
    try expect(traditional.language.languageCode?.identifier == "zh" &&
               traditional.language.script?.identifier == "Hant" && traditional.region?.identifier == "TW",
               "composed locale lost language, script or region")
    let taiwanese = Locale.Language(identifier: "zh-TW")
    try expect(taiwanese.maximalIdentifier == "zh-Hant-TW" &&
               taiwanese.minimalIdentifier == "zh-TW" &&
               taiwanese.isEquivalent(to: traditional.language) &&
               !taiwanese.isEquivalent(to: Locale.Language(identifier: "zh-Hans")),
               "language subtags were not expanded and minimized through ICU")
    try expect(Locale.Language(identifier: "").maximalIdentifier.isEmpty, "empty language acquired subtags")
    let names: [(String, String?, String?)] = [
        ("locale", english.localizedString(forIdentifier: "fr_CA"), "French (Canada)"),
        ("language in English", english.localizedString(forLanguageCode: "de"), "German"),
        ("language in German", german.localizedString(forLanguageCode: "en"), "Englisch"),
        ("region", english.localizedString(forRegionCode: "TW"), "Taiwan"),
        ("script", english.localizedString(forScriptCode: "Cyrl"), "Cyrillic"),
        ("invalid script", english.localizedString(forScriptCode: "not-a-script"), nil)
    ]
    for (description, actual, expected) in names {
        try expect(actual == expected, "localized \(description) was \(actual ?? "<nil>")")
    }
}

@MainActor
func checkObservationSequence() async throws {
    let reading = Reading()
    let values = Observations { reading.value }
    var iterator = values.makeAsyncIterator()
    try expect(await iterator.next(isolation: #isolation) == 17, "missing initial observation")
    reading.value = 23
    reading.value = 29
    try expect(await iterator.next(isolation: #isolation) == 29, "same-turn updates were not coalesced")

    let finite = Observations<Int, Never>.untilFinished {
        reading.value < 40 ? .next(reading.value) : .finish
    }
    var finiteIterator = finite.makeAsyncIterator()
    try expect(await finiteIterator.next() == 29, "legacy iterator witness dropped the initial value")
    reading.value = 40
    try expect(await finiteIterator.next(isolation: #isolation) == nil, "iterator did not terminate")
    try expect(await finiteIterator.next(isolation: #isolation) == nil, "terminated iterator resumed")

    let waitingValues = Observations { reading.unrelated }
    let (started, signal) = AsyncStream<Void>.makeStream()
    let cancelled = Task {
        var waiting = waitingValues.makeAsyncIterator()
        _ = await waiting.next(isolation: #isolation)
        signal.finish()
        return await waiting.next(isolation: #isolation)
    }
    var readiness = started.makeAsyncIterator()
    _ = await readiness.next()
    cancelled.cancel()
    try expect(await cancelled.value == nil, "cancellation did not end iteration")
}

func checkRangesAndFileHandles() throws {
    let selection = NSRange(location: 2, length: 5)
    try expect(selection.description == "{2, 5}", "NSRange description")
    try expect(selection.intersection(NSRange(location: 5, length: 10)) ==
               NSRange(location: 5, length: 2), "Intersection length")
    try expect(selection.intersection(NSRange(location: 7, length: 2)) == nil, "Touching ranges")
    let boxed = selection._bridgeToObjectiveC()
    try expect(NSRange._unconditionallyBridgeFromObjectiveC(boxed) == selection, "NSRange bridge")
    var unboxed: NSRange? = selection
    let point = NSValue(point: NSPoint(x: 2, y: 5))!
    try expect(!NSRange._conditionallyBridgeFromObjectiveC(point, result: &unboxed) &&
               unboxed == nil, "NSRange accepted a different NSValue payload")

    let pipe = NSPipe()!
    let reader = pipe.fileHandleForReading!
    let writer = pipe.fileHandleForWriting!
    let data = Data([1, 2, 3, 4])
    try writer.write(contentsOf: data)
    writer.closeFile()
    try expect(try reader.read(upToCount: 0) == nil, "Zero-byte read")
    try expect(try reader.read(upToCount: 2) == Data([1, 2]), "Bounded pipe read")
    try expect(try reader.read(upToCount: 8) == Data([3, 4]), "Short pipe read")
    try expect(try reader.read(upToCount: 2) == nil, "End of file")
    reader.closeFile()
    var closedError: NSError?
    do {
        _ = try reader.read(upToCount: 1)
    } catch {
        closedError = error as NSError
    }
    let cause = closedError?.userInfo[NSUnderlyingErrorKey._bridgeToObjectiveC()] as? NSError
    try expect(closedError?.domain == NSCocoaErrorDomain &&
               cause?.domain == NSPOSIXErrorDomain && cause?.code == 9, "Closed file handle error")
}

func checkURLResources() throws {
    var url = URL(fileURLWithPath: CommandLine.arguments[1] + "/Contents/Info.plist")
    let keys: Set<URLResourceKey> = [.nameKey, .isReadableKey, .isWritableKey, .isExecutableKey,
        .isSymbolicLinkKey, .isHiddenKey, .hasHiddenExtensionKey, .contentModificationDateKey]
    var values = try url.resourceValues(forKeys: keys)
    try expect(values.name == "Info.plist" && values.isReadable == true && values.isWritable == true &&
               values.isExecutable == false && values.isSymbolicLink == false &&
               values.isHidden == false && values.hasHiddenExtension == false &&
               values.contentModificationDate != nil, "file resource values lost their typed values")
    let modification = Date(timeIntervalSince1970: 1750000000)
    values.contentModificationDate = modification
    values.hasHiddenExtension = true
    values.isHidden = true
    try url.setResourceValues(values)
    url.removeCachedResourceValue(forKey: .contentModificationDateKey)
    let persisted = try URL(fileURLWithPath: url.path).resourceValues(forKeys: keys)
    try expect(persisted.contentModificationDate == modification &&
               persisted.hasHiddenExtension == true && persisted.isHidden == true &&
               persisted.name == "Info.plist", "resource updates did not reach the file")
}

func checkFileURLResolution() throws {
    let directory = URL(fileURLWithPath: CommandLine.arguments[1] + "/Contents", isDirectory: true)
    let target = directory.appendingPathComponent("Info.plist")
    try expect(try target.checkResourceIsReachable(), "existing file was unreachable")
    let bookmark = try target.bookmarkData(relativeTo: directory)
    var stale = true
    let restored = try URL(resolvingBookmarkData: bookmark, relativeTo: directory, bookmarkDataIsStale: &stale)
    try expect(!stale && restored.path == target.path, "relative URL bookmark did not round trip")
    try expect(try URL(resolvingAliasFileAt: target) == target, "ordinary URL changed under alias resolution")
    let alias = directory.appendingPathComponent("Alias chain")
    try expect(try URL(resolvingAliasFileAt: alias).path == target.path, "alias chain did not resolve")
    do {
        _ = try URL(resolvingAliasFileAt: directory.appendingPathComponent("Alias loop"))
        throw CheckFailure(detail: "alias loop resolved")
    } catch let error as NSError {
        try expect(error.domain == NSCocoaErrorDomain, "alias loop did not return a file error")
    }
    do {
        _ = try directory.appendingPathComponent("missing").checkResourceIsReachable()
        throw CheckFailure(detail: "missing file was reachable")
    } catch let error as NSError {
        try expect(error.domain == NSCocoaErrorDomain && error.code == 260, "missing file did not preserve its error")
    }
    let applications = try URL(for: .applicationDirectory, in: .localDomainMask)
    try expect(applications == .applicationDirectory && applications.hasDirectoryPath, "application directory lookup")
    try expect(URL.userDirectory.hasDirectoryPath && URL.temporaryDirectory.hasDirectoryPath, "standard URL directory hints")
    let proposed = try URL(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target)
    try expect(proposed.hasDirectoryPath && (try? proposed.checkResourceIsReachable()) == nil,
               "replacement directory lookup without creation created a directory")
    let first = try URL(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
    defer { try? NSFileManager.default()?.removeItem(at: first as NSURL) }
    let second = try URL(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
    defer { try? NSFileManager.default()?.removeItem(at: second as NSURL) }
    var original = stat(), replacement = stat()
    let foundOriginal = target.path.withCString { stat($0, &original) == 0 }
    let foundReplacement = first.path.withCString { stat($0, &replacement) == 0 }
    try expect(first != second && first.hasDirectoryPath && second.hasDirectoryPath &&
               foundOriginal && foundReplacement && original.st_dev == replacement.st_dev,
               "replacement directories were not unique or on the target volume")
    do {
        _ = try URL(for: .itemReplacementDirectory, in: .userDomainMask, create: true)
        throw CheckFailure(detail: "replacement lookup accepted a missing target")
    } catch let error as NSError {
        try expect(error.domain == NSCocoaErrorDomain, "replacement lookup did not report a file error")
    }
}

func checkLocalizedFormatStyles() throws {
    let english = Locale(identifier: "en_US")
    let german = Locale(identifier: "de_DE")
    let instant = Date(timeIntervalSince1970: 0)
    let dateStyle = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: english,
                                     calendar: Calendar(identifier: .gregorian), timeZone: TimeZone(secondsFromGMT: 0)!)
    let formatted = instant.formatted(dateStyle)
    try expect(formatted == "Jan 1, 1970", "localized abbreviated date: \(formatted)")
    try expect(try dateStyle.parseStrategy.parse(formatted) == instant, "date parse round trip")
    try expect(dateStyle.locale(german).format(instant) != formatted, "date locale overrides the default")
    let encoded = try JSONEncoder().encode(dateStyle)
    try expect(try JSONDecoder().decode(Date.FormatStyle.self, from: encoded) == dateStyle, "date style Codable round trip")

    let members = ["one", "two", "three"]
    let conjunction: ListFormatStyle<StringStyle, [String]> = .list(type: .and)
    let style = conjunction.locale(english)
    try expect(members.formatted(style) == "one, two, and three", "English conjunction: \(members.formatted(style))")
    try expect(members.formatted(conjunction.locale(german)) == "one, two und three", "German conjunction")
    let disjunction: ListFormatStyle<StringStyle, [String]> = .list(type: .or)
    try expect(["one", "two"].formatted(disjunction.locale(english)) == "one or two", "English disjunction")
    try expect(["one", "two"].formatted(disjunction.locale(german)) == "one oder two", "German disjunction")
    let shortList: ListFormatStyle<StringStyle, [String]> = .list(type: .and, width: .short)
    let narrowList: ListFormatStyle<StringStyle, [String]> = .list(type: .and, width: .narrow)
    try expect(members.formatted(shortList.locale(english)) == "one, two, & three", "English short conjunction")
    try expect(members.formatted(narrowList.locale(english)) == "one, two, three", "English narrow conjunction")
    let narrowOr: ListFormatStyle<StringStyle, [String]> = .list(type: .or, width: .narrow)
    try expect(["一", "二", "三", "四"].formatted(narrowOr.locale(Locale(identifier: "zh-TW"))) == "一、二、三或四",
               "Chinese narrow disjunction with inferred script")
    try expect([String]().formatted(style).isEmpty && ["single"].formatted(style) == "single", "empty and single lists")
    let numeric: ListFormatStyle<IntegerFormatStyle<Int>, [Int]> = .list(memberStyle: .number, type: .and)
    try expect([1, 2].formatted(numeric.locale(english)) == "1 and 2", "list member format")

    let bytes = ByteCountFormatStyle(style: .binary, allowedUnits: .kb, includesActualByteCount: true, locale: english)
    try expect(bytes.format(2048) == "2 KB (2,048 bytes)", "binary byte counts and exact size")
    let localizedBytes = ByteCountFormatStyle(style: .decimal, allowedUnits: .bytes, spellsOutZero: false, locale: german)
    try expect(localizedBytes.format(2048).contains("2.048"), "byte-count number grouping uses the selected locale")
    typealias ByteCount = AttributeScopes.FoundationAttributes.ByteCountAttribute
    let marked = bytes.attributed.format(2048)
    try expect(String(marked.characters) == bytes.format(2048), "attributed and plain byte count differ")
    let fields = marked.runs.compactMap { $0[ByteCount.self] }
    try expect(fields == [.value, .unit(.kb), .actualByteCount], "byte-count attribute ranges")
    let zero = ByteCountFormatStyle(allowedUnits: .bytes, locale: english).attributed.format(0)
    try expect(zero.runs.contains { $0[ByteCount.self] == .spelledOutValue }, "spelled-out byte count attribute")
}

func checkFoundationGeometryAndCalendar() throws {
    let translation = AffineTransform(translationByX: 10, byY: -5)
    let scale = AffineTransform(scaleByX: 2, byY: 3)
    let point = CGPoint(x: 2, y: 4)
    var composed = translation
    composed.append(scale)
    try expect(composed.transform(point) == CGPoint(x: 24, y: -3), "append applies the appended matrix last")
    var prepended = translation
    prepended.prepend(scale)
    try expect(prepended.transform(point) == CGPoint(x: 14, y: 7), "prepend applies the prepended matrix first")
    try expect(prepended.transform(CGSize(width: 2, height: 4)) == CGSize(width: 4, height: 12),
               "a translated matrix does not translate size")
    let reference = prepended._bridgeToObjectiveC()
    let roundTrip = AffineTransform._unconditionallyBridgeFromObjectiveC(reference)
    try expect(roundTrip == prepended && reference.transform(point).x == 14, "Objective-C affine bridge")
    let encoded = try JSONEncoder().encode(roundTrip)
    try expect(try JSONDecoder().decode(AffineTransform.self, from: encoded) == prepended, "affine Codable round trip")
    guard let inverse = roundTrip.inverted() else { throw CheckFailure(detail: "invertible affine matrix") }
    let restored = inverse.transform(roundTrip.transform(point))
    try expect(abs(restored.x - point.x) < 1e-12 && abs(restored.y - point.y) < 1e-12, "affine inverse")
    try expect(AffineTransform(scaleByX: 0, byY: 2).inverted() == nil, "singular affine matrix")

    var components = DateComponents(year: 1970, month: 1, day: 1, hour: 8)
    try expect(components.date == nil, "date components require a calendar")
    components.calendar = Calendar(identifier: .gregorian)
    components.timeZone = TimeZone(secondsFromGMT: 8 * 3_600)
    try expect(components.date == Date(timeIntervalSince1970: 0), "date components use their time-zone override")
}

private struct ProbeMainActorMessage: NotificationCenter.MainActorMessage {
    typealias Subject = NSObject
    let value: String
}

private struct ProbeAsyncMessage: NotificationCenter.AsyncMessage {
    typealias Subject = NSObject
    static let name = Notification.Name("MineProbeAsyncMessage")
    let value: Int

    static func makeMessage(_ notification: Notification) -> Self? {
        guard let value = notification.userInfo?["value"] as? Int else { return nil }
        return Self(value: value)
    }

    static func makeNotification(_ message: Self) -> Notification {
        Notification(name: name, userInfo: ["value": message.value])
    }
}

@MainActor
func checkTypedNotifications() async throws {
    let center = NSNotificationCenter()!
    let subject = NSObject()!
    var mainValues: [String] = []
    let mainToken = center.addObserver(of: subject, for: ProbeMainActorMessage.self) { message in
        mainValues.append(message.value)
    }
    center.post(ProbeMainActorMessage(value: "typed"), subject: subject)
    center.post(ProbeMainActorMessage(value: "ignored"), subject: NSObject()!)
    try expect(mainValues == ["typed"], "main-actor typed observer uses sender identity and synchronous posting")
    center.removeObserver(mainToken)
    center.post(ProbeMainActorMessage(value: "removed"), subject: subject)
    try expect(mainValues == ["typed"], "explicit removal stops delivery")

    let cloudChanges = AsyncStream<Void>.makeStream()
    let systemToken = center.addObserver(of: NSFileManager.self, for: .ubiquityIdentityDidChange) { _ in
        cloudChanges.continuation.yield()
    }
    center.post(Notification(name: NSFileManager.UbiquityIdentityDidChangeMessage.name)._bridgeToObjectiveC())
    var cloudIterator = cloudChanges.stream.makeAsyncIterator()
    let cloudChange = await cloudIterator.next()
    try expect(cloudChange != nil, "legacy system notification reaches typed observer")
    cloudChanges.continuation.finish()
    center.removeObserver(systemToken)

    let results = AsyncStream<Int>.makeStream()
    let asyncToken = center.addObserver(of: subject, for: ProbeAsyncMessage.self) { message in
        results.continuation.yield(message.value)
    }
    defer {
        center.removeObserver(asyncToken)
        results.continuation.finish()
    }
    var legacyValue: Int?
    let legacyToken = center.addObserver(forName: ProbeAsyncMessage.name.rawValue, object: subject, queue: nil) { note in
        if let note { legacyValue = Notification._unconditionallyBridgeFromObjectiveC(note).userInfo?["value"] as? Int }
    }
    defer { center.removeObserver(legacyToken) }
    center.post(ProbeAsyncMessage(value: 5), subject: subject)
    try expect(legacyValue == 5, "typed message publishes its legacy representation")
    center.post(Notification(name: ProbeAsyncMessage.name, object: subject, userInfo: ["value": 8])._bridgeToObjectiveC())
    var iterator = results.stream.makeAsyncIterator()
    let first = await iterator.next()
    let second = await iterator.next()
    try expect(first == 5 && second == 8, "async delivery preserves typed and bridged post order")
}

func checkTopLevelJSONCoding() throws {
    func encode<T: TopLevelEncoder>(_ encoder: T) throws -> T.Output {
        try encoder.encode(["value": 42])
    }
    func decode<T: TopLevelDecoder>(_ decoder: T, from data: T.Input) throws -> [String: Int] {
        try decoder.decode([String: Int].self, from: data)
    }
    let bytes = try encode(JSONEncoder())
    try expect(try decode(JSONDecoder(), from: bytes) == ["value": 42],
               "Foundation supplies the Combine top-level JSON coding conformances")

    struct Example: Decodable {
        let value: Int
        let fraction: [Double]
        let 文字: String
        let positive: Double
        let invalid: Double
    }
    let json5 = Data(#"""
        // Configuration
        {
          v\u0061lue: +0x2A, /* hex value */
          fraction: [.5, 1., -2.5e+2,],
          文字: 'first\x20\
        second',
          positive: +Infinity,
          invalid: -NaN,
        }
        """#.utf8)
    let decoder = JSONDecoder()
    try expect((try? decoder.decode(Example.self, from: json5)) == nil, "JSON5 requires opt-in")
    decoder.allowsJSON5 = true
    let example = try decoder.decode(Example.self, from: json5)
    try expect(example.value == 42 && example.fraction == [0.5, 1, -250] && example.文字 == "first second",
               "JSON5 comments, identifiers, escapes and number grammar")
    try expect(example.positive == .infinity && example.invalid.isNaN, "JSON5 nonfinite numbers")
    for invalid in ["{ value: 01 }", "{ value: 1e+ }", "{ value: 0x }", "{ value: 1 } /* unterminated"] {
        try expect((try? decoder.decode([String: Int].self, from: Data(invalid.utf8))) == nil, "malformed JSON5 is rejected")
    }
}

struct PlistRecord: Codable, Equatable {
    var name: String
    var data: Data
    var date: Date
    var count: UInt64
    var ratio: Double
    var enabled: Bool
    var items: [String?]
}

struct PlistContext: Codable, Equatable {
    static let key = CodingUserInfoKey(rawValue: "MinePlistContext")!
    var value: String

    init(value: String) { self.value = value }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        value = try container.decode(String.self) + (decoder.userInfo[Self.key] as? String ?? "")
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value + (encoder.userInfo[Self.key] as? String ?? ""))
    }
}

func checkPropertyListCoding(in directory: URL) throws {
    let expected = PlistRecord(name: "文件 café", data: Data([0, 1, 255]),
        date: Date(timeIntervalSince1970: 42), count: UInt64.max, ratio: 3.25,
        enabled: true, items: ["first", nil, "last"])
    let encoder = PropertyListEncoder()
    let decoder = PropertyListDecoder()
    try expect(encoder.outputFormat == .binary, "Default property list format is binary")
    for (format, fixture) in [(PropertyListSerialization.PropertyListFormat.binary, "binary"),
                              (.xml, "xml")] {
        let external = try Data(contentsOf: directory.appendingPathComponent("reference-\(fixture).plist"))
        var detected: PropertyListDecoder.PropertyListFormat = .openStep
        try expect(try decoder.decode(PlistRecord.self, from: external, format: &detected) == expected,
                   "Property list reads externally produced \(fixture) values")
        try expect(detected == format, "Detected \(fixture) property list format")

        encoder.outputFormat = format
        let encoded = try encoder.encode(expected)
        try expect(try decoder.decode(PlistRecord.self, from: encoded) == expected,
                   "Property list preserves \(fixture) Date, Data, integers, booleans and optional array entries")
        if format == .binary {
            try expect(Array(encoded.prefix(8)) == Array("bplist00".utf8), "Binary property list header")
        } else {
            let xml = String(decoding: encoded, as: UTF8.self)
            try expect(xml.contains("<plist") && xml.contains("<date>") && xml.contains("<data>") &&
                       xml.contains("<true/>") && xml.contains("<real>"), "Native property list XML tags")
        }
    }
    var detected: PropertyListDecoder.PropertyListFormat = .binary
    let openStep = Data("{ title = \"legacy\"; flags = (one, two); }".utf8)
    struct Legacy: Decodable { var title: String; var flags: [String] }
    let legacy = try decoder.decode(Legacy.self, from: openStep, format: &detected)
    try expect(detected == .openStep && legacy.title == "legacy" && legacy.flags == ["one", "two"],
               "OpenStep property list decoding")
    let earlierMine = try JSONEncoder().encode(expected)
    try expect(try decoder.decode(PlistRecord.self, from: earlierMine) == expected,
               "PropertyListDecoder reads JSON produced by earlier Mine releases")

    encoder.userInfo[PlistContext.key] = " encode"
    decoder.userInfo[PlistContext.key] = " decode"
    let context = try encoder.encode([PlistContext(value: "shared")])
    try expect(try decoder.decode([PlistContext].self, from: context) == [PlistContext(value: "shared encode decode")],
               "Property list passes user info to nested Codable types")
    encoder.outputFormat = .openStep
    do {
        _ = try encoder.encode(expected)
        throw CheckFailure(detail: "Property list unexpectedly wrote OpenStep format")
    } catch is EncodingError {}
    do {
        _ = try decoder.decode(PlistRecord.self, from: Data("bplist00".utf8))
        throw CheckFailure(detail: "Property list accepted invalid binary data")
    } catch DecodingError.dataCorrupted {}
}

func checkStringEncodings(in directory: URL) throws {
    let cases: [(String.Encoding, String, [UInt8])] = [
        (.windowsCP1252, "€", [0x80]), (.macOSRoman, "é", [0x8e]),
        (.windowsCP1251, "Я", [0xdf]), (.shiftJIS, "日本", [0x93, 0xfa, 0x96, 0x7b]),
        (.utf32LittleEndian, "😃", [0x03, 0xf6, 0x01, 0x00])
    ]
    let available = String.availableStringEncodings
    try expect(!available.isEmpty && available.allSatisfy { "A".data(using: $0) != nil },
               "advertised encodings can encode a basic character")
    for (encoding, value, bytes) in cases {
        let expected = Data(bytes)
        try expect(available.contains(encoding), "encoding is available")
        try expect(value.data(using: encoding) == expected, "known fixture encodes using \(encoding)")
        try expect(String(data: expected, encoding: encoding) == value, "known fixture decodes using \(encoding)")
        try expect(encoding.description == String.localizedName(of: encoding), "encoding names are shared")
    }
    try expect(String(data: Data([0x82]), encoding: .shiftJIS) == nil, "truncated multibyte sequence is rejected")
    try expect("中".data(using: .windowsCP1252) == nil, "strict single-byte conversion")
    try expect("中".data(using: .windowsCP1252, allowLossyConversion: true) == Data([0x3f]), "lossy conversion")
    let text = "日本"
    let encoded = text.data(using: .iso2022JP)
    try expect(encoded.flatMap { String(data: $0, encoding: .iso2022JP) } == text, "stateful encoding is reversible")

    let file = directory.appendingPathComponent("Encoding probe")
    defer { try? NSFileManager.default()?.removeItem(at: file as NSURL) }
    try Data([0xff, 0xfe, 0, 0, 0x03, 0xf6, 0x01, 0]).write(to: file)
    var detected = String.Encoding.ascii
    try expect(try String(contentsOf: file, usedEncoding: &detected) == "😃" && detected == .utf32,
               "UTF-32 BOM is recognized before UTF-16")
    try expect(try String(contentsOf: file) == "😃", "default file read uses shared BOM detection")
}

func checkDurationFormatting() throws {
    let english = Locale(identifier: "en_US")
    let finnish = Locale(identifier: "fi_FI")
    let clock = Duration.TimeFormatStyle(pattern: .hourMinuteSecond(
        padHourToLength: 2, fractionalSecondsLength: 2), locale: english)
    try expect(clock.format(.seconds(3599) + .milliseconds(998)) == "01:00:00.00", "duration rounding carries")
    try expect(clock.format(.milliseconds(-1500)) == "-00:00:01.50", "duration sign appears once on zero hour")
    let elapsed = Duration.seconds(65)
    let minutes: Duration.TimeFormatStyle = .time(pattern: .minuteSecond)
    try expect(elapsed.formatted(minutes.locale(finnish)) == "1.05", "Finnish duration separator")
    try expect(elapsed.formatted(minutes.locale(english)) == "1:05", "English duration separator")
    typealias Field = AttributeScopes.FoundationAttributes.DurationFieldAttribute
    let markedClock = clock.attributed.format(elapsed)
    try expect(markedClock.runs.compactMap { $0[Field.self] } == [.hours, .minutes, .seconds],
               "duration time fields")

    let units: Duration.UnitsFormatStyle = .units(allowed: [.minutes, .seconds], width: .wide,
        fractionalPart: .show(length: 2))
    let localized = units.locale(english)
    try expect(localized.format(.seconds(61)) == "1 minute, 1.00 seconds", "duration plural uses visible fraction digits")
    try expect(localized.format(.zero) == "0.00 seconds", "zero duration uses the smallest allowed unit")
    let micros: Duration.UnitsFormatStyle = .units(allowed: [.microseconds], width: .wide)
    try expect(micros.locale(english).format(.microseconds(2)) == "2 microseconds", "subsecond unit")
    let oneUnit: Duration.UnitsFormatStyle = .units(allowed: [.minutes, .seconds], width: .wide, maximumUnitCount: 1)
    try expect(oneUnit.locale(english).format(.seconds(119)) == "2 minutes", "round after selecting displayed units")
    let markedUnits = localized.attributed.format(elapsed)
    typealias MeasurementField = AttributeScopes.FoundationAttributes.MeasurementAttribute
    try expect(markedUnits.runs.compactMap { $0[MeasurementField.self] } == [.value, .unit, .value, .unit],
               "duration measurement fields")

    let encodedClock = try JSONEncoder().encode(clock)
    let encodedUnits = try JSONEncoder().encode(localized)
    try expect(try JSONDecoder().decode(Duration.TimeFormatStyle.self, from: encodedClock) == clock,
               "duration time style Codable")
    try expect(try JSONDecoder().decode(Duration.UnitsFormatStyle.self, from: encodedUnits) == localized,
               "duration units style Codable")
}

func checkURLFormatting() throws {
    let url = URL(string: "https://user:password@www.example.com:8080/one/?flag=yes#label")!
    try expect(url.formatted() == "https://www.example.com/one", "URL display defaults")
    let style = URL.FormatStyle().scheme(.never).host(.omitSpecificSubdomains(["www"])).query(.always).fragment(.always)
    try expect(url.formatted(style) == "example.com/one/?flag=yes#label", "URL display component choices")
    let deep = URL(string: "https://api.dev.stage.example.co.uk/file")!
    let shorten = URL.FormatStyle().host(.omitSpecificSubdomains(includeMultiLevelSubdomains: true))
    try expect(shorten.format(deep) == "https://stage.example.co.uk/file", "URL display uses multi-label public suffix")
    let intl = URL(string: "https://b%C3%BCcher.example/catalog")!
    try expect(intl.formatted() == "https://xn--bcher-kva.example/catalog", "non-ASCII hostname display uses IDNA")
    let parsed = try URL("//example.com/file", strategy: .url.scheme(.defaultValue("https")).port(.defaultValue(8443)))
    try expect(parsed.absoluteString == "https://example.com:8443/file", "URL parser fills default scheme and port")
    try expect((try? URL("https://example.com", strategy: .url.query(.required))) == nil, "URL parser validates requirements")
    try expect((try? URL("//example.com/file", strategy: .url.scheme(.defaultValue("bad scheme")))) == nil,
               "URL parser rejects invalid default schemes")
    try expect((try? URL("https://example.com/file", strategy: .url.port(.defaultValue(-1)))) == nil,
               "URL parser rejects negative default ports")
    let encoded = try JSONEncoder().encode(style)
    try expect(try JSONDecoder().decode(URL.FormatStyle.self, from: encoded) == style, "URL format Codable round trip")
}

func checkRunLoopScheduler() throws {
    guard let loop = NSRunLoop.current() else {
        throw CheckFailure(detail: "current run loop was unavailable")
    }
    typealias Clock = NSRunLoop.SchedulerTimeType
    let time = Clock(Date(timeIntervalSinceReferenceDate: 10))
    let stride: Clock.Stride = .milliseconds(125)
    let earlier = time.advanced(by: -stride)
    try expect(earlier.distance(to: time) == stride && time.distance(to: earlier).timeInterval == -0.125,
               "run-loop scheduler lost the sign or units of its stride")
    try expect(Clock.Stride.seconds(2) * stride == .milliseconds(250) &&
               Clock.Stride(exactly: UInt64.max) == nil, "run-loop scheduler numeric stride")
    let restored = try JSONDecoder().decode(Clock.self, from: JSONEncoder().encode(time))
    try expect(restored == time, "run-loop scheduler clock did not roundtrip")

    var deliveries: [Int] = []
    let subscription = Just(1).receive(on: loop).sink { deliveries.append($0) }
    defer { subscription.cancel() }
    try expect(deliveries.isEmpty, "run-loop scheduling executed inline")
    loop.schedule(after: loop.now.advanced(by: .milliseconds(8)), tolerance: .zero, options: nil) {
        deliveries.append(2)
    }
    let repeating = loop.schedule(after: loop.now.advanced(by: .milliseconds(20)),
                                  interval: .milliseconds(10), tolerance: .zero, options: nil) {
        deliveries.append(3)
    }
    loop.run(until: NSDate(timeIntervalSinceNow: 0.08))
    try expect(Array(deliveries.prefix(2)) == [1, 2] && deliveries.filter({ $0 == 3 }).count >= 2,
               "run-loop scheduler did not deliver immediate, delayed and repeating work in order")
    repeating.cancel()
    let count = deliveries.count
    loop.run(until: NSDate(timeIntervalSinceNow: 0.04))
    try expect(deliveries.count == count, "run-loop scheduler delivered a canceled timer")
}

#if MINE_DISPATCH_SCHEDULER
func checkDispatchScheduler() throws {
    let queue = DispatchQueue(label: "mine-probe-scheduler")
    let identity = DispatchSpecificKey<Int>()
    queue.setSpecific(key: identity, value: 41)
    let group = DispatchGroup()
    let options = DispatchQueue.SchedulerOptions(group: group)
    let time = queue.now
    let stride: DispatchQueue.SchedulerTimeType.Stride = 0.125
    try expect(time.distance(to: time.advanced(by: stride)) == .milliseconds(125),
               "dispatch scheduler has inconsistent stride units")

    let received = DispatchSemaphore(value: 0)
    var value = 0
    let subscription = Just(1).receive(on: queue, options: options).sink {
        value = (DispatchQueue.getSpecific(key: identity) ?? 0) + $0
        received.signal()
    }
    defer { subscription.cancel() }
    try expect(received.wait(timeout: .now() + .seconds(2)) == .success && value == 42,
               "Combine did not receive on the requested queue")
    try expect(group.wait(timeout: .now() + .seconds(2)) == .success,
               "dispatch scheduler did not complete its group work")

    let fired = DispatchSemaphore(value: 0)
    queue.schedule(after: queue.now.advanced(by: .milliseconds(10)), tolerance: .zero, options: nil) {
        fired.signal()
    }
    try expect(fired.wait(timeout: .now() + .seconds(2)) == .success,
               "dispatch scheduler missed a delayed action")
    let repeating = queue.schedule(after: queue.now.advanced(by: .milliseconds(50)),
                                   interval: .milliseconds(10), tolerance: .zero, options: nil) {
        fired.signal()
    }
    repeating.cancel()
    try expect(fired.wait(timeout: .now() + .milliseconds(100)) == .timedOut,
               "dispatch scheduler delivered an action after cancellation")
}
#endif

func checkSorting() throws {
    struct Row {
        let name: String
        let size: Int?
    }
    var rows = [Row(name: "part10", size: 20), Row(name: "part2", size: 20),
                Row(name: "part1", size: nil)]
    let name = KeyPathComparator(\Row.name)
    let size = KeyPathComparator(\Row.size, order: .reverse)
    rows.sort(using: [size, name])
    try expect(rows.map(\.name) == ["part2", "part10", "part1"], "Ordered key path comparators")
    try expect(rows.sorted(using: KeyPathComparator(\Row.size)).first?.size == nil,
               "Forward optional comparisons sort nil first")
    let standard = String.StandardComparator.localizedStandard
    try expect(standard.compare("part2", "part10") == .orderedAscending, "Localized numeric ordering")
    let encoded = try JSONEncoder().encode(String.StandardComparator(standard, order: .reverse))
    let decoded = try JSONDecoder().decode(String.StandardComparator.self, from: encoded)
    try expect(decoded.compare("part2", "part10") == .orderedDescending, "Comparator Codable order")
    let legacy = try JSONDecoder().decode(SortOrder.self, from: Data([49]))
    try expect(legacy == .reverse && legacy.rawValue == 1, "Legacy sort order")
    try expect(try JSONEncoder().encode(legacy) == Data("false".utf8), "Foundation sort order encoding")
}

func checkISO8601Formatting() throws {
    let utc = Date.ISO8601FormatStyle()
    let epoch = Date(timeIntervalSince1970: 0)
    try expect(epoch.ISO8601Format() == "1970-01-01T00:00:00Z", "Default UTC ISO 8601 format")
    try expect(try utc.parse("1970-01-01T00:00:00Z") == epoch, "UTC ISO 8601 parsing")
    let settings = Date.ISO8601FormatStyle(
        dateTimeSeparator: .space, timeZoneSeparator: .colon, includingFractionalSeconds: true,
        timeZone: TimeZone(secondsFromGMT: 19800)!)
    let time = Date(timeIntervalSince1970: 1.125)
    let sample = "1970-01-01 05:30:01.125+05:30"
    try expect(time.formatted(settings) == sample, "ISO 8601 offsets, separator and fractional seconds")
    try expect(try settings.parse(sample) == time, "ISO 8601 formatted offset parses to the same instant")
    try expect(utc.year().weekOfYear().day().format(epoch) == "1970-W01-04", "ISO 8601 week date")
    try expect(utc.year().day().format(epoch) == "1970-001", "ISO 8601 ordinal date")
    let archived = try JSONEncoder().encode(settings)
    try expect(try JSONDecoder().decode(Date.ISO8601FormatStyle.self, from: archived) == settings,
               "ISO 8601 format preserves settings through Codable")
    var rejected = false
    do {
        _ = try utc.parse("1970-02-30T00:00:00Z")
    } catch {
        rejected = true
    }
    try expect(rejected, "ISO 8601 parser rejected an invalid day")
}

func checkRegex() throws {
    let pattern = try Regex<AnyRegexOutput>(#"(\p{Alphabetic}+)[ ]+(\p{Nd}+)"#)
    let found = try pattern.firstMatch(in: "前缀 café ٣٤!")
    let alphabetic = found.flatMap { $0.output[1].substring }
    try expect(alphabetic == "café", "Unicode alphabetic capture: \(String(describing: alphabetic))")
    try expect(found?.output[2].substring == "٣٤", "Unicode decimal capture")
    let partial = try pattern.wholeMatch(in: "café ٣٤!")
    try expect(partial == nil, "wholeMatch accepted trailing input")
    let rejected: Bool
    do {
        _ = try Regex<AnyRegexOutput>("(")
        rejected = false
    } catch {
        rejected = true
    }
    try expect(rejected, "the parser accepted an unclosed capture")

    let typed = #/(?<name>\p{Alphabetic}+)-([0-9]+)/#
    let literal = try typed.wholeMatch(in: "商品-32")
    try expect(literal?.output.name == "商品" && literal?.output.2 == "32", "typed regex literal capture")

    let builder = Regex {
        Anchor.startOfSubject
        Capture { OneOrMore(.word) }
        ":"
        TryCapture { OneOrMore(.digit) } transform: { Int($0) }
        Anchor.endOfSubject
    }
    let match = try builder.wholeMatch(in: "memory:2026")
    try expect(match?.output.1 == "memory" && match?.output.2 == 2026, "RegexBuilder typed transform")
    let failedTransform = try builder.wholeMatch(in: "memory:11223344556677889900112233445566")
    try expect(failedTransform == nil, "RegexBuilder accepted an overflowing transform")
}

do {
    try checkObservation()
    try checkManualKeyValueChanges()
    try checkDictionaryIteration()
    try checkSecureCollections()
    try checkDarwinCompatibility()
    try await checkNotificationCenter()
    try await checkTypedNotifications()
    try checkStringTextOperations()
    try await checkObservationSequence()
    try checkErrorBridge()
    try checkRangesAndFileHandles()
    try checkURLResources()
    try checkFileURLResolution()
    try checkLocalizedFormatStyles()
    try checkFoundationGeometryAndCalendar()
    try checkTopLevelJSONCoding()
    try checkPropertyListCoding(in: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
    try checkStringEncodings(in: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
    try checkDurationFormatting()
    try checkURLFormatting()
    try checkRunLoopScheduler()
    #if MINE_DISPATCH_SCHEDULER
    try checkDispatchScheduler()
    #endif
    try checkSorting()
    try checkISO8601Formatting()
    try checkRegex()
    try checkLocalization()
    print("Swift Observation and RegexBuilder runtime passed")
} catch let error as CheckFailure {
    print("Check failed: \(error.detail)")
} catch {
    print("Unexpected runtime error: \(error)")
}
