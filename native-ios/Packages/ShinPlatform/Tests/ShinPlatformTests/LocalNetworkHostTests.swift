import XCTest
@testable import ShinPlatform

final class LocalNetworkHostTests: XCTestCase {
    func testIPv4RFC1918IsLocal() {
        for host in ["10.0.0.1", "10.255.255.254", "172.16.0.1", "172.31.255.255", "192.168.0.1", "192.168.1.20"] {
            XCTAssertTrue(isLocalNetworkHost(host), host)
        }
    }

    func testIPv4LinkLocalIsLocal() {
        for host in ["169.254.0.1", "169.254.169.254", "169.254.255.255"] {
            XCTAssertTrue(isLocalNetworkHost(host), host)
        }
    }

    func testIPv6UniqueLocalIsLocal() {
        for host in ["fc00::1", "fd00::1", "fd12:3456::1", "FC00::dead:beef"] {
            XCTAssertTrue(isLocalNetworkHost(host), host)
        }
    }

    func testIPv6LinkLocalIsLocal() {
        for host in ["fe80::1", "fe80::1%en0", "febf::ffff", "[fe80::1]"] {
            XCTAssertTrue(isLocalNetworkHost(host), host)
        }
    }

    func testDotLocalNamesAreLocal() {
        for host in ["nas.local", "My-Mac.local.", "printer.local"] {
            XCTAssertTrue(isLocalNetworkHost(host), host)
        }
    }

    func testBareSingleLabelNamesAreLocal() {
        for host in ["nas", "mac-mini", "SERVER1"] {
            XCTAssertTrue(isLocalNetworkHost(host), host)
        }
    }

    func testPublicAndLoopbackHostsAreNotLocal() {
        for host in [
            "8.8.8.8", "203.0.113.10", "172.32.0.1", "172.15.0.1", "192.167.1.1", "11.0.0.1",
            "2606:4700:4700::1111", "2001:db8::1",
            "127.0.0.1", "127.5.0.9", "::1", "localhost", "foo.localhost",
            "example.com", "host.example.com", "nas.lan", "server.home.arpa",
            "", "   ", "999.168.1.1", "192.168.1", "fe80:::1",
        ] {
            XCTAssertFalse(isLocalNetworkHost(host), host)
        }
    }

    func testHostListEdgesInsideRanges() {
        XCTAssertTrue(isLocalNetworkHost("172.20.30.40"))
        XCTAssertTrue(isLocalNetworkHost("fdff::1"))
        XCTAssertFalse(isLocalNetworkHost("fe7f::1"))
        XCTAssertFalse(isLocalNetworkHost("ff02::1"))
        XCTAssertTrue(isLocalNetworkHost("::ffff:192.168.1.1"))
        XCTAssertFalse(isLocalNetworkHost("::ffff:8.8.8.8"))
        XCTAssertTrue(isLocalNetworkHost(" 192.168.1.5 "))
    }
}
