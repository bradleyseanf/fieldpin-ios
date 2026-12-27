
// Appended to a temporary copy by run.sh. Only this fixture can see these hooks.
extension FinderLink {
    func settle() async {
        while let task = preparing { await task.value }
    }

    var encoderIdle: Bool { preparing == nil }
    var heartbeatDeferred: Bool { idleWake != nil }
    var committedSerial: Int { canvas.serial }

    func holdHeartbeat() {
        // Move the due time away from the test, independent of host speed.
        lastSubmission = .now + .seconds(60)
    }

    func timeoutEvent() -> @MainActor () -> Void {
        let transfer = inFlight!
        let ticket = token
        return { self.complete(transfer, ticket: ticket, ok: false) }
    }
}
