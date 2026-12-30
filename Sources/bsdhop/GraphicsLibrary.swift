import Foundation

/// The library that draws on the Mac what FreeBSD asks for: virglrenderer with the
/// OpenGL of macOS, see scripts/build-gpu-library.sh. It is loaded only when a
/// system has the GPU.
///
/// OpenGL ties its state to a thread, so everything happens on one thread.
final class GraphicsLibrary: @unchecked Sendable {
    typealias Number = UInt32
    typealias Pointer = UnsafeMutableRawPointer

    /// The file is beside the program.
    static let file = URL(fileURLWithPath: Bundle.main.executablePath ?? "").resolvingSymlinksInPath()
        .deletingLastPathComponent().appendingPathComponent("libbsdhop-gpu.dylib")

    struct Failure: Error { let message: String }

    /// The name of the graphics processor.
    let processor: String

    let createContext: @convention(c) (Number, Number, Pointer) -> Int32
    let destroyContext: @convention(c) (Number) -> Void
    let attachResource: @convention(c) (Int32, Int32) -> Void
    let detachResource: @convention(c) (Int32, Int32) -> Void
    let createResource: @convention(c) (Pointer, Pointer?, Number) -> Int32
    let deleteResource: @convention(c) (Number) -> Void
    let attachMemory: @convention(c) (Int32, UnsafeMutablePointer<iovec>, Int32) -> Int32
    let detachMemory: @convention(c) (Int32, Pointer?, Pointer?) -> Void
    let describeCapabilities: @convention(c) (Number, Pointer, Pointer) -> Void
    let fillCapabilities: @convention(c) (Number, Number, Pointer) -> Void
    let submit: @convention(c) (Pointer, Int32, Int32) -> Int32
    /// Resource, context, level, stride, layer stride, box, offset, and no memory of its own.
    let write: @convention(c) (Number, Number, Int32, Number, Number, Pointer, UInt64, Pointer?, UInt32) -> Int32
    let read: @convention(c) (Number, Number, Number, Number, Number, Pointer, UInt64, Pointer?, Int32) -> Int32
    let reset: @convention(c) () -> Void
    let finish: @convention(c) () -> Void

    private let thread: GraphicsThread

    init() throws(Failure) {
        guard let library = dlopen(Self.file.path, RTLD_NOW | RTLD_LOCAL) else {
            throw Failure(message: "cannot load \(Self.file.path): \(dlerror().map { String(cString: $0) } ?? "")")
        }
        func find<Function>(_ name: String) throws(Failure) -> Function {
            guard let address = dlsym(library, name) else {
                throw Failure(message: "\(Self.file.path) does not fit this version of bsdhop")
            }
            return unsafeBitCast(address, to: Function.self)
        }
        createContext = try find("virgl_renderer_context_create")
        destroyContext = try find("virgl_renderer_context_destroy")
        attachResource = try find("virgl_renderer_ctx_attach_resource")
        detachResource = try find("virgl_renderer_ctx_detach_resource")
        createResource = try find("virgl_renderer_resource_create")
        deleteResource = try find("virgl_renderer_resource_unref")
        attachMemory = try find("virgl_renderer_resource_attach_iov")
        detachMemory = try find("virgl_renderer_resource_detach_iov")
        describeCapabilities = try find("virgl_renderer_get_cap_set")
        fillCapabilities = try find("virgl_renderer_fill_caps")
        submit = try find("virgl_renderer_submit_cmd")
        write = try find("virgl_renderer_transfer_write_iov")
        read = try find("virgl_renderer_transfer_read_iov")
        reset = try find("virgl_renderer_reset")
        finish = try find("bsdhop_gpu_finish")

        typealias Log = @convention(c) (UnsafePointer<CChar>?) -> Void
        let start: @convention(c) (Log) -> UnsafePointer<CChar>? = try find("bsdhop_gpu_start")
        let thread = GraphicsThread()
        self.thread = thread
        let name = thread.run { start(GraphicsLibrary.log).map { String(cString: $0) } }
        guard let name else { throw Failure(message: "macOS does not offer OpenGL 4.1 to bsdhop") }
        processor = name
    }

    /// Runs the body on the thread of OpenGL, and waits for it.
    func run<Result>(_ body: () -> Result) -> Result { thread.run(body) }

    /// Programs in FreeBSD can cause any number of messages, and the log must not
    /// fill the disk. Used only on the thread of OpenGL.
    nonisolated(unsafe) private static var messagesLeft = 200

    static let log: @convention(c) (UnsafePointer<CChar>?) -> Void = { text in
        guard let text, messagesLeft > 0 else { return }
        messagesLeft -= 1
        let message = String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines).prefix(500)
        Background.write("bsdhop: gpu: \(message)\n", to: STDERR_FILENO)
        if messagesLeft == 0 { Background.write("bsdhop: gpu: no more messages will be shown\n", to: STDERR_FILENO) }
    }
}

/// A thread that does one thing after another. A dispatch queue could change threads.
private final class GraphicsThread: @unchecked Sendable {
    private let order = NSLock()
    private let begin = DispatchSemaphore(value: 0)
    private let end = DispatchSemaphore(value: 0)
    private var work: (() -> Void)?

    init() {
        let thread = Thread { [self] in
            while true {
                begin.wait()
                autoreleasepool { work?() }
                end.signal()
            }
        }
        thread.name = "gpu"
        thread.stackSize = 8 << 20
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func run<Result>(_ body: () -> Result) -> Result {
        order.lock()
        defer { order.unlock() }
        var result: Result?
        withoutActuallyEscaping(body) { body in
            work = { result = body() }
            begin.signal()
            end.wait()
            work = nil
        }
        return result!
    }
}
