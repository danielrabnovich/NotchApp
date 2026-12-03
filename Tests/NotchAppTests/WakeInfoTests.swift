import Testing
@testable import NotchApp

/// What the phone is told about waking this Mac: read from pmset, the proxies' names, the link.
struct WakeInfoTests {
    @Test func readsWakeForNetworkPerPowerSource() {
        let output = """
        Battery Power:
         lowpowermode         0
         womp                 0
         standby              1
        AC Power:
         womp                 1
         networkoversleep     0
        """
        let power = WakeInfo.parsePmset(output)
        #expect(power.onPower == true)
        #expect(power.onBattery == false)
        #expect(WakeInfo.parsePmset("").onPower == false)
    }

    @Test func namesProxiesAsTheirOwnersDid() {
        #expect(WakeInfo.proxyName("70-35-60-63.1 Living Room") == "Living Room")
        #expect(WakeInfo.proxyName("70-35-60-63.1 Bedroom") == "Bedroom")
        #expect(WakeInfo.proxyName("Kitchen HomePod") == "Kitchen HomePod")
    }

    @Test func readsTheAddressIfconfigShows() {
        let output = "en0: flags=8863<UP,BROADCAST> mtu 1500\n\toptions=6460<TSO4>\n\tether 9a:f2:93:4a:a1:40\n\tinet 10.0.0.23 netmask 0xffffff00"
        #expect(WakeInfo.parseEther(output) == "9a:f2:93:4a:a1:40")
        #expect(WakeInfo.parseEther("lo0: flags") == nil)
    }

    @Test func knowsAPrivateAddress() {
        #expect(WakeInfo.isPrivate("10.0.0.23"))
        #expect(WakeInfo.isPrivate("192.168.1.4"))
        #expect(WakeInfo.isPrivate("172.20.3.1"))
        #expect(!WakeInfo.isPrivate("172.32.0.1"))
        #expect(!WakeInfo.isPrivate("100.101.102.103")) // Tailscale's range is not the home network
        #expect(!WakeInfo.isPrivate("8.8.8.8"))
    }

    /// On a Mac on a home network, the link it reports is its private address and a real MAC.
    @Test func findsTheHomeLink() throws {
        guard let link = WakeInfo.homeLink() else { return } // a Mac on no network has none
        #expect(WakeInfo.isPrivate(link.address))
        #expect((8...30).contains(link.prefix))
        // The real address, or none: never macOS's stand-in, which would wake nothing.
        #expect(link.hardware.isEmpty || link.hardware.split(separator: ":").count == 6)
        #expect(link.hardware != "02:00:00:00:00:00")
        #expect(["Wi‑Fi", "Ethernet"].contains(link.kind))
    }
}
