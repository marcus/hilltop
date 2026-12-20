import Foundation

/// The app and its notification extension run the same command in separate processes.
func runCommand(_ arguments: [String], input: String? = nil) -> Data {
    var text = Data((input ?? "").utf8), length = 0
    let count = text.count
    let out = withArguments(arguments) { argv, argc in
        text.withUnsafeMutableBytes { hilltop_run(argv, argc, $0.baseAddress, count, &length) }
    }
    return out.map { Data(bytesNoCopy: $0, count: length, deallocator: .free) } ?? Data()
}

func withArguments<T>(_ arguments: [String], _ body: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>, Int32) -> T) -> T {
    var argv = arguments.map { strdup($0) }
    defer { argv.forEach { free($0) } }
    return argv.withUnsafeMutableBufferPointer { body($0.baseAddress!, Int32($0.count)) }
}
