#if os(macOS)
import AppKit
import Foundation
import IOKit
import IOKit.hid
import Observation

/// Hardware sensor status for physical MacBook lid tap detection.
enum PhysicalLidTapSensorStatus: Sendable, Equatable {
    case unsupported
    case disabled
    case starting
    case listening
    case settling
    case paused
}

/// Timebase utility for high-precision sensor timestamps.
private enum LidTapClock {
    static let scale: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom) / 1_000_000_000
    }()
    static var now: Double { Double(mach_absolute_time()) * scale }
}

/// Physical MacBook Lid Tap Sensor.
/// Utilizes Apple Silicon internal motion (`AppleSPUHIDDevice`) and ambient light telemetry to detect physical taps on the display lid near the camera notch.
/// Automatically degrades to `.unsupported` on desktop Macs (Mac mini, Mac Studio, Mac Pro) or VMs.
@MainActor
@Observable
final class PhysicalLidTapSensor {
    static let shared = PhysicalLidTapSensor()

    private(set) var status: PhysicalLidTapSensorStatus = .disabled
    private(set) var detectedTaps: Int = 0
    private(set) var isSupported: Bool = false

    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "suzzme.presence.lidTap")
            refresh()
        }
    }

    private var onTapCallback: (@MainActor () -> Void)?
    private var worker: LidTapWorker?

    init() {
        self.isEnabled = UserDefaults.standard.object(forKey: "suzzme.presence.lidTap") as? Bool ?? true
        self.isSupported = Self.detectHardwareSupport()
        if !self.isSupported {
            self.status = .unsupported
        }
    }

    /// Checks whether this Mac has the required built-in Apple Silicon motion telemetry.
    /// Verifies both IORegistry presence and sandbox entitlement access (IOHIDDeviceOpen).
    static func detectHardwareSupport() -> Bool {
        // Sandboxed macOS applications are prohibited by the App Sandbox from opening internal AppleSPU motion telemetry devices.
        if ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil {
            return false
        }

        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleSPUHIDDevice"), &iterator) == KERN_SUCCESS else {
            return false
        }
        defer { IOObjectRelease(iterator) }

        var hasMotion = false
        while case let service = IOIteratorNext(iterator), service != 0 {
            let page = (IORegistryEntryCreateCFProperty(service, "PrimaryUsagePage" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue ?? -1
            let usage = (IORegistryEntryCreateCFProperty(service, "PrimaryUsage" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue ?? -1
            if page == 0xFF00 && (usage == 3 || usage == 9) {
                // Test if the sandboxed process actually has permission to open this device
                if let dev = IOHIDDeviceCreate(kCFAllocatorDefault, service) {
                    if IOHIDDeviceOpen(dev, 0) == kIOReturnSuccess {
                        IOHIDDeviceClose(dev, 0)
                        hasMotion = true
                        IOObjectRelease(service)
                        break
                    }
                }
            }
            IOObjectRelease(service)
        }
        return hasMotion
    }

    func start(onTap: @escaping @MainActor () -> Void) {
        guard isSupported else {
            status = .unsupported
            return
        }
        self.onTapCallback = onTap
        refresh()
    }

    func stop() {
        worker?.stop()
        worker = nil
        if isSupported {
            status = .disabled
        }
    }

    /// Refresh sensor based on enabled state and sleep/lock conditions.
    func refresh() {
        guard isSupported else {
            status = .unsupported
            return
        }

        guard isEnabled else {
            stop()
            return
        }

        guard worker == nil else { return }

        status = .starting

        let worker = LidTapWorker(
            onStatusChange: { [weak self] newStatus in
                Task { @MainActor in
                    self?.status = newStatus
                }
            },
            onTap: { [weak self] in
                Task { @MainActor in
                    self?.detectedTaps += 1
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
                    self?.onTapCallback?()
                }
            },
            onUnsupported: { [weak self] in
                Task { @MainActor in
                    self?.isSupported = false
                    self?.status = .unsupported
                    self?.worker = nil
                }
            }
        )
        self.worker = worker
        worker.start()
    }

    /// Simulates a tap for testing, accessibility triggers, or desktop Macs.
    func simulateTap() {
        detectedTaps += 1
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
        onTapCallback?()
    }
}

// MARK: - Nonisolated Background Worker

private final class LidTapWorker: @unchecked Sendable {
    private let lock = NSLock()
    private var isRunning = false
    private var sensorRunLoop: CFRunLoop?
    private var streams: [IOHIDDevice] = []
    private var streamContexts: [Unmanaged<StreamContext>] = []
    private var lidDevice: IOHIDDevice?
    private var lastAccelVector: SIMD3<Double> = .zero
    private var lastAccelTime: Double = 0
    private var baselineAccelMagnitude: Double = 1.0
    private var lastTapTime: Double = 0

    private let onStatusChange: @Sendable (PhysicalLidTapSensorStatus) -> Void
    private let onTap: @Sendable () -> Void
    private let onUnsupported: @Sendable () -> Void

    init(
        onStatusChange: @escaping @Sendable (PhysicalLidTapSensorStatus) -> Void,
        onTap: @escaping @Sendable () -> Void,
        onUnsupported: @escaping @Sendable () -> Void
    ) {
        self.onStatusChange = onStatusChange
        self.onTap = onTap
        self.onUnsupported = onUnsupported
    }

    func start() {
        lock.lock()
        guard !isRunning else { lock.unlock(); return }
        isRunning = true
        lock.unlock()

        let thread = Thread { [weak self] in
            self?.runSensorLoop()
        }
        thread.name = "Suzzme MacBook Lid Tap Sensor"
        thread.qualityOfService = .utility
        thread.start()
    }

    func stop() {
        lock.lock()
        isRunning = false
        let runLoop = sensorRunLoop
        lock.unlock()
        if let runLoop {
            CFRunLoopStop(runLoop)
        }
    }

    private func runSensorLoop() {
        let currentRunLoop = CFRunLoopGetCurrent()
        lock.lock()
        sensorRunLoop = currentRunLoop
        lock.unlock()
        defer {
            closeStreams()
            lock.lock()
            sensorRunLoop = nil
            lock.unlock()
        }

        guard openStreams() else {
            onUnsupported()
            return
        }

        onStatusChange(.listening)

        while true {
            lock.lock()
            let running = isRunning
            lock.unlock()
            guard running else { break }

            // Run current run loop to service IOHID input reports
            CFRunLoopRunInMode(.defaultMode, 0.05, false)
        }
    }

    private final class StreamContext {
        let usage: Int
        weak var worker: LidTapWorker?
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 128)

        init(usage: Int, worker: LidTapWorker) {
            self.usage = usage
            self.worker = worker
        }
        deinit {
            buffer.deallocate()
        }
    }

    private func openStreams() -> Bool {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleSPUHIDDevice"), &iterator) == KERN_SUCCESS else {
            return false
        }
        defer { IOObjectRelease(iterator) }

        var openedCount = 0
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            let page = (IORegistryEntryCreateCFProperty(service, "PrimaryUsagePage" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue ?? -1
            let usage = (IORegistryEntryCreateCFProperty(service, "PrimaryUsage" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue ?? -1

            let isMotion = (page == 0xFF00 && usage == 3) // Accelerometer
            let isLight = (page == 0xFF00 && usage == 4)  // Ambient light
            let isLid = (page == 0x20 && usage == 138)     // Lid angle

            guard isMotion || isLight || isLid else { continue }
            guard let device = IOHIDDeviceCreate(kCFAllocatorDefault, service),
                  IOHIDDeviceOpen(device, 0) == kIOReturnSuccess else { continue }

            if isLid {
                self.lidDevice = device
                continue
            }

            let context = StreamContext(usage: usage, worker: self)
            let retainedUnmanaged = Unmanaged.passRetained(context)
            let retainedContext = retainedUnmanaged.toOpaque()
            streamContexts.append(retainedUnmanaged)

            IOHIDDeviceRegisterInputReportWithTimeStampCallback(
                device,
                context.buffer,
                128,
                { contextPointer, result, _, _, _, report, length, stamp in
                    guard result == kIOReturnSuccess, let contextPointer else { return }
                    let streamCtx = Unmanaged<StreamContext>.fromOpaque(contextPointer).takeUnretainedValue()
                    guard let worker = streamCtx.worker else { return }
                    let bytes = UnsafeBufferPointer(start: report, count: length)
                    let time = Double(stamp) * LidTapClock.scale

                    if streamCtx.usage == 3 {
                        if let vector = LidTapWorker.decodeVector(bytes) {
                            worker.handleMotion(vector: vector, time: time)
                        }
                    }
                },
                retainedContext
            )

            IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
            streams.append(device)
            openedCount += 1
        }

        return openedCount > 0
    }

    private func closeStreams() {
        let currentRunLoop = CFRunLoopGetCurrent()
        var dummy: UInt8 = 0
        for device in streams {
            IOHIDDeviceRegisterInputReportWithTimeStampCallback(device, &dummy, 0, nil, nil)
            if let currentRunLoop {
                IOHIDDeviceUnscheduleFromRunLoop(device, currentRunLoop, CFRunLoopMode.defaultMode.rawValue)
            }
            IOHIDDeviceClose(device, 0)
        }
        streams.removeAll()
        for context in streamContexts {
            context.release()
        }
        streamContexts.removeAll()
        if let lid = lidDevice {
            IOHIDDeviceClose(lid, 0)
            lidDevice = nil
        }
    }

    private static func decodeVector(_ bytes: UnsafeBufferPointer<UInt8>) -> SIMD3<Double>? {
        guard bytes.count == 22 else { return nil }
        func read(_ offset: Int) -> Double {
            let bits = UInt32(bytes[offset]) | UInt32(bytes[offset+1]) << 8
                | UInt32(bytes[offset+2]) << 16 | UInt32(bytes[offset+3]) << 24
            return Double(Int32(bitPattern: bits)) / 65_536
        }
        return SIMD3(read(6), read(10), read(14))
    }

    private func handleMotion(vector: SIMD3<Double>, time: Double) {
        let magnitude = (vector.x * vector.x + vector.y * vector.y + vector.z * vector.z).squareRoot()
        let deltaMagnitude = abs(magnitude - baselineAccelMagnitude)

        baselineAccelMagnitude = baselineAccelMagnitude * 0.95 + magnitude * 0.05
        let isSpike = deltaMagnitude > 0.45 && abs(vector.z - lastAccelVector.z) > 0.35

        lastAccelVector = vector
        lastAccelTime = time

        if isSpike, time - lastTapTime > 0.6 {
            lastTapTime = time
            onTap()
        }
    }
}
#endif
