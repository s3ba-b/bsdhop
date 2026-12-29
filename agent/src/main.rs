//! The bsdbox agent. It runs in FreeBSD and answers the macOS host over the
//! second virtio serial port.
//!
//! Protocol for stage 2, one word per line:
//! - `ping`: the agent answers `pong`
//! - `shutdown`: the agent shuts FreeBSD down, without an answer

use std::fs::{File, OpenOptions};
use std::io::{self, BufRead, BufReader, Write};
use std::os::fd::AsRawFd;
use std::os::unix::fs::OpenOptionsExt;
use std::process::{Command, ExitCode};

const PORT: &str = "/dev/ttyV1.0";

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
        check(libc::tcsetattr(fd, libc::TCSAFLUSH, &settings))?;

        let flags = libc::fcntl(fd, libc::F_GETFL);
        check(flags)?;
        check(libc::fcntl(fd, libc::F_SETFL, flags & !libc::O_NONBLOCK))?;
    }
    Ok(port)
}

fn check(result: libc::c_int) -> io::Result<()> {
    if result == -1 { Err(io::Error::last_os_error()) } else { Ok(()) }
}

/// Handles lines from the host until the port is closed. Ignores unknown lines.
fn serve(
    input: impl BufRead,
    mut output: impl Write,
    mut shut_down: impl FnMut() -> io::Result<()>,
) -> io::Result<()> {
    for line in input.split(b'\n') {
        match line?.as_slice() {
            b"ping" => output.write_all(b"pong\n")?,
            b"shutdown" => shut_down()?,
            _ => {}
        }
    }
    Ok(())
}

fn shut_down() -> io::Result<()> {
    Command::new("/sbin/shutdown").args(["-p", "now"]).status().map(drop)
}

fn main() -> ExitCode {
    let result = open_port(PORT).and_then(|port| serve(BufReader::new(&port), &port, shut_down));
    match result {
        Ok(()) => eprintln!("bsdbox-agent: {PORT} was closed"),
        Err(error) => eprintln!("bsdbox-agent: {PORT}: {error}"),
    }
    // daemon(8) starts the agent again.
    ExitCode::FAILURE
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn handles_known_lines_only() {
        let mut output = Vec::new();
        let mut shutdowns = 0;
        let input = &b"noise\nping\npin\nping\nshutdown\n"[..];
        serve(input, &mut output, || { shutdowns += 1; Ok(()) }).unwrap();
        assert_eq!(output, b"pong\npong\n");
        assert_eq!(shutdowns, 1);
    }
}
