import Foundation

// One serial task owns acquisition, acknowledgement, renewals, save and
// release. Cancelling the editor wakes its delay, not an in-flight POST.
@MainActor struct PauseLease {
    let session: any FingerSession
    let owner: FingersModel
    let slot: FingerSlot

    func edit() async throws -> FingerResult {
        let start = owner.now()
        try await session.send(.pause(true))
        while true {
            let snapshot = try await owner.read(session)
            guard snapshot.fingers?.slots.contains(slot) == true else { throw FingerResult.changed }
            guard owner.now() < start.advanced(by: .seconds(4)) else { throw FingerResult.pauseFailed }
            if snapshot.paused { break }
            try await owner.sleep(.milliseconds(200))
        }
        owner.startEditing(slot)
        var refreshed = start
        while owner.phase != .saving {
            try await owner.sleep(.seconds(1))
            let snapshot = try await owner.read(session)
            guard snapshot.paused, owner.now() < refreshed.advanced(by: .seconds(60)) else {
                throw FingerResult.pauseLost
            }
            guard snapshot.fingers?.slots.contains(slot) == true else { throw FingerResult.changed }
            // Leave headroom for the bounded status and pause requests.
            if owner.phase != .saving && owner.now() >= refreshed.advanced(by: .seconds(25)) {
                refreshed = owner.now()
                try await session.send(.pause(true))
                try owner.checkActive()
            }
        }
        let name = owner.proposedName
        let before = try await owner.read(session)
        guard before.paused, owner.now() < refreshed.advanced(by: .seconds(60)) else {
            throw FingerResult.pauseLost
        }
        guard before.fingers?.slots.contains(slot) == true else { throw FingerResult.changed }
        do { try await session.send(.label(slot.id, name)) }
        catch { throw FingerResult.uncertain }
        let after = try await owner.read(session)
        guard after.fingers?.slots.contains(FingerSlot(id: slot.id, label: name)) == true else {
            throw FingerResult.uncertain
        }
        return .renamed
    }

    // Also called if the acquisition response was lost. Never send to a new
    // origin or a known replacement board. Releasing must not require focus.
    func release() async -> Bool {
        guard !owner.changedBoard else { return false }
        do {
            try await session.send(.pause(false))
            let limit = owner.now().advanced(by: .seconds(1))
            repeat {
                let reading = try await session.status()
                guard reading.connected, !reading.portProblem,
                      reading.boardSerial == owner.store.snapshot?.boardSerial,
                      reading.originPort == owner.store.snapshot?.originPort else { return false }
                owner.store.accept(reading)
                if !reading.paused { return true }
                try await owner.wait(.milliseconds(200))
            } while owner.now() < limit
        } catch { return false }
        return false
    }
}
