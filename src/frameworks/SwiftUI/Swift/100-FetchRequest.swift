// SPDX-License-Identifier: MIT -- Core Data fetch request integration for the view graph.
public import CoreData
public import Foundation
package import OpenAttributeGraphShims

private struct ManagedObjectContextKey: EnvironmentKey {
    static let defaultValue: NSManagedObjectContext? = nil
}

extension EnvironmentValues {
    /// The managed object context inherited by descendant views. Modern Core
    /// Data SwiftUI clients read this through `@Environment(\.managedObjectContext)`.
    public var managedObjectContext: NSManagedObjectContext? {
        get { self[ManagedObjectContextKey.self] }
        set { self[ManagedObjectContextKey.self] = newValue }
    }
}

/// A property wrapper that fetches managed objects for the current view and
/// invalidates the view when the context reports changes.
@propertyWrapper
public struct FetchRequest<Result: NSManagedObject>: DynamicProperty {
    public var fetchRequest: NSFetchRequest<Result>
    private var results: [Result] = []
    private var watched: MountedNotification?
    private var animation: Animation?

    public init(fetchRequest: NSFetchRequest<Result>, animation: Animation? = nil) {
        self.fetchRequest = fetchRequest
        self.animation = animation
    }

    public init(sortDescriptors: [NSSortDescriptor], predicate: NSPredicate? = nil,
                animation: Animation? = nil) {
        let request = NSFetchRequest<Result>(entityName: String(describing: Result.self))
        request.sortDescriptors = fetchRequestArray(sortDescriptors)
        request.predicate = predicate
        self.init(fetchRequest: request, animation: animation)
    }

    public init(entity: NSEntityDescription, sortDescriptors: [NSSortDescriptor],
                predicate: NSPredicate? = nil, animation: Animation? = nil) {
        let request = NSFetchRequest<Result>(entityName: entity.name)
        request.entity = entity
        request.sortDescriptors = fetchRequestArray(sortDescriptors)
        request.predicate = predicate
        self.init(fetchRequest: request, animation: animation)
    }

    public var wrappedValue: [Result] {
        _ = watched?.version.value
        return results
    }

    public var projectedValue: FetchRequest<Result> { self }

    public static func _makeProperty<V>(in buffer: inout _DynamicPropertyBuffer,
                                        container: _GraphValue<V>, fieldOffset: Int,
                                        inputs: inout _GraphInputs) {
        let context = inputs.context
        let path = inputs.path
        buffer.updates.append { pointer in
            let field = pointer.advanced(by: fieldOffset).assumingMemoryBound(to: Self.self)
            field.pointee.update(path: path, context: context)
        }
    }

    private mutating func update(path: String, context: HostingContext) {
        guard let managedContext = BodyUpdate.environment?.managedObjectContext else {
            results = []
            watched = nil
            return
        }
        let key = path + "/fetchrequest:" + String(describing: Result.self)
        context.active.insert(key)
        let changeName = NSNotification.Name.NSManagedObjectContextObjectsDidChange.rawValue
        let notification: MountedNotification
        if let existing = context.records[key] as? MountedNotification,
           existing.matches(changeName, object: managedContext) {
            notification = existing
        } else {
            notification = MountedNotification(context: context,
                                               name: changeName,
                                               object: managedContext, path: key)
            context.records[key] = notification
        }
        watched = notification
        _ = notification.version.value
        if fetchRequest.entity == nil {
            fetchRequest.entity = NSEntityDescription.entity(forEntityName: String(describing: Result.self),
                                                             in: managedContext)
        }
        results = (try? managedContext.fetch(fetchRequest)) ?? []
    }
}

private func fetchRequestArray(_ descriptors: [NSSortDescriptor]) -> NSArray {
    let array = NSMutableArray()!
    for descriptor in descriptors { array.add(descriptor) }
    return array
}

package final class MountedNotification: NSObject, MountedRecord {
    package let subgraph: Subgraph
    let version: Attribute<UInt64>
    private let name: String
    private weak var object: AnyObject?
    private weak var context: HostingContext?
    private var token: NSObjectProtocol?

    init(context: HostingContext, name: String, object: AnyObject, path: String) {
        subgraph = Subgraph(graph: context.graph)
        version = subgraph.apply { Attribute(value: 0) }
        self.name = name
        self.object = object
        self.context = context
        super.init()
        token = NSNotificationCenter.default().addObserver(forName: name, object: object, queue: nil) {
            [weak self] _ in
            guard let self else { return }
            self.version.value &+= 1
            self.context?.notify?()
        }
    }

    func matches(_ name: String, object: AnyObject) -> Bool {
        self.name == name && self.object === object
    }

    package func invalidate() {
        if let token { NSNotificationCenter.default().removeObserver(token) }
        token = nil
        context = nil
        subgraph.invalidate()
    }
}
