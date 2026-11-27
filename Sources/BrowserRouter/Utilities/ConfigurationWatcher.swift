import Foundation

/// Calls `onChange` (debounced, on the main actor) when `config.json` may have changed.
///
/// Watches the **directory**, because editors often save atomically by replacing the file,
/// and also the file itself, because some editors write in place. The file source
/// is re-armed after every event since a replaced file has a new inode.
@MainActor
final class ConfigurationWatcher {
    private let fileURL: URL
    private let onChange: @MainActor () -> Void
    private var directorySource: (any DispatchSourceFileSystemObject)?
    private var fileSource: (any DispatchSourceFileSystemObject)?
    private var pending: DispatchWorkItem?

    init(fileURL: URL, onChange: @escaping @MainActor () -> Void) {
        self.fileURL = fileURL
        self.onChange = onChange
    }

    func start() {
        directorySource = makeSource(path: fileURL.deletingLastPathComponent().path, mask: [.write, .rename, .delete])
        armFileSource()
    }

    func stop() {
        directorySource?.cancel()
        fileSource?.cancel()
        directorySource = nil
        fileSource = nil
    }

    private func armFileSource() {
        fileSource?.cancel()
        fileSource = makeSource(path: fileURL.path, mask: [.write, .extend, .rename, .delete, .attrib])
    }

    private func makeSource(path: String, mask: DispatchSource.FileSystemEvent) -> (any DispatchSourceFileSystemObject)? {
        let descriptor = open(path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: mask, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleChange() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return source
    }

    /// Editors emit several events per save; coalesce them.
    private func scheduleChange() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.armFileSource()
                self.onChange()
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }
}
