// SPDX-License-Identifier: MIT
package import OpenAttributeGraphShims

public struct ForEach<Data: RandomAccessCollection, ID: Hashable, Content> {
    public var data: Data
    public var content: (Data.Element) -> Content
    private var key: KeyPath<Data.Element, ID>

    init(_ data: Data, key: KeyPath<Data.Element, ID>, content: @escaping (Data.Element) -> Content) {
        self.data = data
        self.key = key
        self.content = content
    }
}

// Keep a child's path attached to its Hashable identity while the list is mounted.
// Dictionaries compare actual values, so equal hashes or descriptions never merge rows.
final class ListIdentityRecord<ID: Hashable>: MountedRecord {
    struct Occurrence: Hashable {
        let value: ID
        let ordinal: Int
    }
    let subgraph: Subgraph
    var slots: [Occurrence: UInt64] = [:]
    var nextSlot: UInt64 = 0

    init(graph: Graph) { subgraph = Subgraph(graph: graph) }

    func invalidate() {
        slots.removeAll()
        subgraph.invalidate()
    }

    func slot(for id: Occurrence) -> UInt64 {
        if let existing = slots[id] { return existing }
        let slot = nextSlot
        nextSlot += 1
        return slot
    }
}

extension ForEach: PrimitiveView, View where Content: View {
    nonisolated public init(_ data: Data, id: KeyPath<Data.Element, ID>,
                            @ViewBuilder content: @escaping (Data.Element) -> Content) {
        self.init(data, key: id, content: content)
    }

    nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        let value = view.value.value
        return .init(nodes: value.makeRows(0..<value.data.count, inputs: inputs.base))
    }

    fileprivate func makeRows(_ offsets: Range<Int>, inputs base: _ViewInputs) -> [LayoutNode] {
        let path = base.path + "/foreach:" + String(reflecting: Self.self)
        let context = base.context
        context.active.insert(path)
        let record: ListIdentityRecord<ID>
        if let existing = context.records[path] as? ListIdentityRecord<ID> {
            record = existing
        } else {
            record = ListIdentityRecord(graph: context.graph)
            context.records[path] = record
        }

        var current: [ListIdentityRecord<ID>.Occurrence: UInt64] = [:]
        var occurrences: [ID: Int] = [:]
        var nodes: [LayoutNode] = []
        let start = data.index(data.startIndex, offsetBy: offsets.lowerBound)
        let end = data.index(start, offsetBy: offsets.count)
        for element in data[start..<end] {
            let id = element[keyPath: key]
            let ordinal = occurrences[id, default: 0]
            occurrences[id] = ordinal + 1
            let key = ListIdentityRecord<ID>.Occurrence(value: id, ordinal: ordinal)
            let slot = record.slot(for: key)
            current[key] = slot
            let childPath = path + "/item" + String(slot)
            let child = context.source(content(element), path: childPath)
            let childInputs = _ViewInputs(context: context, path: childPath)
            let children = Content._makeViewList(view: child, inputs: .init(base: childInputs)).nodes
            for node in children where node.collectionIdentity == nil { node.collectionIdentity = AnyHashable(id) }
            nodes.append(contentsOf: children)
        }
        record.slots = current
        return nodes
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let list = _makeViewList(view: view, inputs: .init(base: inputs))
        return .init(LayoutNode(.stack(.leading, 0), children: list.nodes))
    }

    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs) -> Int? { nil }
}

extension ForEach where Data.Element: Identifiable, ID == Data.Element.ID, Content: View {
    nonisolated public init(_ data: Data, @ViewBuilder content: @escaping (Data.Element) -> Content) {
        self.init(data, key: \.id, content: content)
    }
}

extension ForEach where Data == Range<Int>, ID == Int, Content: View {
    nonisolated public init(_ data: Range<Int>, @ViewBuilder content: @escaping (Int) -> Content) {
        self.init(data, key: \.self, content: content)
    }
}

extension ForEach: LazyStackRows where Content: View {
    var rowCount: Int { data.count }

    func offset(of id: AnyHashable) -> Int? {
        guard let wanted = id.base as? ID else { return nil }
        if let range = data as? Range<Int>, let value = wanted as? Int, range.contains(value), key == \Int.self {
            return value - range.lowerBound
        }
        guard let match = data.firstIndex(where: { $0[keyPath: key] == wanted }) else { return nil }
        return data.distance(from: data.startIndex, to: match)
    }

    func rows(_ range: Range<Int>, inputs: _ViewInputs) -> [LayoutNode] {
        makeRows(range, inputs: inputs)
    }
}
