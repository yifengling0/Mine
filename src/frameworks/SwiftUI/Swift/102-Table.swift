// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation
import AppKit
package import OpenAttributeGraphShims

public struct _TableRowInputs {
    fileprivate let graph: HostingContext
    fileprivate let path: String

    fileprivate func child(_ suffix: String) -> Self { .init(graph: graph, path: path + suffix) }
}
public struct _TableRowOutputs {
    fileprivate var values: [TableRowItem]
}

private enum TableRowItem {
    case value(Any, level: Int? = nil, expansion: TableRowExpansion? = nil)
    case header(AnyView)
}

private struct TableRowExpansion {
    let isExpanded: Bool
    let toggle: () -> Void
}

@MainActor @preconcurrency public protocol TableRowContent<TableRowValue> {
    associatedtype TableRowValue: Identifiable = TableRowBody.TableRowValue
    associatedtype TableRowBody: TableRowContent
    var tableRowBody: TableRowBody { get }
    nonisolated static func _makeRows(content: _GraphValue<Self>, inputs: _TableRowInputs) -> _TableRowOutputs
    nonisolated static func _tableRowCount(inputs: _TableRowInputs) -> Int?
    nonisolated static func _containsOutlineSymbol(inputs: _TableRowInputs) -> Bool
}

extension TableRowContent {
    nonisolated public static func _makeRows(content: _GraphValue<Self>, inputs: _TableRowInputs) -> _TableRowOutputs {
        .init(values: MainActor.assumeIsolated { content.value.value.tableRowBody }.tableRows(inputs))
    }
    nonisolated public static func _tableRowCount(inputs: _TableRowInputs) -> Int? { nil }
    nonisolated public static func _containsOutlineSymbol(inputs: _TableRowInputs) -> Bool { false }

    fileprivate nonisolated func tableRows(_ inputs: _TableRowInputs) -> [TableRowItem] {
        Self._makeRows(content: inputs.graph.source(self, path: inputs.path), inputs: inputs).values
    }
}

extension TableRowContent where TableRowBody == Never {
    public var tableRowBody: Never { preconditionFailure("Table row content has no body") }
}

extension Never: @retroactive Identifiable {
    public var id: Never { preconditionFailure("Never has no identifier") }
}

extension Never: TableRowContent {
    public typealias TableRowValue = Never
    public typealias TableRowBody = Never
    nonisolated public static func _makeRows(content: _GraphValue<Self>, inputs: _TableRowInputs) -> _TableRowOutputs {
        .init(values: [])
    }
}

public struct TableRow<Value: Identifiable>: TableRowContent {
    public typealias TableRowValue = Value
    public typealias TableRowBody = Never
    private let value: Value
    public init(_ value: Value) { self.value = value }
    nonisolated public static func _tableRowCount(inputs: _TableRowInputs) -> Int? { 1 }
    nonisolated public static func _makeRows(content: _GraphValue<Self>, inputs: _TableRowInputs) -> _TableRowOutputs {
        .init(values: [.value(content.value.value.value)])
    }
}

public struct TableForEachContent<Data: RandomAccessCollection>: TableRowContent where Data.Element: Identifiable {
    public typealias TableRowValue = Data.Element
    public typealias TableRowBody = Never
    fileprivate let data: Data

    nonisolated public static func _makeRows(content: _GraphValue<Self>, inputs: _TableRowInputs) -> _TableRowOutputs {
        .init(values: content.value.value.data.map { .value($0) })
    }
}

public struct EmptyTableRowContent<Value: Identifiable>: TableRowContent {
    public typealias TableRowValue = Value
    public typealias TableRowBody = Never
    nonisolated public static func _tableRowCount(inputs: _TableRowInputs) -> Int? { 0 }
    nonisolated public static func _makeRows(content: _GraphValue<Self>, inputs: _TableRowInputs) -> _TableRowOutputs {
        .init(values: [])
    }
}

public struct TableHeaderRowContent<Value: Identifiable, Content: View>: TableRowContent {
    public typealias TableRowValue = Value
    public typealias TableRowBody = Never
    fileprivate let label: Content

    nonisolated public static func _makeRows(content: _GraphValue<Self>, inputs: _TableRowInputs) -> _TableRowOutputs {
        .init(values: [.header(AnyView(content.value.value.label))])
    }
}

public struct OutlineGroup<Data: RandomAccessCollection, ID: Hashable, Parent, Leaf, Subgroup> {
    private let roots: [Data.Element]
    private let identifier: KeyPath<Data.Element, ID>
    private let children: KeyPath<Data.Element, Data?>
    private let content: (Data.Element) -> Leaf

    private init(roots: [Data.Element], id: KeyPath<Data.Element, ID>, children: KeyPath<Data.Element, Data?>,
                 content: @escaping (Data.Element) -> Leaf) {
        self.roots = roots
        self.identifier = id
        self.children = children
        self.content = content
    }
}

public struct OutlineSubgroupChildren: View {
    fileprivate let content: AnyView
    public var body: some View { content }
}

extension OutlineGroup: View where Parent: View, Leaf: View, Subgroup: View {
    public var body: some View { outline(roots, ancestors: []) }

    @MainActor private func outline(_ elements: [Data.Element], ancestors: Set<ID>) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 2) {
            ForEach(elements, id: identifier) { element in
                let id = element[keyPath: identifier]
                if let items = element[keyPath: children], !ancestors.contains(id), ancestors.count < 128 {
                    DisclosureGroup {
                        outline(Array(items), ancestors: ancestors.union([id]))
                    } label: {
                        content(element)
                    }
                } else {
                    content(element)
                }
            }
        })
    }
}

extension OutlineGroup where Parent: View, Leaf == Parent, Subgroup == DisclosureGroup<Parent, OutlineSubgroupChildren> {
    public init<Element>(_ data: Data, id: KeyPath<Element, ID>, children: KeyPath<Element, Data?>,
                         @ViewBuilder content: @escaping (Element) -> Leaf) where Element == Data.Element {
        self.init(roots: Array(data), id: id, children: children, content: content)
    }

    public init<Element>(_ root: Element, id: KeyPath<Element, ID>, children: KeyPath<Element, Data?>,
                         @ViewBuilder content: @escaping (Element) -> Leaf) where Element == Data.Element {
        self.init(roots: [root], id: id, children: children, content: content)
    }
}

extension OutlineGroup where Parent: View, Leaf == Parent, Subgroup == DisclosureGroup<Parent, OutlineSubgroupChildren>,
                             Data.Element: Identifiable, ID == Data.Element.ID {
    public init<Element>(_ data: Data, children: KeyPath<Element, Data?>, @ViewBuilder content: @escaping (Element) -> Leaf)
        where Element == Data.Element, ID == Element.ID, Element: Identifiable {
        self.init(data, id: \.id, children: children, content: content)
    }

    public init<Element>(_ root: Element, children: KeyPath<Element, Data?>, @ViewBuilder content: @escaping (Element) -> Leaf)
        where Element == Data.Element, ID == Element.ID, Element: Identifiable {
        self.init(root, id: \.id, children: children, content: content)
    }
}

private final class TableOutlineRecord<ID: Hashable>: MountedRecord {
    let subgraph: Subgraph
    var expanded: Set<[ID]> = []

    init(graph: Graph) { subgraph = Subgraph(graph: graph) }
    func invalidate() {
        expanded.removeAll()
        subgraph.invalidate()
    }
}

extension OutlineGroup: TableRowContent
    where Data.Element: Identifiable, ID == Data.Element.ID, Parent: TableRowContent,
          Parent == Leaf, Leaf == Subgroup, Data.Element == Parent.TableRowValue {
    public typealias TableRowValue = Leaf.TableRowValue
    public typealias TableRowBody = Never

    nonisolated public static func _containsOutlineSymbol(inputs: _TableRowInputs) -> Bool { true }

    nonisolated public static func _makeRows(content: _GraphValue<Self>, inputs: _TableRowInputs) -> _TableRowOutputs {
        let tree = content.value.value
        let graph = inputs.graph
        let path = inputs.path + "/outline"
        graph.active.insert(path)
        let record: TableOutlineRecord<ID>
        if let previous = graph.records[path] as? TableOutlineRecord<ID> {
            record = previous
        } else {
            record = .init(graph: graph.graph)
            graph.records[path] = record
        }
        var rows: [TableRowItem] = []
        func collect(_ elements: [Data.Element], ancestors: [ID], inputs: _TableRowInputs) {
            for (index, element) in elements.enumerated() {
                let id = element[keyPath: tree.identifier]
                let location = ancestors + [id]
                let childInputs = inputs.child("/branch/\(index)")
                let children = !ancestors.contains(id) && ancestors.count < 128 ? element[keyPath: tree.children] : nil
                let expanded = record.expanded.contains(location)
                let disclosure = children.map { _ in
                    TableRowExpansion(isExpanded: expanded) { [weak graph, weak record] in
                        guard let record else { return }
                        if record.expanded.remove(location) == nil { record.expanded.insert(location) }
                        graph?.notify?()
                    }
                }
                var first = true
                for item in tree.content(element).tableRows(childInputs) {
                    if case let .value(value, _, _) = item {
                        rows.append(.value(value, level: ancestors.count, expansion: first ? disclosure : nil))
                        first = false
                    } else {
                        rows.append(item)
                    }
                }
                if expanded, let children { collect(Array(children), ancestors: location, inputs: childInputs) }
            }
        }
        collect(tree.roots, ancestors: [], inputs: inputs)
        return .init(values: rows)
    }
}

extension OutlineGroup where Data.Element: Identifiable, ID == Data.Element.ID, Parent: TableRowContent,
                             Parent == Leaf, Leaf == Subgroup, Data.Element == Parent.TableRowValue {
    public init<Element>(_ data: Data, children: KeyPath<Element, Data?>)
        where Element: Identifiable, Element == Data.Element, ID == Element.ID, Parent == TableRow<Element> {
        self.init(roots: Array(data), id: \.id, children: children, content: TableRow.init)
    }
    public init<Element>(_ root: Element, children: KeyPath<Element, Data?>)
        where Element: Identifiable, Element == Data.Element, ID == Element.ID, Parent == TableRow<Element> {
        self.init(roots: [root], id: \.id, children: children, content: TableRow.init)
    }
    public init<Element>(_ data: Data, children: KeyPath<Element, Data?>,
                         @TableRowBuilder<Element> content: @escaping (Element) -> Leaf)
        where Element == Data.Element, Element: Identifiable, ID == Element.ID {
        self.init(roots: Array(data), id: \.id, children: children, content: content)
    }
    public init<Element>(_ root: Element, children: KeyPath<Element, Data?>,
                         @TableRowBuilder<Element> content: @escaping (Element) -> Leaf)
        where Element == Data.Element, Element: Identifiable, ID == Element.ID {
        self.init(roots: [root], id: \.id, children: children, content: content)
    }
    public init<Element>(_ data: Data, id: KeyPath<Element, ID>, children: KeyPath<Element, Data?>,
                         @TableRowBuilder<Element> content: @escaping (Element) -> Leaf)
        where Element == Data.Element, Element: Identifiable, ID == Element.ID {
        self.init(roots: Array(data), id: id, children: children, content: content)
    }
    public init<Element>(_ root: Element, id: KeyPath<Element, ID>, children: KeyPath<Element, Data?>,
                         @TableRowBuilder<Element> content: @escaping (Element) -> Leaf)
        where Element == Data.Element, Element: Identifiable, ID == Element.ID {
        self.init(roots: [root], id: id, children: children, content: content)
    }
}

extension Section: TableRowContent
    where Parent: TableRowContent, Content: TableRowContent, Footer: TableRowContent,
          Parent.TableRowValue == Content.TableRowValue, Parent.TableRowValue == Footer.TableRowValue {
    public typealias TableRowValue = Content.TableRowValue
    public typealias TableRowBody = Never

    nonisolated public static func _makeRows(content: _GraphValue<Self>, inputs: _TableRowInputs) -> _TableRowOutputs {
        let section = content.value.value
        return .init(values: section.header.tableRows(inputs.child("/header"))
            + section.content.tableRows(inputs.child("/section"))
            + section.footer.tableRows(inputs.child("/footer")))
    }
}

extension Section
    where Parent: TableRowContent, Content: TableRowContent, Footer: TableRowContent,
          Parent.TableRowValue == Content.TableRowValue, Parent.TableRowValue == Footer.TableRowValue {
    public init<Value: Identifiable, Header: View>(@TableRowBuilder<Value> content: () -> Content,
        @ViewBuilder header: () -> Header)
        where Parent == TableHeaderRowContent<Value, Header>, Footer == EmptyTableRowContent<Value> {
        self.init(header: .init(label: header()), content: content(), footer: .init(), isExpanded: nil)
    }

    public init<Value: Identifiable, S: StringProtocol>(_ title: S, @TableRowBuilder<Value> content: () -> Content)
        where Parent == TableHeaderRowContent<Value, Text>, Footer == EmptyTableRowContent<Value> {
        self.init(header: .init(label: Text(verbatim: String(title))), content: content(), footer: .init(), isExpanded: nil)
    }
}

extension ForEach: TableRowContent where Content: TableRowContent {
    public typealias TableRowValue = Content.TableRowValue
    public typealias TableRowBody = Never
    nonisolated public static func _makeRows(content: _GraphValue<Self>, inputs: _TableRowInputs) -> _TableRowOutputs {
        let provider = content.value.value
        return .init(values: provider.data.enumerated().flatMap { index, element in
            provider.content(element).tableRows(inputs.child("/item/\(index)"))
        })
    }
}

extension ForEach where Content: TableRowContent {
    nonisolated public init<R>(_ data: Data, id: KeyPath<Data.Element, ID>,
                               @TableRowBuilder<R> content: @escaping (Data.Element) -> Content)
        where R == Content.TableRowValue {
        self.init(data, key: id, content: content)
    }
}

extension ForEach where Content: TableRowContent, Data.Element: Identifiable, ID == Data.Element.ID {
    nonisolated public init<R>(_ data: Data, @TableRowBuilder<R> content: @escaping (Data.Element) -> Content)
        where R == Content.TableRowValue {
        self.init(data, key: \.id, content: content)
    }
}

@frozen public struct TupleTableRowContent<Value: Identifiable, T>: TableRowContent {
    public typealias TableRowValue = Value
    public typealias TableRowBody = Never
    public var value: T
    nonisolated public static func _makeRows(content: _GraphValue<Self>, inputs: _TableRowInputs) -> _TableRowOutputs {
        .init(values: Mirror(reflecting: content.value.value.value).children.enumerated().flatMap { index, child in
            (child.value as? any TableRowContent)?.tableRows(inputs.child("/tuple/\(index)")) ?? []
        })
    }
}

@resultBuilder public struct TableRowBuilder<Value: Identifiable> {
    public static func buildBlock() -> EmptyTableRowContent<Value> { .init() }
    public static func buildExpression<Row: TableRowContent>(_ row: Row) -> Row where Row.TableRowValue == Value { row }
    public static func buildBlock<Row: TableRowContent>(_ row: Row) -> Row where Row.TableRowValue == Value { row }
    public static func buildBlock<each Row: TableRowContent>(_ rows: repeat each Row)
        -> TupleTableRowContent<Value, (repeat each Row)> {
        .init(value: (repeat each rows))
    }
}

public struct _TableColumnInputs {
    fileprivate let graph: HostingContext
    fileprivate let path: String
}
public struct _TableColumnOutputs {
    fileprivate var columns: [TableColumnLayout]
}

@MainActor @preconcurrency public protocol TableColumnContent<TableRowValue, TableColumnSortComparator> {
    associatedtype TableRowValue: Identifiable = TableColumnBody.TableRowValue
    associatedtype TableColumnSortComparator: SortComparator = TableColumnBody.TableColumnSortComparator
    associatedtype TableColumnBody: TableColumnContent
    nonisolated var tableColumnBody: TableColumnBody { get }
    nonisolated static func _makeContent(content: _GraphValue<Self>, inputs: _TableColumnInputs) -> _TableColumnOutputs
    nonisolated static func _tableColumnCount(inputs: _TableColumnInputs) -> Int?
}

extension TableColumnContent {
    nonisolated public static func _tableColumnCount(inputs: _TableColumnInputs) -> Int? { nil }

    fileprivate nonisolated func tableColumns(_ inputs: _TableColumnInputs) -> [TableColumnLayout] {
        Self._makeContent(content: inputs.graph.source(self, path: inputs.path), inputs: inputs).columns
    }
}

extension TableColumnContent where TableColumnBody.TableRowValue == TableRowValue,
                                   TableColumnBody.TableColumnSortComparator == TableColumnSortComparator {
    nonisolated public static func _makeContent(content: _GraphValue<Self>, inputs: _TableColumnInputs) -> _TableColumnOutputs {
        .init(columns: content.value.value.tableColumnBody.tableColumns(inputs))
    }
}

extension TableColumnContent where TableColumnBody == Never {
    nonisolated public var tableColumnBody: Never { preconditionFailure("Table column content has no body") }
}

extension Never: TableColumnContent {
    public typealias TableColumnSortComparator = Never
    public typealias TableColumnBody = Never
    nonisolated public static func _makeContent(content: _GraphValue<Self>, inputs: _TableColumnInputs) -> _TableColumnOutputs {
        .init(columns: [])
    }
}

private struct TableColumnWidths {
    var minimum: CGFloat = 40
    var ideal: CGFloat = 120
    var maximum: CGFloat = .infinity

    init(minimum: CGFloat? = nil, ideal: CGFloat? = nil, maximum: CGFloat? = nil) {
        let minWidth = minimum.flatMap { $0.isFinite ? max(0, $0) : nil } ?? 40
        let maxWidth = maximum.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? .infinity
        self.minimum = min(minWidth, maxWidth)
        self.maximum = maxWidth
        let preferred = ideal.flatMap { $0.isFinite ? $0 : nil } ?? 120
        self.ideal = min(maxWidth, max(self.minimum, preferred))
    }
}

private struct TableColumnLayout {
    let header: AnyView
    let body: (Any) -> AnyView?
    let sort: Any?
    let widths: TableColumnWidths
    var alignment: HorizontalAlignment = .leading
}

public struct TableColumn<RowValue: Identifiable, Sort: SortComparator, Content: View, Label: View>: TableColumnContent {
    public typealias TableRowValue = RowValue
    public typealias TableColumnSortComparator = Sort
    public typealias TableColumnBody = Never
    private let label: Label
    private let content: (RowValue) -> Content
    private let comparator: Sort?
    private var widths = TableColumnWidths()

    private nonisolated init(label: Label, comparator: Sort? = nil, content: @escaping (RowValue) -> Content) {
        self.label = label
        self.comparator = comparator
        self.content = content
    }

    nonisolated public static func _tableColumnCount(inputs: _TableColumnInputs) -> Int? { 1 }
    nonisolated public static func _makeContent(content: _GraphValue<Self>, inputs: _TableColumnInputs) -> _TableColumnOutputs {
        let column = content.value.value
        return .init(columns: [.init(header: AnyView(column.label),
            body: { ($0 as? RowValue).map { AnyView(column.content($0)) } },
            sort: column.comparator, widths: column.widths)])
    }

    nonisolated public func width(_ width: CGFloat? = nil) -> Self {
        self.width(min: width, ideal: width, max: width)
    }
    nonisolated public func width(min: CGFloat? = nil, ideal: CGFloat? = nil, max: CGFloat? = nil) -> Self {
        var column = self
        column.widths = .init(minimum: min, ideal: ideal, maximum: max)
        return column
    }
}

extension TableColumn where Sort == Never, Label == Text {
    nonisolated public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: @escaping (RowValue) -> Content) {
        self.init(label: Text(titleKey), content: content)
    }
    @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, @ViewBuilder content: @escaping (RowValue) -> Content) {
        self.init(label: Text(verbatim: String(title)), content: content)
    }
    nonisolated public init(_ text: Text, @ViewBuilder content: @escaping (RowValue) -> Content) {
        self.init(label: text, content: content)
    }
    nonisolated public init(_ titleKey: LocalizedStringKey, value: KeyPath<RowValue, String>) where Content == Text {
        self.init(label: Text(titleKey)) { Text(verbatim: $0[keyPath: value]) }
    }
    @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, value: KeyPath<RowValue, String>) where Content == Text {
        self.init(label: Text(verbatim: String(title))) { Text(verbatim: $0[keyPath: value]) }
    }
}

extension TableColumn where RowValue == Sort.Compared, Label == Text {
    nonisolated public init(_ titleKey: LocalizedStringKey, sortUsing comparator: Sort, @ViewBuilder content: @escaping (RowValue) -> Content) {
        self.init(label: Text(titleKey), comparator: comparator, content: content)
    }
    @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, sortUsing comparator: Sort, @ViewBuilder content: @escaping (RowValue) -> Content) {
        self.init(label: Text(verbatim: String(title)), comparator: comparator, content: content)
    }
    nonisolated public init(_ text: Text, sortUsing comparator: Sort, @ViewBuilder content: @escaping (RowValue) -> Content) {
        self.init(label: text, comparator: comparator, content: content)
    }
}

extension TableColumn where Sort == KeyPathComparator<RowValue>, Label == Text {
    public init<V: Comparable>(_ titleKey: LocalizedStringKey, value: KeyPath<RowValue, V>,
                               @ViewBuilder content: @escaping (RowValue) -> Content) {
        self.init(label: Text(titleKey), comparator: .init(value), content: content)
    }
    @_disfavoredOverload public init<S: StringProtocol, V: Comparable>(_ title: S, value: KeyPath<RowValue, V>,
                                                                     @ViewBuilder content: @escaping (RowValue) -> Content) {
        self.init(label: Text(verbatim: String(title)), comparator: .init(value), content: content)
    }
    public init<V, C: SortComparator>(_ titleKey: LocalizedStringKey, value: KeyPath<RowValue, V>, comparator: C,
                                    @ViewBuilder content: @escaping (RowValue) -> Content) where V == C.Compared {
        self.init(label: Text(titleKey), comparator: .init(value, comparator: comparator), content: content)
    }
    public init(_ titleKey: LocalizedStringKey, value: KeyPath<RowValue, String>,
                comparator: String.StandardComparator = .localizedStandard) where Content == Text {
        self.init(label: Text(titleKey), comparator: .init(value, comparator: comparator)) { Text(verbatim: $0[keyPath: value]) }
    }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, value: KeyPath<RowValue, String>,
                                                       comparator: String.StandardComparator = .localizedStandard) where Content == Text {
        self.init(label: Text(verbatim: String(title)), comparator: .init(value, comparator: comparator)) { Text(verbatim: $0[keyPath: value]) }
    }
}

public struct TableColumnAlignment: Hashable, Sendable {
    fileprivate let fraction: Int
    public static var automatic: Self { .init(fraction: 0) }
    public static var leading: Self { .init(fraction: 0) }
    public static var center: Self { .init(fraction: 1) }
    public static var trailing: Self { .init(fraction: 2) }
    public static var numeric: Self { trailing }

    fileprivate var horizontal: HorizontalAlignment {
        fraction == 0 ? .leading : fraction == 1 ? .center : .trailing
    }
}

private struct AlignedTableColumns<Base: TableColumnContent>: TableColumnContent {
    typealias TableRowValue = Base.TableRowValue
    typealias TableColumnSortComparator = Base.TableColumnSortComparator
    typealias TableColumnBody = Never
    let base: Base
    let alignment: TableColumnAlignment

    nonisolated static func _makeContent(content: _GraphValue<Self>, inputs: _TableColumnInputs) -> _TableColumnOutputs {
        let value = content.value.value
        var items = value.base.tableColumns(inputs)
        for index in items.indices { items[index].alignment = value.alignment.horizontal }
        return .init(columns: items)
    }
}

extension TableColumnContent {
    public func alignment(_ alignment: TableColumnAlignment) -> some TableColumnContent<TableRowValue, TableColumnSortComparator> {
        AlignedTableColumns(base: self, alignment: alignment)
    }
}

@frozen public struct TupleTableColumnContent<RowValue: Identifiable, Sort: SortComparator, T>: TableColumnContent {
    public typealias TableRowValue = RowValue
    public typealias TableColumnSortComparator = Sort
    public typealias TableColumnBody = Never
    public var value: T

    nonisolated public static func _makeContent(content: _GraphValue<Self>, inputs: _TableColumnInputs) -> _TableColumnOutputs {
        .init(columns: Mirror(reflecting: content.value.value.value).children.flatMap {
            ($0.value as? any TableColumnContent)?.tableColumns(inputs) ?? []
        })
    }
}

@resultBuilder public struct TableColumnBuilder<RowValue: Identifiable, Sort: SortComparator> {
    public static func buildExpression<C: TableColumnContent>(_ column: C) -> C
        where C.TableRowValue == RowValue, C.TableColumnSortComparator == Sort { column }
    @_disfavoredOverload public static func buildExpression<C: TableColumnContent>(_ column: C) -> C
        where C.TableRowValue == RowValue, C.TableColumnSortComparator == Never { column }
    public static func buildBlock<C: TableColumnContent>(_ column: C) -> C
        where C.TableRowValue == RowValue, C.TableColumnSortComparator == Sort { column }
    @_disfavoredOverload public static func buildBlock<C: TableColumnContent>(_ column: C) -> C
        where C.TableRowValue == RowValue, C.TableColumnSortComparator == Never { column }
    public static func buildBlock<each C: TableColumnContent>(_ columns: repeat each C)
        -> TupleTableColumnContent<RowValue, Sort, (repeat each C)> {
        .init(value: (repeat each columns))
    }
}

public struct Table<Value, Rows: TableRowContent, Columns: TableColumnContent>: PrimitiveView
    where Value == Rows.TableRowValue, Value == Columns.TableRowValue {
    private let rows: Rows
    private let columns: Columns
    private let selection: CollectionSelection<Value.ID>?
    private let selectSort: ((Any, Bool) -> SortOrder?)?

    private nonisolated init(rows: Rows, columns: Columns, selection: Binding<Value.ID?>? = nil,
                             multiSelection: Binding<Set<Value.ID>>? = nil,
                             sort: ((Any, Bool) -> SortOrder?)? = nil) {
        self.rows = rows
        self.columns = columns
        selectSort = sort
        self.selection = selection.map(CollectionSelection.init) ?? multiSelection.map(CollectionSelection.init)
    }

    private nonisolated static func bindSort<Sort: SortComparator>(_ order: Binding<[Sort]>) -> (Any, Bool) -> SortOrder? {
        { value, activate in
            guard let comparator = value as? Sort else { return nil }
            var active = order.wrappedValue.first
            active?.order = comparator.order
            let isActive = active == comparator
            let current = isActive ? order.wrappedValue.first?.order : nil
            if activate {
                var next = comparator
                if let current { next.order = current == .forward ? .reverse : .forward }
                order.wrappedValue = [next]
            }
            return current
        }
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let table = view.value.value
        let graph = inputs.context
        let path = inputs.path
        let columns = table.columns.tableColumns(.init(graph: graph, path: path + "/columns"))
        let values = table.rows.tableRows(.init(graph: graph, path: path + "/row-values"))
        guard !columns.isEmpty else { return .init(LayoutNode(.empty)) }

        func cell(_ view: AnyView, _ cellPath: String) -> LayoutNode {
            AnyView._makeView(view: graph.source(view, path: cellPath),
                              inputs: .init(context: graph, path: cellPath)).node
        }
        func action(_ path: String, _ node: LayoutNode, _ activate: @escaping () -> Void) -> LayoutNode {
            let button = ButtonPresentation(path: path, action: activate, inset: .zero,
                                            bezel: false, border: .automatic, repeats: false)
            let control = LayoutNode(.button(button), children: [node])
            control.focusTarget = FocusTarget(path: path, enabled: true, activate: activate)
            return control
        }
        let headerCells = columns.enumerated().map { index, column in
            let headerPath = path + "/header/\(index)"
            let label = cell(column.header, headerPath)
            label.accessibility.added.insert(.isHeader)
            guard let sort = table.selectSort, let comparator = column.sort else { return label }
            let direction = sort(comparator, false)
            let marker = direction.map { cell(AnyView(Text(verbatim: $0 == .forward ? "▴" : "▾")), headerPath + "/sort") }
            let item = marker.map { LayoutNode(.row(.center, 4), children: [label, $0]) } ?? label
            return action(headerPath, item) { [weak graph] in
                _ = sort(comparator, true)
                graph?.notify?()
            }
        }

        let recordPath = path + "/table-identity"
        graph.active.insert(recordPath)
        let identities: ListIdentityRecord<Value.ID>
        if let mounted = graph.records[recordPath] as? ListIdentityRecord<Value.ID> {
            identities = mounted
        } else {
            identities = .init(graph: graph.graph)
            graph.records[recordPath] = identities
        }
        let environment = graph.environment
        let alternating = environment.alternatingRowBackgroundBehavior
            .applies(styleDefault: environment.tableStyle?.alternates == true)
        let ink = environment.tintColor ?? .accentColor
        var slots: [ListIdentityRecord<Value.ID>.Occurrence: UInt64] = [:]
        var occurrences: [Value.ID: Int] = [:]
        let body = values.enumerated().compactMap { index, item -> LayoutNode? in
            if case let .header(label) = item {
                let heading = cell(label, path + "/section/\(index)")
                heading.accessibility.added.insert(.isHeader)
                return LayoutNode(.padding(.init(top: 4, leading: 6, bottom: 4, trailing: 6)),
                                  children: [heading])
            }
            guard case let .value(rawValue, level, expansion) = item, let value = rawValue as? Value else { return nil }
            let ordinal = occurrences[value.id, default: 0]
            occurrences[value.id] = ordinal + 1
            let identity = ListIdentityRecord<Value.ID>.Occurrence(value: value.id, ordinal: ordinal)
            let slot = identities.slot(for: identity)
            slots[identity] = slot
            let rowPath = path + "/row/\(slot)"
            let children = columns.enumerated().map { index, column -> LayoutNode in
                guard let view = column.body(value) else { return LayoutNode(.empty) }
                let content = cell(view, rowPath + "/\(index)")
                guard index == 0, let level else { return content }
                var leading = CGFloat(level) * 14
                var node = content
                if let expansion {
                    let controlPath = rowPath + "/disclosure"
                    let mark = expansion.isExpanded ? "▾" : "▸"
                    let control = action(controlPath, cell(AnyView(Text(verbatim: mark)), controlPath), expansion.toggle)
                    control.accessibility.label = expansion.isExpanded ? "Collapse" : "Expand"
                    node = LayoutNode(.row(.center, 4), children: [control, content])
                } else {
                    leading += 14
                }
                return LayoutNode(.padding(.init(top: 0, leading: leading, bottom: 0, trailing: 0)), children: [node])
            }
            var row = tableRow(children, columns: columns, header: false)
            if table.selection?.contains(value.id) == true {
                let background = LayoutNode(.color(ink.red, ink.green, ink.blue, 0.22))
                row = LayoutNode(.secondaryLayer(.center, true), children: [background, row])
            } else if alternating && index.isMultiple(of: 2) {
                let background = LayoutNode(.color(0.5, 0.5, 0.5, 0.08))
                row = LayoutNode(.secondaryLayer(.center, true), children: [background, row])
            }
            if let selection = table.selection {
                row = action(rowPath, row) { [weak graph] in
                    selection.select(value.id)
                    graph?.notify?()
                }
            }
            row.collectionIdentity = AnyHashable(value.id)
            environment.collectionMenu?.attach(to: row, id: value.id, selection: table.selection, environment: environment)
            return row
        }
        identities.slots = slots
        let header = tableRow(headerCells, columns: columns, header: true)
        let scroll = graph.scrollView(path: path + "/body").node(nodes: body, axes: .vertical,
            showsIndicators: true, spacing: 0, direction: environment.layoutDirection,
            contextMenuProvider: environment.collectionMenu.map { menu in { menu.render([], environment) } })
        let content = LayoutNode(.stack(.leading, 0), children: [header, LayoutNode(.divider), scroll])
        guard let style = environment.tableStyle else { return .init(content) }
        let styled = style.body(TableStyleConfiguration(content: TableStyleContent(node: content)))
        return .init(cell(styled, path + "/style"))
    }
}

@MainActor @preconcurrency public protocol TableStyle {
    associatedtype Body: View
    typealias Configuration = TableStyleConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}

public struct TableStyleConfiguration {
    fileprivate let content: TableStyleContent
}

private struct TableStyleContent: PrimitiveView {
    let node: LayoutNode

    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        .init(view.value.value.node)
    }
}

private struct AppliedTableStyle {
    let alternates: Bool
    let body: (TableStyleConfiguration) -> AnyView
}

private enum TableStyleKey: EnvironmentKey { static var defaultValue: AppliedTableStyle? { nil } }

extension EnvironmentValues {
    fileprivate var tableStyle: AppliedTableStyle? {
        get { self[TableStyleKey.self] }
        set { self[TableStyleKey.self] = newValue }
    }
}

public struct BorderedTableStyle: TableStyle {
    fileprivate let alternates: Bool
    public init() { self.init(alternatesRowBackgrounds: false) }
    public init(alternatesRowBackgrounds: Bool) { alternates = alternatesRowBackgrounds }
    public func makeBody(configuration: Configuration) -> some View {
        configuration.content.overlay(Rectangle().stroke(Color.gray.opacity(0.45), lineWidth: 1))
    }
}

public struct InsetTableStyle: TableStyle {
    fileprivate let alternates: Bool
    public init() { self.init(alternatesRowBackgrounds: false) }
    public init(alternatesRowBackgrounds: Bool) { alternates = alternatesRowBackgrounds }
    public func makeBody(configuration: Configuration) -> some View { configuration.content.padding(5) }
}

public struct AutomaticTableStyle: TableStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { configuration.content }
}

extension TableStyle where Self == BorderedTableStyle {
    public static var bordered: Self { .init() }
    public static func bordered(alternatesRowBackgrounds: Bool) -> Self { .init(alternatesRowBackgrounds: alternatesRowBackgrounds) }
}
extension TableStyle where Self == InsetTableStyle {
    public static var inset: Self { .init() }
    public static func inset(alternatesRowBackgrounds: Bool) -> Self { .init(alternatesRowBackgrounds: alternatesRowBackgrounds) }
}
extension TableStyle where Self == AutomaticTableStyle {
    public static var automatic: Self { .init() }
}

extension View {
    nonisolated public func tableStyle<S: TableStyle>(_ style: S) -> some View {
        let alternates = (style as? BorderedTableStyle)?.alternates ?? (style as? InsetTableStyle)?.alternates ?? false
        let applied = AppliedTableStyle(alternates: alternates) { configuration in
            MainActor.assumeIsolated { AnyView(style.makeBody(configuration: configuration)) }
        }
        return modifier(_EnvironmentKeyWritingModifier(keyPath: \.tableStyle, value: applied))
    }
}

extension Table {
    nonisolated public init(@TableColumnBuilder<Value, Never> columns: () -> Columns, @TableRowBuilder<Value> rows: () -> Rows) {
        self.init(rows: rows(), columns: columns())
    }
    nonisolated public init(selection: Binding<Value.ID?>, @TableColumnBuilder<Value, Never> columns: () -> Columns,
                            @TableRowBuilder<Value> rows: () -> Rows) {
        self.init(rows: rows(), columns: columns(), selection: selection)
    }
    nonisolated public init(selection: Binding<Set<Value.ID>>, @TableColumnBuilder<Value, Never> columns: () -> Columns,
                            @TableRowBuilder<Value> rows: () -> Rows) {
        self.init(rows: rows(), columns: columns(), multiSelection: selection)
    }
    nonisolated public init<Sort>(sortOrder: Binding<[Sort]>, @TableColumnBuilder<Value, Sort> columns: () -> Columns,
                                  @TableRowBuilder<Value> rows: () -> Rows)
        where Sort: SortComparator, Value == Sort.Compared {
        self.init(rows: rows(), columns: columns(), sort: Self.bindSort(sortOrder))
    }
    nonisolated public init<Sort>(selection: Binding<Value.ID?>, sortOrder: Binding<[Sort]>,
                                  @TableColumnBuilder<Value, Sort> columns: () -> Columns, @TableRowBuilder<Value> rows: () -> Rows)
        where Sort: SortComparator, Value == Sort.Compared {
        self.init(rows: rows(), columns: columns(), selection: selection, sort: Self.bindSort(sortOrder))
    }
    nonisolated public init<Sort>(selection: Binding<Set<Value.ID>>, sortOrder: Binding<[Sort]>,
                                  @TableColumnBuilder<Value, Sort> columns: () -> Columns, @TableRowBuilder<Value> rows: () -> Rows)
        where Sort: SortComparator, Value == Sort.Compared {
        self.init(rows: rows(), columns: columns(), multiSelection: selection, sort: Self.bindSort(sortOrder))
    }
    nonisolated public init<Data>(_ data: Data, @TableColumnBuilder<Value, Never> columns: () -> Columns)
        where Rows == TableForEachContent<Data>, Data: RandomAccessCollection, Columns.TableRowValue == Data.Element {
        self.init(rows: .init(data: data), columns: columns())
    }
    nonisolated public init<Data>(_ data: Data, selection: Binding<Value.ID?>,
                                  @TableColumnBuilder<Value, Never> columns: () -> Columns)
        where Rows == TableForEachContent<Data>, Data: RandomAccessCollection, Columns.TableRowValue == Data.Element {
        self.init(rows: .init(data: data), columns: columns(), selection: selection)
    }
    nonisolated public init<Data>(_ data: Data, selection: Binding<Set<Value.ID>>,
                                  @TableColumnBuilder<Value, Never> columns: () -> Columns)
        where Rows == TableForEachContent<Data>, Data: RandomAccessCollection, Columns.TableRowValue == Data.Element {
        self.init(rows: .init(data: data), columns: columns(), multiSelection: selection)
    }
    nonisolated public init<Data, Sort>(_ data: Data, sortOrder: Binding<[Sort]>,
                                        @TableColumnBuilder<Value, Sort> columns: () -> Columns)
        where Rows == TableForEachContent<Data>, Data: RandomAccessCollection, Sort: SortComparator,
              Columns.TableRowValue == Data.Element, Data.Element == Sort.Compared {
        self.init(rows: .init(data: data), columns: columns(), sort: Self.bindSort(sortOrder))
    }
    nonisolated public init<Data, Sort>(_ data: Data, selection: Binding<Value.ID?>, sortOrder: Binding<[Sort]>,
                                        @TableColumnBuilder<Value, Sort> columns: () -> Columns)
        where Rows == TableForEachContent<Data>, Data: RandomAccessCollection, Sort: SortComparator,
              Columns.TableRowValue == Data.Element, Data.Element == Sort.Compared {
        self.init(rows: .init(data: data), columns: columns(), selection: selection, sort: Self.bindSort(sortOrder))
    }
    nonisolated public init<Data, Sort>(_ data: Data, selection: Binding<Set<Value.ID>>, sortOrder: Binding<[Sort]>,
                                        @TableColumnBuilder<Value, Sort> columns: () -> Columns)
        where Rows == TableForEachContent<Data>, Data: RandomAccessCollection, Sort: SortComparator,
              Columns.TableRowValue == Data.Element, Data.Element == Sort.Compared {
        self.init(rows: .init(data: data), columns: columns(), multiSelection: selection, sort: Self.bindSort(sortOrder))
    }
}

private func tableRow(_ cells: [LayoutNode], columns: [TableColumnLayout], header: Bool) -> LayoutNode {
    LayoutNode(.custom { _, proposal, direction in
        var widths = columns.map(\.widths.ideal)
        let natural = widths.reduce(0, +)
        let target = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? natural
        let grow = target >= natural
        let available = columns.enumerated().map { index, column in
            grow ? column.widths.maximum - widths[index] : widths[index] - column.widths.minimum
        }
        let total = widths.reduce(0, +)
        let desired = abs(target - total)
        var active = available.indices.filter { available[$0] > 0 }
        var remaining = desired
        while remaining > 0.01 && !active.isEmpty {
            let portion = remaining / CGFloat(active.count)
            var consumed: CGFloat = 0
            for index in active {
                let prescribed = columns[index].widths
                let capacity = grow ? prescribed.maximum - widths[index] : widths[index] - prescribed.minimum
                let applied = min(portion, capacity)
                widths[index] += grow ? applied : -applied
                consumed += applied
            }
            remaining = max(0, remaining - consumed)
            if consumed <= .ulpOfOne { break }
            active = active.filter { grow ? widths[$0] < columns[$0].widths.maximum : widths[$0] > columns[$0].widths.minimum }
        }
        let width = widths.reduce(0, +)
        let sizes = cells.enumerated().map { index, cell in
            cell.measure(width: max(0, widths[index] - 12), height: nil, direction: direction)
        }
        let height = max(header ? 25 : 22, (sizes.map(\.height).max() ?? 0) + 8)
        var left: CGFloat = 0
        for (index, cell) in cells.enumerated() {
            let size = sizes[index]
            let gap = max(0, widths[index] - 12 - size.width)
            let x = left + 6 + gap * columns[index].alignment.fraction
            cell.frame.origin = CGPoint(x: direction == .rightToLeft ? width - x - size.width : x,
                                         y: (height - size.height) / 2)
            left += widths[index]
        }
        return CGSize(width: width, height: height)
    }, children: cells)
}
