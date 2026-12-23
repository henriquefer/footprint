#if canImport(Darwin)
import Darwin
#endif

/// Makes sure that looking at the disk does not change the disk.
enum ThreadPolicy {
    /// Applies to the current thread only.
    static func preventSideEffects() {
        #if canImport(Darwin)
        // Values from <sys/resource.h>.
        let scopeThread: Int32 = 1
        let atimeUpdates: (type: Int32, off: Int32) = (2, 1)
        let materializeDataless: (type: Int32, off: Int32) = (3, 1)
        let triggerResolve: (type: Int32, off: Int32) = (5, 1)

        // Without this, listing an iCloud-only folder downloads it.
        setiopolicy_np(materializeDataless.type, scopeThread, materializeDataless.off)
        // Keeps the "last used" dates of files and folders.
        setiopolicy_np(atimeUpdates.type, scopeThread, atimeUpdates.off)
        // Does not mount network volumes.
        setiopolicy_np(triggerResolve.type, scopeThread, triggerResolve.off)
        #endif
    }
}
