import Foundation
import AeroDeckCore
import AeroDeckFake
import Testing

/// K23 / D63: old entries on the bridge's UDP list. Against the fake bridge and real sockets of this Mac.
@Suite(.serialized) struct BridgeRecoveryTests {
    /// A UDP socket of this test, bound to a free port of this Mac.
    final class Sender: @unchecked Sendable {
        let fd: Int32
        let port: UInt16

        init() throws {
            let fd = socket(AF_INET, SOCK_DGRAM, 0)
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            guard bound == 0 else { throw POSIXError(.EADDRINUSE) }
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            _ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) } }
            self.fd = fd
            self.port = UInt16(bigEndian: address.sin_port)
        }

        /// One datagram to the fake bridge: from then on it is on the list, as with DroneBridge.
        func send(to bridgePort: UInt16) {
            var to = sockaddr_in()
            to.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            to.sin_family = sa_family_t(AF_INET)
            to.sin_port = bridgePort.bigEndian
            to.sin_addr.s_addr = inet_addr("127.0.0.1")
            let bytes: [UInt8] = [0xFD, 0, 0, 0, 0, 255, 190, 0, 0, 0, 0, 0]
            _ = withUnsafePointer(to: &to) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, bytes, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        }

        func close() { Darwin.close(fd) }
        var client: String { "127.0.0.1:\(port)" }
    }

    @Test func aPortHeldOnThisDeviceIsSeenAndAFreedOneIsNot() async throws {
        let sender = try Sender()
        #expect(await BridgeRecovery.udpPortInUse(sender.port))
        sender.close()
        #expect(!(await BridgeRecovery.udpPortInUse(sender.port)))
    }

    @Test func entriesAreSortedByWhoIsBehindThem() async {
        let entries = await BridgeRecovery.classify(
            ["192.168.2.3:14561", "192.168.2.3:53231", "192.168.2.3:14560", "192.168.2.7:61000"],
            own: ["192.168.2.3:14561"], deviceAddresses: ["192.168.2.3", "127.0.0.1"], portInUse: { $0 == 14560 })
        #expect(entries.map(\.verdict) == [.thisApp, .goneFromThisDevice, .aliveOnThisDevice, .otherDevice])
        #expect(entries[2].description.contains("fly_keys.py") && entries[2].description.contains("running"))
        #expect(BridgeRecovery.deviceAddresses().contains("127.0.0.1"))
    }

    @Test func clearingAndWatchingKeepsOnlyRunningPrograms() async throws {
        let fake = FakeAircraft(options: FakeAircraft.Options())
        let ports = try await fake.start()
        defer { fake.stop() }
        let log = OutboundLog(directory: nil)
        let gone = try Sender(), alive = try Sender()
        gone.send(to: ports.udp); alive.send(to: ports.udp)
        try await Task.sleep(for: .milliseconds(300))
        #expect(Set(fake.udpClientList) == [gone.client, alive.client])
        gone.close()
        // The running one sends its heartbeat every second, like QGroundControl, fly_keys.py and this app.
        let beat = Task { while !Task.isCancelled { alive.send(to: ports.udp); try? await Task.sleep(for: .seconds(1)) } }
        defer { beat.cancel(); alive.close() }
        let result = await BridgeRecovery.clearAndWatch(host: "127.0.0.1", port: ports.http, own: [], watch: 2.5, mayClear: { nil }, log: log)
        #expect(result == .success([alive.client]))
        #expect(fake.udpClientList == [alive.client])
    }

    @Test func nothingIsClearedWhileTheAircraftMayFly() async throws {
        let fake = FakeAircraft(options: FakeAircraft.Options())
        let ports = try await fake.start()
        defer { fake.stop() }
        let sender = try Sender()
        defer { sender.close() }
        sender.send(to: ports.udp)
        try await Task.sleep(for: .milliseconds(300))
        let result = await BridgeRecovery.clearAndWatch(host: "127.0.0.1", port: ports.http, own: [], watch: 1,
                                                        mayClear: { "the controller reports ARMED" }, log: OutboundLog(directory: nil))
        #expect(result == .failure(.mayFly("the controller reports ARMED")))
        #expect(fake.udpClientList == [sender.client])
    }
}
