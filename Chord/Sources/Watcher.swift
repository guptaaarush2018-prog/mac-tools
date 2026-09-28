import Foundation

/// Reloads the config the moment it is saved.
///
/// It watches the *directory*, not the file: vim, VS Code and friends save by
/// writing a temporary file and renaming it over the target, which leaves a
/// file-descriptor watch pointing at an unlinked inode that never changes again.
final class Watcher {
    private var source: DispatchSourceFileSystemObject?
    private var descriptor: CInt = -1
    private var debounce: DispatchWorkItem?
    private let onChange: () -> Void

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
    }

    func start() {
        stop()
        try? FileManager.default.createDirectory(at: Paths.dir,
                                                 withIntermediateDirectories: true)
        descriptor = open(Paths.dir.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete],
            queue: .main)
        src.setEventHandler { [weak self] in self?.schedule() }
        src.setCancelHandler { [weak self] in
            if let fd = self?.descriptor, fd >= 0 { close(fd) }
            self?.descriptor = -1
        }
        source = src
        src.resume()
    }

    /// A single save can produce several events; coalesce them so the config is
    /// parsed once per save rather than three times.
    private func schedule() {
        debounce?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.onChange() }
        debounce = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
    }

    func stop() {
        source?.cancel()
        source = nil
    }
}
