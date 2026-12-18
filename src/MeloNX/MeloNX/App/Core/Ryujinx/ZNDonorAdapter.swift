import Foundation
import CoreFoundation
import Darwin

@objc private protocol ZNNxDonorGuestBridge {
    @objc(openDonorSessionForGuestBundleID:protocolVersion:requestedFeatures:reply:)
    func openDonorSession(
        forGuestBundleID guestBundleID: String,
        protocolVersion: UInt,
        requestedFeatures: [String],
        reply: @escaping (Bool, String?, UInt, UInt64, [String]?, String?) -> Void
    )

    @objc(requestDonorRegionForSession:minimumBytes:preferredBytes:alignment:purpose:reply:)
    func requestDonorRegion(
        forSession sessionToken: String,
        minimumBytes: UInt64,
        preferredBytes: UInt64,
        alignment: UInt64,
        purpose: String,
        reply: @escaping (Bool, String?, String?, UInt64, String?) -> Void
    )

    @objc(confirmDonorRegionMappedForSession:regionID:guestMappedBytes:reply:)
    func confirmDonorRegionMapped(
        forSession sessionToken: String,
        regionID: String,
        guestMappedBytes: UInt64,
        reply: @escaping (Bool, String?) -> Void
    )

    @objc(releaseDonorRegionForSession:regionID:guestUnmapConfirmed:reply:)
    func releaseDonorRegion(
        forSession sessionToken: String,
        regionID: String,
        guestUnmapConfirmed: Bool,
        reply: @escaping (Bool, String?) -> Void
    )

    @objc(closeDonorSession:reply:)
    func closeDonorSession(
        _ sessionToken: String,
        reply: @escaping (Bool, String?) -> Void
    )
}

private final class ZNDonorAdapterState {
    static let shared = ZNDonorAdapterState()

    let lock = NSLock()
    var connection: NSXPCConnection?
    var sessionToken: String?
    var regionID: String?
    var regionSize: UInt64 = 0
}

private struct ZNDonorBootstrap {
    let endpoint: NSXPCListenerEndpoint
    let groupID: String
    let guestBundleID: String
}

private func znCopyDonorBootstrap() -> ZNDonorBootstrap? {
    typealias BootstrapFunction = @convention(c) () -> Unmanaged<CFDictionary>?

    let defaultHandle = UnsafeMutableRawPointer(bitPattern: UInt.max - 1)
    guard let symbol = dlsym(defaultHandle, "ZNLiveProcessCopyDonorBootstrap") else {
        return nil
    }

    let function = unsafeBitCast(symbol, to: BootstrapFunction.self)
    guard let unmanaged = function() else {
        return nil
    }

    let dictionary = unmanaged.takeRetainedValue() as NSDictionary
    guard
        (dictionary["enabled"] as? NSNumber)?.boolValue == true,
        let endpoint = dictionary["endpoint"] as? NSXPCListenerEndpoint,
        let groupID = dictionary["group"] as? String,
        !groupID.isEmpty,
        let guestBundleID = dictionary["guest"] as? String,
        !guestBundleID.isEmpty
    else {
        return nil
    }

    return ZNDonorBootstrap(endpoint: endpoint, groupID: groupID, guestBundleID: guestBundleID)
}

private func znWait(_ semaphore: DispatchSemaphore, seconds: Double) -> Bool {
    semaphore.wait(timeout: .now() + seconds) == .success
}

private func znCloseSession(
    connection: NSXPCConnection,
    sessionToken: String,
    regionID: String?
) {
    if let regionID {
        let released = DispatchSemaphore(value: 0)
        if let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in
            released.signal()
        }) as? ZNNxDonorGuestBridge {
            proxy.releaseDonorRegion(
                forSession: sessionToken,
                regionID: regionID,
                guestUnmapConfirmed: true
            ) { _, _ in
                released.signal()
            }
            _ = znWait(released, seconds: 5)
        }
    }

    let closed = DispatchSemaphore(value: 0)
    if let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in
        closed.signal()
    }) as? ZNNxDonorGuestBridge {
        proxy.closeDonorSession(sessionToken) { _, _ in
            closed.signal()
        }
        _ = znWait(closed, seconds: 5)
    }

    connection.invalidate()
}

/// Returns 1 only while the provider XPC session and region are held by this process.
@_cdecl("ZNDonorIsConnected")
public func ZNDonorIsConnected() -> Int32 {
    let state = ZNDonorAdapterState.shared
    state.lock.lock()
    defer { state.lock.unlock() }
    return state.connection != nil && state.sessionToken != nil && state.regionID != nil ? 1 : 0
}

@_cdecl("ZNDonorAcquireRegion")
public func ZNDonorAcquireRegion(
    _ outputFD: UnsafeMutablePointer<Int32>?,
    _ outputSize: UnsafeMutablePointer<UInt64>?
) -> Int32 {
    guard let outputFD, let outputSize else {
        return 0
    }

    outputFD.pointee = -1
    outputSize.pointee = 0

    let state = ZNDonorAdapterState.shared
    state.lock.lock()
    defer { state.lock.unlock() }

    guard state.connection == nil, let bootstrap = znCopyDonorBootstrap() else {
        return 0
    }

    let connection = NSXPCConnection(listenerEndpoint: bootstrap.endpoint)
    connection.remoteObjectInterface = NSXPCInterface(with: ZNNxDonorGuestBridge.self)
    connection.resume()

    let opened = DispatchSemaphore(value: 0)
    var sessionAccepted = false
    var sessionToken: String?
    var sessionError: String?
    var enabledFeatures: [String] = []
    var availableCapacity: UInt64 = 0

    guard let proxy = connection.remoteObjectProxyWithErrorHandler({ error in
        sessionError = error.localizedDescription
        opened.signal()
    }) as? ZNNxDonorGuestBridge else {
        connection.invalidate()
        return 0
    }

    proxy.openDonorSession(
        forGuestBundleID: bootstrap.guestBundleID,
        protocolVersion: 1,
        requestedFeatures: [
            "shared-region-v1",
            "explicit-map-ack",
            "explicit-release-ack"
        ]
    ) { accepted, token, version, capacity, features, errorMessage in
        sessionAccepted = accepted && version == 1 && token?.isEmpty == false
        sessionToken = token
        availableCapacity = capacity
        enabledFeatures = features ?? []
        sessionError = errorMessage
        opened.signal()
    }

    guard
        znWait(opened, seconds: 12),
        sessionAccepted,
        let token = sessionToken,
        availableCapacity >= 64 * 1024 * 1024,
        enabledFeatures.contains("shared-region-v1"),
        enabledFeatures.contains("explicit-map-ack"),
        enabledFeatures.contains("explicit-release-ack")
    else {
        NSLog("[ZN Donor][MeloNX] Session unavailable: %@", sessionError ?? "timeout, capacity, or protocol mismatch")
        connection.invalidate()
        return 0
    }

    let minimumBytes: UInt64 = 64 * 1024 * 1024
    let alignment = UInt64(getpagesize())
    let requested = DispatchSemaphore(value: 0)
    var regionAccepted = false
    var regionID: String?
    var relativePath: String?
    var regionSize: UInt64 = 0
    var regionError: String?

    guard let regionProxy = connection.remoteObjectProxyWithErrorHandler({ error in
        regionError = error.localizedDescription
        requested.signal()
    }) as? ZNNxDonorGuestBridge else {
        znCloseSession(connection: connection, sessionToken: token, regionID: nil)
        return 0
    }

    regionProxy.requestDonorRegion(
        forSession: token,
        minimumBytes: minimumBytes,
        preferredBytes: UInt64.max,
        alignment: alignment,
        purpose: "melonx-hosttracked-guest-heap-auto"
    ) { accepted, identifier, path, bytes, errorMessage in
        regionAccepted = accepted
        regionID = identifier
        relativePath = path
        regionSize = bytes
        regionError = errorMessage
        requested.signal()
    }

    guard
        znWait(requested, seconds: 15),
        regionAccepted,
        let identifier = regionID,
        !identifier.isEmpty,
        let relativePath,
        !relativePath.isEmpty,
        regionSize >= minimumBytes,
        regionSize % alignment == 0
    else {
        NSLog("[ZN Donor][MeloNX] Region request failed: %@", regionError ?? "timeout or invalid region response")
        znCloseSession(connection: connection, sessionToken: token, regionID: nil)
        return 0
    }

    guard
        !relativePath.hasPrefix("/"),
        !relativePath.split(separator: "/").contains(".."),
        relativePath.hasPrefix("Library/StrataDonor/Regions/")
    else {
        znCloseSession(connection: connection, sessionToken: token, regionID: identifier)
        return 0
    }

    guard let root = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: bootstrap.groupID
    ) else {
        znCloseSession(connection: connection, sessionToken: token, regionID: identifier)
        return 0
    }

    let baseDirectory = root
        .appendingPathComponent("Library/StrataDonor/Regions", isDirectory: true)
        .standardizedFileURL
    let fileURL = root.appendingPathComponent(relativePath).standardizedFileURL
    let trustedPrefix = baseDirectory.path + "/"

    guard fileURL.path.hasPrefix(trustedPrefix) else {
        znCloseSession(connection: connection, sessionToken: token, regionID: identifier)
        return 0
    }

    let fd = open(fileURL.path, O_RDWR | O_NOFOLLOW)
    guard fd >= 0 else {
        znCloseSession(connection: connection, sessionToken: token, regionID: identifier)
        return 0
    }

    var fileInfo = stat()
    let validFile = fstat(fd, &fileInfo) == 0 &&
        (fileInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) &&
        fileInfo.st_size >= 0 &&
        UInt64(fileInfo.st_size) == regionSize

    guard validFile else {
        close(fd)
        znCloseSession(connection: connection, sessionToken: token, regionID: identifier)
        return 0
    }

    state.connection = connection
    state.sessionToken = token
    state.regionID = identifier
    state.regionSize = regionSize

    outputFD.pointee = fd
    outputSize.pointee = regionSize

    NSLog("[ZN Donor][MeloNX] File-backed region opened: %llu bytes", regionSize)
    return 1
}

@_cdecl("ZNDonorConfirmRegionMapped")
public func ZNDonorConfirmRegionMapped(_ mappedBytes: UInt64) -> Int32 {
    let state = ZNDonorAdapterState.shared
    state.lock.lock()
    defer { state.lock.unlock() }

    guard
        let connection = state.connection,
        let token = state.sessionToken,
        let regionID = state.regionID,
        mappedBytes > 0,
        mappedBytes == state.regionSize
    else {
        return 0
    }

    let confirmed = DispatchSemaphore(value: 0)
    var accepted = false

    guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in
        confirmed.signal()
    }) as? ZNNxDonorGuestBridge else {
        return 0
    }

    proxy.confirmDonorRegionMapped(
        forSession: token,
        regionID: regionID,
        guestMappedBytes: mappedBytes
    ) { ok, _ in
        accepted = ok
        confirmed.signal()
    }

    guard znWait(confirmed, seconds: 12), accepted else {
        return 0
    }

    return 1
}

@_cdecl("ZNDonorReleaseRegion")
public func ZNDonorReleaseRegion() -> Int32 {
    let state = ZNDonorAdapterState.shared
    state.lock.lock()
    defer { state.lock.unlock() }

    guard
        let connection = state.connection,
        let token = state.sessionToken,
        let regionID = state.regionID
    else {
        return 1
    }

    let released = DispatchSemaphore(value: 0)
    var accepted = false

    if let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in
        released.signal()
    }) as? ZNNxDonorGuestBridge {
        proxy.releaseDonorRegion(
            forSession: token,
            regionID: regionID,
            guestUnmapConfirmed: true
        ) { ok, _ in
            accepted = ok
            released.signal()
        }
        _ = znWait(released, seconds: 10)
    }

    let closed = DispatchSemaphore(value: 0)
    if let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in
        closed.signal()
    }) as? ZNNxDonorGuestBridge {
        proxy.closeDonorSession(token) { _, _ in
            closed.signal()
        }
        _ = znWait(closed, seconds: 5)
    }

    connection.invalidate()
    state.connection = nil
    state.sessionToken = nil
    state.regionID = nil
    state.regionSize = 0

    return accepted ? 1 : 0
}
