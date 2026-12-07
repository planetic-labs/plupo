import Carbon
import Foundation

@MainActor
final class CarbonHotKeyRegistry {
    typealias Action = ShelfShortcut.HotKeyAction
    typealias Binding = (key: UInt32, modifiers: UInt32)

    private nonisolated struct Registration {
        let binding: Binding
        let reference: EventHotKeyRef
    }

    private nonisolated final class EventDelivery: Sendable {
        let handle: @MainActor @Sendable (Action) -> Void

        init(_ handle: @escaping @MainActor @Sendable (Action) -> Void) {
            self.handle = handle
        }
    }

    private nonisolated static let signature: OSType = 0x504C5550
    private let delivery: EventDelivery
    private var registrations: [Action: Registration] = [:]
    private var handler: EventHandlerRef?

    init(onRelease: @escaping @MainActor @Sendable (Action) -> Void) {
        delivery = EventDelivery(onRelease)
    }

    func contains(_ action: Action) -> Bool { registrations[action] != nil }

    func register(_ binding: Binding, for action: Action) -> Bool {
        if let current = registrations[action], current.binding == binding { return true }
        var reference: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: action.rawValue)
        guard prepare(),
              RegisterEventHotKey(binding.key, binding.modifiers, id, GetApplicationEventTarget(), 0, &reference) == noErr,
              let reference else { return false }
        if let previous = registrations.updateValue(Registration(binding: binding, reference: reference), forKey: action) {
            UnregisterEventHotKey(previous.reference)
        }
        return true
    }

    func unregister(_ action: Action) {
        if let previous = registrations.removeValue(forKey: action) {
            UnregisterEventHotKey(previous.reference)
        }
    }

    func stop() {
        for action in Array(registrations.keys) { unregister(action) }
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    func prepare() -> Bool {
        if handler != nil { return true }
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        let context = Unmanaged.passUnretained(delivery).toOpaque()
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == CarbonHotKeyRegistry.signature,
                  let action = Action(rawValue: id.id), let context else { return OSStatus(eventNotHandledErr) }
            let delivery = Unmanaged<EventDelivery>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { delivery.handle(action) }
            return noErr
        }, 1, &event, context, &handler)
        return status == noErr
    }
}
