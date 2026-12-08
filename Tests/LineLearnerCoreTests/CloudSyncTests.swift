import Foundation
import Testing
@testable import LineLearnerCore

@Suite struct CloudSyncPlanTests {
    let a = UUID(), b = UUID()
    let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)
    func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

    @Test func onlyHereGoesUpOnlyThereComesDown() {
        let steps = CloudSyncPlan.steps(here: [a: t0], cloud: [b: t0], deleted: [:])
        #expect(steps.upload == [a])
        #expect(steps.download == [b])
        #expect(steps.deleteHere.isEmpty && steps.deleteInCloud.isEmpty)
    }

    @Test func laterCopyWins() {
        #expect(CloudSyncPlan.steps(here: [a: at(10)], cloud: [a: at(5)], deleted: [:]).upload == [a])
        #expect(CloudSyncPlan.steps(here: [a: at(5)], cloud: [a: at(10)], deleted: [:]).download == [a])
    }

    @Test func theSameSecondIsTheSameCopy() {
        // Files keep whole seconds; memory keeps fractions.
        let steps = CloudSyncPlan.steps(here: [a: at(10.7)], cloud: [a: at(10)], deleted: [:])
        #expect(steps.isEmpty)
    }

    @Test func aDeletionRemovesOlderCopies() {
        let steps = CloudSyncPlan.steps(here: [a: at(5)], cloud: [a: at(5)], deleted: [a: at(10)])
        #expect(steps.deleteHere == [a])
        #expect(steps.deleteInCloud == [a])
        #expect(steps.upload.isEmpty && steps.download.isEmpty)
    }

    @Test func aCopySavedAfterTheDeletionStays() {
        // Edited here after another device deleted it: it goes back up.
        let edited = CloudSyncPlan.steps(here: [a: at(20)], cloud: [:], deleted: [a: at(10)])
        #expect(edited.upload == [a])
        #expect(edited.forgetDeletion == [a])
        #expect(edited.deleteHere.isEmpty)
        // Edited elsewhere after the deletion: the stale copy here is replaced, not deleted.
        let elsewhere = CloudSyncPlan.steps(here: [a: at(5)], cloud: [a: at(20)], deleted: [a: at(10)])
        #expect(elsewhere.download == [a])
        #expect(elsewhere.deleteHere.isEmpty)
    }
}

@MainActor @Suite struct ScriptSyncTests {
    /// One "device": its own library and settings, sharing the cloud folder with the others.
    @MainActor final class Device {
        var scripts: [Script] = []
        let defaults: UserDefaults
        var sync: ScriptSync!

        init(cloud: URL) {
            defaults = UserDefaults(suiteName: "CloudSyncTests-\(UUID().uuidString)")!
            sync = ScriptSync(library: .init(
                scripts: { [unowned self] in scripts },
                take: { [unowned self] incoming in
                    for script in incoming {
                        scripts.removeAll { $0.id == script.id }
                        scripts.append(script)
                    }
                },
                delete: { [unowned self] id in delete(id) },
                encode: { try Self.encoder.encode($0) },
                decode: { try Self.decoder.decode(Script.self, from: $0) }
            ), defaults: defaults, testFolder: CloudScriptFolder(root: cloud))
        }

        func add(_ title: String, at date: Date = .now) -> UUID {
            var script = Script(title: title)
            script.savedAt = date
            scripts.append(script)
            sync.scriptSaved()
            return script.id
        }

        func edit(_ id: UUID, title: String, at date: Date) {
            guard let i = scripts.firstIndex(where: { $0.id == id }) else { return }
            scripts[i].title = title
            scripts[i].savedAt = date
            sync.scriptSaved()
        }

        func delete(_ id: UUID) {
            scripts.removeAll { $0.id == id }
            sync.scriptDeleted(id)
        }

        func syncNow() async {
            sync.syncNow()
            await sync.finished()
        }

        nonisolated static var encoder: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }
        nonisolated static var decoder: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
    }

    let cloud = FileManager.default.temporaryDirectory.appendingPathComponent("CloudSyncTests-\(UUID().uuidString)")

    func pair() -> (Device, Device) {
        let (phone, mac) = (Device(cloud: cloud), Device(cloud: cloud))
        phone.sync.isOn = true
        mac.sync.isOn = true
        return (phone, mac)
    }

    @Test func aScriptAddedOnOneDeviceArrivesOnTheOther() async {
        let (phone, mac) = pair()
        await phone.syncNow(); await mac.syncNow()
        let id = phone.add("Hamlet")
        await phone.syncNow()
        await mac.syncNow()
        #expect(mac.scripts.map(\.id) == [id])
        #expect(mac.scripts.first?.title == "Hamlet")
        #expect(mac.sync.status != .off)
    }

    @Test func theLaterEditWins() async {
        let (phone, mac) = pair()
        let id = phone.add("Draft", at: Date(timeIntervalSinceNow: -100))
        await phone.syncNow(); await mac.syncNow()
        phone.edit(id, title: "Phone's", at: Date(timeIntervalSinceNow: -50))
        mac.edit(id, title: "Mac's", at: Date(timeIntervalSinceNow: -10))
        await phone.syncNow(); await mac.syncNow(); await phone.syncNow()
        #expect(phone.scripts.first?.title == "Mac's")
        #expect(mac.scripts.first?.title == "Mac's")
    }

    @Test func aDeletionReachesTheOtherDevice() async {
        let (phone, mac) = pair()
        let id = phone.add("Gone", at: Date(timeIntervalSinceNow: -100))
        await phone.syncNow(); await mac.syncNow()
        #expect(mac.scripts.count == 1)
        mac.delete(id)
        await mac.syncNow()
        await phone.syncNow()
        #expect(phone.scripts.isEmpty)
        #expect(mac.scripts.isEmpty)
        // And it doesn't come back on the next round.
        await mac.syncNow(); await phone.syncNow()
        #expect(mac.scripts.isEmpty && phone.scripts.isEmpty)
    }

    @Test func aDeletionWaitsForTheNextSyncEvenAcrossLaunches() async {
        let (phone, mac) = pair()
        let id = phone.add("Kept for now", at: Date(timeIntervalSinceNow: -100))
        await phone.syncNow(); await mac.syncNow()
        // Deleted, and "quit" before any sync: a new ScriptSync on the same settings still tells iCloud.
        mac.scripts.removeAll()
        mac.sync.scriptDeleted(id)
        let relaunched = ScriptSync(library: .init(scripts: { [] }, take: { _ in }, delete: { _ in },
                                                   encode: { try Device.encoder.encode($0) }, decode: { try Device.decoder.decode(Script.self, from: $0) }),
                                    defaults: mac.defaults, testFolder: CloudScriptFolder(root: cloud))
        await relaunched.finished()
        await phone.syncNow()
        #expect(phone.scripts.isEmpty)
    }

    @Test func turnedOffNothingMoves() async {
        let (phone, mac) = pair()
        mac.sync.isOn = false
        _ = phone.add("Private")
        await phone.syncNow()
        await mac.syncNow()
        #expect(mac.scripts.isEmpty)
        #expect(mac.sync.status == .off)
        mac.sync.isOn = true
        await mac.sync.finished()
        #expect(mac.scripts.count == 1)
    }

    @Test func savedAtSurvivesEncodingAndOldFilesHaveNone() throws {
        var script = Script(title: "Stamped")
        script.savedAt = Date(timeIntervalSinceReferenceDate: 5_000)
        let decoded = try Device.decoder.decode(Script.self, from: Device.encoder.encode(script))
        #expect(decoded.savedAt == script.savedAt)
        let old = try Device.decoder.decode(Script.self, from: Data(#"{"title":"Old","updatedAt":"2026-01-01T00:00:00Z"}"#.utf8))
        #expect(old.savedAt == nil)
    }
}
