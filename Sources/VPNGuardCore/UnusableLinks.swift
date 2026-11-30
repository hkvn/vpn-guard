import Foundation

/// Cards that are connected but cannot reach the internet (no IPv4 router). Pure logic, tested.
/// The helper reads the services from configd; the app says what is wrong instead of "No network".
public enum UnusableLinks {
    /// Shown only after this long: on a normal join IPv6 often comes a few seconds before IPv4, and
    /// that must not flash "IPv6-only network".
    public static let patience: TimeInterval = 10

    /// One `State:/Network/Service/<id>/IPv4` entry.
    public struct IPv4Service: Equatable, Sendable {
        public var interface: String
        public var addresses: [String]
        public var router: String?
        public init(interface: String, addresses: [String], router: String?) {
            self.interface = interface
            self.addresses = addresses
            self.router = router
        }
    }

    /// One `State:/Network/Service/<id>/IPv6` entry.
    public struct IPv6Service: Equatable, Sendable {
        public var interface: String
        public var router: String?
        public init(interface: String, router: String?) {
            self.interface = interface
            self.router = router
        }
    }

    public struct Found: Equatable, Sendable {
        public var interface: String
        public var kind: UnusableLink.Kind
        public var address: String?
        public init(interface: String, kind: UnusableLink.Kind, address: String?) {
            self.interface = interface
            self.kind = kind
            self.address = address
        }
    }

    /// Cards that are up without an IPv4 router. Cards in `links` (they have one) are left out, and so
    /// are loopback, tunnels and virtual-machine bridges. A card with an IPv6 router counts as IPv6 only,
    /// even with a self-assigned IPv4 address (macOS adds one when DHCP gets no answer).
    public static func find(ipv4: [IPv4Service], ipv6: [IPv6Service], links: [NetworkLink]) -> [Found] {
        let usable = Set(links.map(\.interface))
        func eligible(_ name: String) -> Bool {
            Net.isValidInterfaceName(name) && !Net.isInternal(name) && !usable.contains(name)
        }
        var v6Router: [String: String] = [:]
        for s in ipv6 where eligible(s.interface) {
            if let r = s.router.map(withoutScope), Net.isIPv6(r), v6Router[s.interface] == nil { v6Router[s.interface] = r }
        }
        var found: [String: Found] = [:]
        var hasIPv4 = Set<String>()
        for s in ipv4 where eligible(s.interface) {
            hasIPv4.insert(s.interface)
            if let r = s.router, Net.isIPv4(r) { continue }
            if let r = v6Router[s.interface] {
                found[s.interface] = Found(interface: s.interface, kind: .ipv6Only, address: r)
            } else if let a = s.addresses.first(where: Net.isIPv4) {
                found[s.interface] = Found(interface: s.interface, kind: .noRouter, address: a)
            }
        }
        for (name, r) in v6Router where !hasIPv4.contains(name) {
            found[name] = Found(interface: name, kind: .ipv6Only, address: r)
        }
        return found.values.sorted { $0.interface < $1.interface }
    }

    /// Keeps the first-seen time of cards that stay the same (card and kind); new ones start `now`.
    public static func track(_ found: [Found], previous: [UnusableLink], now: Date,
                             name: (String) -> String?) -> [UnusableLink] {
        found.map { f in
            let since = previous.first { $0.interface == f.interface && $0.kind == f.kind }?.since ?? now
            return UnusableLink(interface: f.interface, displayName: name(f.interface), kind: f.kind,
                                address: f.address, since: since)
        }
    }

    /// The ones seen long enough to show.
    public static func visible(_ list: [UnusableLink], now: Date) -> [UnusableLink] {
        list.filter { now.timeIntervalSince($0.since) >= patience }
    }

    /// Seconds until the next one becomes visible (nil: none waiting).
    public static func nextVisible(_ list: [UnusableLink], now: Date) -> TimeInterval? {
        list.map { patience - now.timeIntervalSince($0.since) }.filter { $0 > 0 }.min()
    }

    /// "fe80::1%en0" -> "fe80::1".
    static func withoutScope(_ s: String) -> String {
        s.split(separator: "%", maxSplits: 1).first.map(String.init) ?? s
    }
}
