import Darwin

/// Puts the terminal in raw mode, so that keys such as Ctrl-C reach FreeBSD.
@MainActor
enum Terminal {
    private static var saved: termios?

    static func enterRawMode() {
        var settings = termios()
        guard isatty(STDIN_FILENO) == 1, tcgetattr(STDIN_FILENO, &settings) == 0 else { return }
        saved = settings
        cfmakeraw(&settings)
        tcsetattr(STDIN_FILENO, TCSANOW, &settings)
    }

    static func restore() {
        guard var settings = saved else { return }
        tcsetattr(STDIN_FILENO, TCSANOW, &settings)
        saved = nil
    }
}
