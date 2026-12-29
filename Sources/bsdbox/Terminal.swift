import Darwin

/// The terminal window that bsdbox runs in.
enum Terminal {
    /// Set once, before other threads start. `restore` may run on any thread.
    nonisolated(unsafe) private static var saved: termios?

    /// Puts the terminal in raw mode, so that keys such as Ctrl-C reach FreeBSD.
    /// Every call of `exit` undoes this.
    static func enterRawMode() {
        var settings = termios()
        guard isatty(STDIN_FILENO) == 1, tcgetattr(STDIN_FILENO, &settings) == 0 else { return }
        saved = settings
        atexit { Terminal.restore() }
        cfmakeraw(&settings)
        tcsetattr(STDIN_FILENO, TCSANOW, &settings)
    }

    static func restore() {
        guard var settings = saved else { return }
        tcsetattr(STDIN_FILENO, TCSANOW, &settings)
    }

    /// Rows and columns, 2 bytes each, as in the frames `terminal` and `resize`.
    static var size: [UInt8] {
        var size = winsize()
        if ioctl(STDOUT_FILENO, TIOCGWINSZ, &size) != 0 || size.ws_row == 0 || size.ws_col == 0 {
            size.ws_row = 24
            size.ws_col = 80
        }
        return [size.ws_row, size.ws_col].flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] }
    }
}
