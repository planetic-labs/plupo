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
        let handle: @MainActor @Sendable (Action, TimeInterval) -> Void

        init(_ handle: @escaping @MainActor @Sendable (Action, TimeInterval) -> Void) {
            self.handle = handle
        }
    }

    private nonisolated static let signature: OSType = 0x504C5550
    private let delivery: EventDelivery
    private var registrations: [Action: Registration] = [:]
    private var pressedAt: [Action: TimeInterval] = [:]
    private var handler: EventHandlerRef?

    init(onRelease: @escaping @MainActor @Sendable (Action, TimeInterval) -> Void) {
        delivery = EventDelivery(onRelease)
    }

    func binding(for action: Action) -> Binding? { registrations[action]?.binding }

    func contains(_ action: Action) -> Bool { registrations[action] != nil }

    func register(_ binding: Binding, for action: Action) -> Bool {
        if let current = registrations[action], current.binding == binding { return true }
        var reference: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: action.rawValue)
        guard prepare(),
              RegisterEventHotKey(binding.key, binding.modifiers, id, GetApplicationEventTarget(), 0, &reference) == noErr,
              let reference else { return false }
        if let previous = registrations.updateValue(Registration(binding: binding, reference: reference), forKey: action) {
            pressedAt[action] = nil
            UnregisterEventHotKey(previous.reference)
        }
        return true
    }

    func unregister(_ action: Action) {
        if let previous = registrations.removeValue(forKey: action) {
            pressedAt[action] = nil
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
        let events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        let status = events.withUnsafeBufferPointer { events in
            InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                var id = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                               EventParamType(typeEventHotKeyID), nil,
                                               MemoryLayout<EventHotKeyID>.size, nil, &id)
                guard status == noErr, id.signature == CarbonHotKeyRegistry.signature,
                      let action = Action(rawValue: id.id), let context else { return OSStatus(eventNotHandledErr) }
                let registry = Unmanaged<CarbonHotKeyRegistry>.fromOpaque(context).takeUnretainedValue()
                let time = GetEventTime(event)
                let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                DispatchQueue.main.async { [weak registry] in
                    registry?.receive(action, time: time, pressed: pressed)
                }
                return noErr
            }, events.count, events.baseAddress, context, &handler)
        }
        return status == noErr
    }

    private func receive(_ action: Action, time: TimeInterval, pressed: Bool) {
        guard contains(action) else { return }
        if pressed {
            if pressedAt[action] == nil { pressedAt[action] = time }
        } else {
            let started = pressedAt.removeValue(forKey: action)
            delivery.handle(action, started.map { max(0, time - $0) } ?? 0)
        }
    }
}
