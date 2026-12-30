//! The bsdhop agent. It runs in FreeBSD and answers the macOS host over the
//! last virtio serial port.
//!
//! It runs commands and opens connections for the host. The protocol is
//! described in docs/protocol.md.

use std::fs::{File, OpenOptions};
use std::io;
use std::os::fd::AsRawFd;
use std::os::unix::fs::OpenOptionsExt;
use std::process::{Command, ExitCode};

mod frame;
mod session;

/// The ports before it keep the kernel from using this one as a console, see
/// `makeConfiguration` in VMConfiguration.swift.
const PORT: &str = "/dev/ttyV3.0";

/// FreeBSD sizes the input buffer of the port by its speed: 115200 / 5 = 23040
/// bytes. The default speed gives only 1920 bytes, and higher ones are reduced
/// to this one. The host relies on this size, see docs/protocol.md.
const SPEED: libc::speed_t = 115_200;

/// Turns off the kernel's debugger shortcuts on console ports.
///
/// If the port is a console, the bytes CR ~ Ctrl-B, CR ~ Ctrl-P and CR ~ Ctrl-R
/// in the input stop, crash or restart the whole system, and any file sent to a
/// command may contain them.
#[cfg(target_os = "freebsd")]
fn disable_debugger_shortcuts() -> io::Result<()> {
    let off: libc::c_int = 0;
    // SAFETY: the name is a C string, and the new value is a c_int of the given size.
    check(unsafe {
        libc::sysctlbyname(
            c"debug.kdb.alt_break_to_debugger".as_ptr(),
            std::ptr::null_mut(),
            std::ptr::null_mut(),
            (&raw const off).cast(),
            size_of_val(&off),
        )
    })
    .or_else(|error| match error.raw_os_error() {
        // A kernel without the debugger does not have the setting.
        Some(libc::ENOENT) => Ok(()),
        _ => Err(error),
    })
}

/// Refuses a port on which the kernel prints its messages. They would get into the
/// middle of the data, and change it without any error.
#[cfg(target_os = "freebsd")]
fn check_not_console(path: &str) -> io::Result<()> {
    let mut list = [0u8; 1024];
    let mut size = list.len();
    // SAFETY: the name is a C string, and the kernel writes at most `size` bytes.
    check(unsafe {
        libc::sysctlbyname(
            c"kern.console".as_ptr(),
            list.as_mut_ptr().cast(),
            &raw mut size,
            std::ptr::null(),
            0,
        )
    })?;
    let list = String::from_utf8_lossy(&list[..size]);
    // The consoles in use come first, and all possible ones after the slash.
    let used = list.split('/').next().unwrap_or("");
    if used.split(',').any(|name| Some(name) == path.strip_prefix("/dev/")) {
        return Err(io::Error::other("the kernel uses the port as a console"));
    }
    Ok(())
}

#[cfg(not(target_os = "freebsd"))]
fn check_not_console(_: &str) -> io::Result<()> {
    Ok(())
}

/// Tests run on macOS, which has no such shortcuts.
#[cfg(not(target_os = "freebsd"))]
fn disable_debugger_shortcuts() -> io::Result<()> {
    Ok(())
}

/// Opens the port and switches it to raw mode, so that FreeBSD neither echoes
/// nor rewrites the bytes.
fn open_port(path: &str) -> io::Result<File> {
    // Without O_NONBLOCK, open could wait for a modem carrier signal.
    let port = OpenOptions::new()
        .read(true)
        .write(true)
        .custom_flags(libc::O_NONBLOCK | libc::O_NOCTTY)
        .open(path)?;
    let fd = port.as_raw_fd();

    // SAFETY: fd is open for the whole block, and termios is a plain C struct
    // that tcgetattr fills in before it is used.
    unsafe {
        let mut settings: libc::termios = std::mem::zeroed();
        check(libc::tcgetattr(fd, &mut settings))?;
        libc::cfmakeraw(&mut settings);
        settings.c_cflag |= libc::CLOCAL;
        check(libc::cfsetspeed(&mut settings, SPEED))?;
        check(libc::tcsetattr(fd, libc::TCSAFLUSH, &settings))?;
        check(libc::tcgetattr(fd, &mut settings))?;
        if libc::cfgetispeed(&settings) != SPEED {
            return Err(io::Error::other("cannot set the port speed"));
        }

        let flags = libc::fcntl(fd, libc::F_GETFL);
        check(flags)?;
        check(libc::fcntl(fd, libc::F_SETFL, flags & !libc::O_NONBLOCK))?;
    }
    Ok(port)
}

fn check(result: libc::c_int) -> io::Result<()> {
    if result == -1 {
        Err(io::Error::last_os_error())
    } else {
        Ok(())
    }
}

fn shut_down() -> io::Result<()> {
    Command::new("/sbin/shutdown")
        .args(["-p", "now"])
        .status()
        .map(drop)
}

fn main() -> ExitCode {
    let result = disable_debugger_shortcuts()
        .and_then(|()| check_not_console(PORT))
        .and_then(|()| open_port(PORT))
        .and_then(|port| {
            let output = port.try_clone()?;
            session::serve(port, output, shut_down)
        });
    match result {
        Ok(()) => eprintln!("bsdhop-agent: {PORT} was closed"),
        Err(error) => eprintln!("bsdhop-agent: {PORT}: {error}"),
    }
    // daemon(8) starts the agent again.
    ExitCode::FAILURE
}
