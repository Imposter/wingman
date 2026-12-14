import AppKit

/// A listen-only tap on mouse events. It never changes or swallows events: Wingman only watches
/// drags (Shift-dragging a window, dragging in Mission Control). Needs the Accessibility permission.
@MainActor
final class EventTap {
    static let shared = EventTap()
    private var tap: CFMachPort?

    func start() {
        guard tap == nil else { return }
        let types: [CGEventType] = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .flagsChanged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                          eventsOfInterest: mask, callback: { _, type, event, _ in
            // The tap's run-loop source is on the main run loop.
            MainActor.assumeIsolated { EventTap.shared.handle(type, event) }
            return Unmanaged.passUnretained(event)
        }, userInfo: nil) else {
            trace("couldn't create the mouse event tap (Accessibility not granted?)")
            return
        }
        self.tap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        trace("mouse event tap installed")
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .leftMouseDown:
            let inMissionControl = MissionControl.isOpen
            MissionControlOverlay.shared.mouseDown(at: event.location, missionControlOpen: inMissionControl)
            DragSnap.shared.mouseDown(at: event.location, missionControlOpen: inMissionControl)
        case .leftMouseDragged:
            MissionControlOverlay.shared.mouseDragged(to: event.location)
            DragSnap.shared.mouseDragged(to: event.location, flags: event.flags)
        case .leftMouseUp:
            MissionControlOverlay.shared.mouseUp(at: event.location)
            DragSnap.shared.mouseUp(at: event.location)
        case .flagsChanged:
            DragSnap.shared.flagsChanged(event.flags)
        default:
            break
        }
    }
}
